import CoreAudio
import Foundation
import Synchronization

/// Slider values shared with the audio threads.
final class TalkSettings: Sendable {
    let softensLoudVoices = Atomic<Bool>(true)
    private let thresholdBits = Atomic<UInt32>(Float(-45).bitPattern)
    private let holdBits = Atomic<UInt32>(SpeechGate.defaultHoldSeconds.bitPattern)
    var holdSeconds: Float {
        get { Float(bitPattern: holdBits.load(ordering: .relaxed)) }
        set { holdBits.store(newValue.bitPattern, ordering: .relaxed) }
    }
    private let levelBits = Atomic<UInt32>(0)
    /// How loud the voice getting through is right now, 0...1.
    var voiceLevel: Float {
        get { Float(bitPattern: levelBits.load(ordering: .relaxed)) }
        set { levelBits.store(newValue.bitPattern, ordering: .relaxed) }
    }
    var thresholdDB: Float {
        get { Float(bitPattern: thresholdBits.load(ordering: .relaxed)) }
        set { thresholdBits.store(newValue.bitPattern, ordering: .relaxed) }
    }
}

/// How much one mic is amplified, shared with the audio threads.
final class MicGain: Sendable {
    private let bits = Atomic<UInt32>(0)
    var value: Float {
        get { Float(bitPattern: bits.load(ordering: .relaxed)) }
        set { bits.store(newValue.bitPattern, ordering: .relaxed) }
    }
}

/// Raised while one path carries speech, so another can stay quiet.
final class SpeechFlag: Sendable {
    let isUp = Atomic<Bool>(false)
}

/// Levels along one voice path, for finding where a voice gets lost.
final class PathStats: Sendable {
    let micCalls = Atomic<Int>(0), outputCalls = Atomic<Int>(0), errors = Atomic<Int>(0)
    let hasHeardMic = Atomic<Bool>(false)
    let rawPeak = Atomic<UInt32>(0), cleanPeak = Atomic<UInt32>(0), playedPeak = Atomic<UInt32>(0)

    static func raise(_ peak: borrowing Atomic<UInt32>, _ samples: UnsafePointer<Float>, _ count: Int) {
        var highest = Float(bitPattern: peak.load(ordering: .relaxed))
        for i in 0..<count { highest = max(highest, abs(samples[i])) }
        peak.store(highest.bitPattern, ordering: .relaxed)
    }

    private static func takeDB(_ peak: borrowing Atomic<UInt32>) -> Int {
        Int(20 * log10(Float(bitPattern: peak.exchange(0, ordering: .relaxed)) + 1e-6))
    }

    func summary() -> String {
        "mic calls \(micCalls.exchange(0, ordering: .relaxed)) raw \(Self.takeDB(rawPeak)) dB clean \(Self.takeDB(cleanPeak)) dB errors \(errors.exchange(0, ordering: .relaxed))"
            + " | out calls \(outputCalls.exchange(0, ordering: .relaxed)) played \(Self.takeDB(playedPeak)) dB"
    }
}

/// Which mic plays into which output. Two equal routes sound the same, so a running one can be kept.
struct TalkRoute: Equatable {
    let mic: AudioObjectID
    /// `DuoModel.macMic` or the headset's address.
    let key: String
    let output: AudioObjectID
    var raisesFlag = false
    var yieldsToFlag = false
}

/// One microphone, cleaned to speech only, played into one output.
final class TalkPath {
    let route: TalkRoute
    private var mic: AudioObjectID { route.mic }
    private var output: AudioObjectID { route.output }
    private let micRate: Double
    private let outputRate: Double
    private let stats = PathStats()
    private var micProc: AudioDeviceIOProcID?
    private var outputProc: AudioDeviceIOProcID?

    var summary: String { "\(mic)@\(Int(micRate)) → \(output)@\(Int(outputRate)): \(stats.summary())" }

    /// A mic that works always has a little noise; a dead one sends exact zeros or nothing.
    var hasHeardMic: Bool { stats.hasHeardMic.load(ordering: .relaxed) }

    /// Bluetooth headsets change rate when their mic opens; the owner then rebuilds the path.
    var ratesChanged: Bool { Devices.sampleRate(mic) != micRate || Devices.sampleRate(output) != outputRate }

    /// `flag` is up while the path that raises it carries speech; the path that yields to it is silent then.
    init(_ route: TalkRoute, settings: TalkSettings, gain: MicGain, flag: SpeechFlag, movie: MovieLevels) throws {
        self.route = route
        let raises = route.raisesFlag ? flag : nil, yieldsTo = route.yieldsToFlag ? flag : nil
        micRate = Devices.sampleRate(route.mic)
        outputRate = Devices.sampleRate(route.output)
        guard micRate > 0, outputRate > 0 else { throw AudioError(action: "Reading the sample rate", status: -1) }
        let ring = yieldsTo == nil ? VoiceRing(inputRate: micRate, outputRate: outputRate)
            : VoiceRing(inputRate: micRate, outputRate: outputRate, waitSeconds: OwnVoiceMute.waitSeconds)
        do {
            try startMic(ring, settings, gain, movie, raises)
            try startOutput(ring, yieldsTo)
        } catch {
            stop()
            throw error
        }
    }

    private func startMic(_ ring: VoiceRing, _ settings: TalkSettings, _ micGain: MicGain, _ movie: MovieLevels, _ raises: SpeechFlag?) throws {
        let isolator = try VoiceIsolator(sampleRate: micRate)
        var gate = SpeechGate(sampleRate: micRate), softener = Softener(sampleRate: micRate)
        let block = SampleBlock(), stats = stats
        try check(AudioDeviceCreateIOProcIDWithBlock(&micProc, mic, nil) { _, input, _, _, _ in
            let buffer = input.pointee.mBuffers
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { return }
            let channels = Int(buffer.mNumberChannels)
            let count = min(Int(buffer.mDataByteSize) / 4 / channels, VoiceIsolator.maxFrames)
            var isSilent = true
            for i in 0..<count { block.samples[i] = data[i * channels]; if block.samples[i] != 0 { isSilent = false } }
            if !isSilent { stats.hasHeardMic.store(true, ordering: .relaxed) }
            stats.micCalls.add(1, ordering: .relaxed)
            PathStats.raise(stats.rawPeak, block.samples, count)
            guard isolator.process(block.samples, count: count) == noErr else {
                stats.errors.add(1, ordering: .relaxed)
                return
            }
            PathStats.raise(stats.cleanPeak, block.samples, count)
            gate.process(block.samples, count: count, thresholdDB: settings.thresholdDB, holdSeconds: settings.holdSeconds)
            raises?.isUp.store(gate.isSpeaking, ordering: .relaxed)
            if gate.isOpen, micGain.value > 0 { movie.noteSpeech() }
            if settings.softensLoudVoices.load(ordering: .relaxed) { softener.process(block.samples, count: count) }
            let gain = micGain.value
            var peak: Float = 0
            for i in 0..<count {
                block.samples[i] = tanh(block.samples[i] * gain)
                peak = max(peak, abs(block.samples[i]))
            }
            settings.voiceLevel = max(peak, settings.voiceLevel * 0.9)
            ring.write(block.samples, count: count)
        }, "Opening the microphone")
        try check(AudioDeviceStart(mic, micProc), "Starting the microphone")
    }

    private func startOutput(_ ring: VoiceRing, _ yieldsTo: SpeechFlag?) throws {
        let block = SampleBlock(), stats = stats
        var ownVoice = OwnVoiceMute(sampleRate: outputRate)
        try check(AudioDeviceCreateIOProcIDWithBlock(&outputProc, output, nil) { _, _, _, out, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(out)
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let count = min(Int(first.mDataByteSize) / 4 / Int(first.mNumberChannels), VoiceIsolator.maxFrames)
            ring.read(into: block.samples, count: count)
            if let yieldsTo {
                let isWearerSpeaking = yieldsTo.isUp.load(ordering: .relaxed)
                for i in 0..<count { block.samples[i] *= ownVoice.next(isWearerSpeaking: isWearerSpeaking) }
            }
            stats.outputCalls.add(1, ordering: .relaxed)
            PathStats.raise(stats.playedPeak, block.samples, count)
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = Int(buffer.mNumberChannels)
                for i in 0..<min(count, Int(buffer.mDataByteSize) / 4 / max(channels, 1)) {
                    for channel in 0..<channels { data[i * channels + channel] = block.samples[i] }
                }
            }
        }, "Opening the headphones")
        try check(AudioDeviceStart(output, outputProc), "Starting the headphones")
    }

    func stop() {
        if let micProc { AudioDeviceStop(mic, micProc); AudioDeviceDestroyIOProcID(mic, micProc) }
        if let outputProc { AudioDeviceStop(output, outputProc); AudioDeviceDestroyIOProcID(output, outputProc) }
        micProc = nil
        outputProc = nil
    }
}

private final class SampleBlock {
    let samples = UnsafeMutablePointer<Float>.allocate(capacity: VoiceIsolator.maxFrames)
    init() { samples.initialize(repeating: 0, count: VoiceIsolator.maxFrames) }
    deinit { samples.deallocate() }
}
