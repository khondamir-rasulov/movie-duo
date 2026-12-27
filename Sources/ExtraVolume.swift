import CoreAudio
import Foundation
import Synchronization

/// Plays the Mac's sound louder than the headphones' own maximum: it takes the sound from every
/// other app, amplifies it and passes it on. Until sound really arrives here, which needs the
/// user's permission, the normal sound is left alone.
final class ExtraVolume {
    static let boost: Float = 2
    private static let rampSeconds: Float = 0.5
    private static let waitSeconds = 0.015
    private static let aggregateUID = "uz.rasulov.movieduo.boost"

    private final class Shared: Sendable {
        let hasHeard = Atomic<Bool>(false), isOpen = Atomic<Bool>(false)
    }

    private let shared = Shared()
    private let output: AudioObjectID
    private let description: CATapDescription
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var source = AudioObjectID(kAudioObjectUnknown)
    private var sourceProc: AudioDeviceIOProcID?
    private var outputProc: AudioDeviceIOProcID?
    private var sourceRate = 0.0
    private var outputRate = 0.0

    var isWorking: Bool { shared.isOpen.load(ordering: .relaxed) }
    var ratesChanged: Bool { Devices.sampleRate(source) != sourceRate || Devices.sampleRate(output) != outputRate }

    /// `clock` is one of the headphones behind `output`, so both sides run at the same speed.
    init(output: AudioObjectID, clock: AudioDevice) throws {
        self.output = output
        // Leaving this app out keeps the voices from being taken in again and echoing.
        description = CATapDescription(stereoGlobalTapButExcludeProcesses: [try Self.ownProcess()])
        description.name = "Movie Duo extra volume"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Reading the Mac's sound")
            try createSource(clock)
            sourceRate = Devices.sampleRate(source)
            outputRate = Devices.sampleRate(output)
            guard sourceRate > 0, outputRate > 0 else { throw AudioError(action: "Reading the sample rate", status: -1) }
            let ring = VoiceRing(inputRate: sourceRate, outputRate: outputRate, channels: 2, waitSeconds: Self.waitSeconds)
            try startSource(ring)
            try startOutput(ring)
        } catch {
            stop()
            throw error
        }
    }

    /// Call regularly. Swaps the normal sound for the louder one once sound comes through.
    func update() throws {
        guard !isWorking, shared.hasHeard.load(ordering: .relaxed) else { return }
        // Muted only while this app reads the sound, so it comes back by itself if the app ever stops.
        description.muteBehavior = .mutedWhenTapped
        var property = Devices.address(kAudioTapPropertyDescription), value = Unmanaged.passUnretained(description)
        try check(AudioObjectSetPropertyData(tap, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value), "Turning on extra volume")
        shared.isOpen.store(true, ordering: .relaxed)
    }

    func stop() {
        if let outputProc { AudioDeviceStop(output, outputProc); AudioDeviceDestroyIOProcID(output, outputProc) }
        if let sourceProc { AudioDeviceStop(source, sourceProc); AudioDeviceDestroyIOProcID(source, sourceProc) }
        if source != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(source) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        (outputProc, sourceProc) = (nil, nil)
        (source, tap) = (AudioObjectID(kAudioObjectUnknown), AudioObjectID(kAudioObjectUnknown))
        shared.isOpen.store(false, ordering: .relaxed)
    }

    private static func ownProcess() throws -> AudioObjectID {
        var property = Devices.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid(), process = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process)
        guard status == noErr, process != kAudioObjectUnknown else { throw AudioError(action: "Setting up extra volume", status: status) }
        return process
    }

    private func createSource(_ clock: AudioDevice) throws {
        let parts: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Movie Duo extra volume", kAudioAggregateDeviceUIDKey: Self.aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: 1, kAudioAggregateDeviceMainSubDeviceKey: clock.uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: clock.uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: 1]]
        ]
        try check(AudioHardwareCreateAggregateDevice(parts as CFDictionary, &source), "Preparing extra volume")
    }

    private func startSource(_ ring: VoiceRing) throws {
        let block = StereoBlock(), shared = shared
        try check(AudioDeviceCreateIOProcIDWithBlock(&sourceProc, source, nil) { _, input, _, _, _ in
            // The tap comes after any mic the headphones have.
            guard let buffer = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last,
                  let data = buffer.mData?.assumingMemoryBound(to: Float.self), buffer.mNumberChannels > 0 else { return }
            let channels = Int(buffer.mNumberChannels), frames = min(Int(buffer.mDataByteSize) / 4 / channels, StereoBlock.maxFrames)
            var peak: Float = 0
            for frame in 0..<frames {
                let left = data[frame * channels], right = channels > 1 ? data[frame * channels + 1] : left
                block.samples[frame * 2] = left
                block.samples[frame * 2 + 1] = right
                peak = max(peak, abs(left), abs(right))
            }
            if peak > 0 { shared.hasHeard.store(true, ordering: .relaxed) }
            ring.write(block.samples, count: frames)
        }, "Preparing extra volume")
        try check(AudioDeviceStart(source, sourceProc), "Starting extra volume")
    }

    private func startOutput(_ ring: VoiceRing) throws {
        let block = StereoBlock(), shared = shared
        let step = (Self.boost - 1) / (Self.rampSeconds * Float(outputRate))
        var limiter = Limiter(sampleRate: outputRate), gain: Float = 1
        try check(AudioDeviceCreateIOProcIDWithBlock(&outputProc, output, nil) { _, _, _, out, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(out)
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let frames = min(Int(first.mDataByteSize) / 4 / Int(first.mNumberChannels), StereoBlock.maxFrames)
            ring.read(into: block.samples, count: frames)
            guard shared.isOpen.load(ordering: .relaxed) else { return }
            for frame in 0..<frames {
                gain = min(gain + step, Self.boost)
                block.samples[frame * 2] *= gain
                block.samples[frame * 2 + 1] *= gain
            }
            limiter.process(block.samples, frames: frames, channels: 2)
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = Int(buffer.mNumberChannels)
                for frame in 0..<min(frames, Int(buffer.mDataByteSize) / 4 / max(channels, 1)) {
                    for channel in 0..<channels { data[frame * channels + channel] = block.samples[frame * 2 + channel % 2] }
                }
            }
        }, "Opening the headphones")
        try check(AudioDeviceStart(output, outputProc), "Starting the headphones")
    }
}

private final class StereoBlock {
    static let maxFrames = 4096
    let samples = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)
    init() { samples.initialize(repeating: 0, count: Self.maxFrames * 2) }
    deinit { samples.deallocate() }
}
