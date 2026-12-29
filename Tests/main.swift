import AVFoundation
import CoreAudio

var failures = 0
func expect(_ ok: Bool, _ name: String) { print(ok ? "PASS" : "FAIL", name); if !ok { failures += 1 } }
func db(_ s: ArraySlice<Float>) -> Float { 10 * log10(s.reduce(0) { $0 + $1 * $1 } / Float(s.count) + 1e-12) }

let kept = LinkedVolume.balance(of: ["a": 0.8, "b": 0.4], previous: [:])
let half = LinkedVolume.volumes(master: 0.4, balance: kept)
expect(abs(half["a"]! - 0.4) < 1e-5 && abs(half["b"]! - 0.2) < 1e-5, "master keeps balance")
expect(LinkedVolume.balance(of: ["a": 0, "b": 0], previous: kept) == kept, "balance survives silence")
expect(LinkedVolume.volumes(master: 1.5, balance: kept)["a"] == 1, "master clamps")

func device(_ uid: String, _ transport: UInt32, input: Bool = false, output: Bool = false) -> AudioDevice {
    AudioDevice(id: 0, uid: uid, name: "", transport: transport, hasInput: input, hasOutput: output)
}
let builtIn = kAudioDeviceTransportTypeBuiltIn, usb = kAudioDeviceTransportTypeUSB, bluetooth = kAudioDeviceTransportTypeBluetooth
expect(device("BuiltInHeadphoneOutputDevice", builtIn, output: true).isHeadset, "jack headphones are a headset")
expect(!device("BuiltInSpeakerDevice", builtIn, output: true).isHeadset, "Mac speakers are not a headset")
expect(device("BuiltInMicrophoneDevice", builtIn, input: true).isMacMic, "built-in mic is the Mac mic")
expect(!device("BuiltInHeadphoneInputDevice", builtIn, input: true).isMacMic, "a mic on the jack is not the Mac mic")
expect(device("BuiltInHeadphoneOutputDevice", builtIn).address == device("BuiltInHeadphoneInputDevice", builtIn).address, "jack output and mic match")
expect(device("AppleUSBAudioEngine:A:B:1:1", usb).address == device("AppleUSBAudioEngine:A:B:1:2", usb).address, "USB output and mic match")
expect(device("AppleUSBAudioEngine:A:B:1:1", usb).address != device("AppleUSBAudioEngine:C:D:1:1", usb).address, "two USB headsets differ")
expect(device("00-11-22-33-44-55:output", bluetooth).address == "00-11-22-33-44-55", "Bluetooth address")

let profile = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Sony":{"device_address":"00:00:00:00:00:01","device_batteryLevelMain":"70%"}},{"AirPods":{"device_address":"00:00:00:00:00:02","device_batteryLevelLeft":"82%","device_batteryLevelRight":"64%","device_batteryLevelCase":"9%"}},{"Mouse":{"device_address":"00:00:00:00:00:03"}}]}]}"#.utf8)
let levels = Battery.parse(profile)
expect(levels["00-00-00-00-00-01"] == 70, "battery of a headset")
expect(levels["00-00-00-00-00-02"] == 64, "battery of earbuds is the lower ear, not the case")
expect(levels.count == 2, "no battery, no entry")
expect(Battery.parse(Data("oops".utf8)).isEmpty, "bad battery data is ignored")

expect(MainClock.order(["a", "b", "c"], main: "b") { $0 } == ["b", "a", "c"], "chosen clock goes first")
expect(MainClock.order(["a", "b"], main: "gone") { $0 } == ["a", "b"], "missing clock changes nothing")
expect(MainClock.order(["a", "b"], main: nil) { $0 } == ["a", "b"], "no clock choice keeps the order")
expect(MainClock.automatic([("a", 44100.0), ("b", 48000.0), ("c", 48000.0)]) { $0.1 }?.0 == "b", "highest sample rate leads, first on a tie")
expect(MainClock.automatic([(String, Double)]()) { $0.1 } == nil, "no headsets, no clock")

expect(Version.isNewer("v1.10", than: "1.9.3"), "1.10 is newer than 1.9.3")
expect(!Version.isNewer("v1.2", than: "1.2.0"), "1.2 equals 1.2.0")
expect(!Version.isNewer("1.1.1", than: "1.2"), "older release is not an update")
expect(!Version.isNewer("latest", than: "1.2"), "a tag without numbers is not an update")

func tone(_ level: Float, seconds: Double = 1) -> [Float] { (0..<Int(48000 * seconds)).map { level * Float(sin(2 * .pi * 300 * Double($0) / 48000)) } }
func peak(_ s: ArraySlice<Float>) -> Float { s.reduce(0) { max($0, abs($1)) } }
func softened(_ level: Float) -> Float {
    var softener = Softener(sampleRate: 48000), audio = tone(level)
    audio.withUnsafeMutableBufferPointer { softener.process($0.baseAddress!, count: $0.count) }
    return peak(audio[24000...])
}
expect(abs(softened(0.1) - 0.1) < 0.002, "normal speech is left alone")
expect(softened(1) < 0.4, "a shout is softened (\(softened(1)))")
expect(softened(1) > softened(0.5), "louder stays louder")
var limiter = Limiter(sampleRate: 48000), loud = tone(2)
loud.withUnsafeMutableBufferPointer { limiter.process($0.baseAddress!, frames: $0.count / 2, channels: 2) }
expect(peak(loud[0...]) <= Limiter.ceiling + 1e-5, "limiter never passes its ceiling")
var quiet = tone(0.3); let untouched = quiet; var idle = Limiter(sampleRate: 48000)
quiet.withUnsafeMutableBufferPointer { idle.process($0.baseAddress!, frames: $0.count / 2, channels: 2) }
expect(quiet == untouched, "limiter leaves quiet sound alone")
var movie = MovieGain(sampleRate: 48000)
for _ in 0..<14400 { _ = movie.next(target: 0.35) }
expect(abs(movie.value - 0.35) < 0.01, "movie is lowered within 0.3 seconds (\(movie.value))")
for _ in 0..<4800 { _ = movie.next(target: 1) }
expect(movie.value < 0.7, "movie comes back gently")
for _ in 0..<96000 { _ = movie.next(target: 1) }
expect(abs(movie.value - 1) < 0.01, "movie comes back fully")
expect(MicVolume.gain(share: 0) == 0 && MicVolume.gain(share: 0.5) == 3 && MicVolume.gain(share: 1) == 12, "mic slider covers silence to 12x")
expect(abs(MicVolume.share(gain: MicVolume.gain(share: 0.7)) - 0.7) < 1e-5, "mic slider converts both ways")
do {
    let stereo = VoiceRing(inputRate: 48000, outputRate: 48000, channels: 2)
    var out = [Float](repeating: 0, count: 1024), isRight = true, heard = 0
    for block in 0..<40 {
        let input = (0..<512).flatMap { i -> [Float] in let v = Float(block * 512 + i + 1); return [v, -v] }
        stereo.write(input, count: 512); stereo.read(into: &out, count: 512)
        for i in 0..<512 where out[2 * i] != 0 { heard += 1; if out[2 * i] != -out[2 * i + 1] { isRight = false } }
    }
    expect(isRight && heard > 10000, "stereo stays lined up")
}

for (inRate, outRate) in [(48000.0, 44100.0), (16000.0, 48000.0), (24000.0, 24000.0)] {
    let ring = VoiceRing(inputRate: inRate, outputRate: outRate)
    var out = [Float](), sent = 0, owed = 0.0
    var chunk = [Float](repeating: 0, count: 512)
    while out.count < Int(outRate) {
        owed += 512 * inRate / outRate * 1.0005 // mic clock slightly fast
        let n = Int(owed); owed -= Double(n)
        let tone = (0..<n).map { Float(sin(2 * .pi * 440 * Double(sent + $0) / inRate)) }
        sent += n
        ring.write(tone, count: n); ring.read(into: &chunk, count: 512); out += chunk
    }
    let tail = out[(out.count / 2)...]
    let crossings = zip(tail, tail.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    let hz = Double(crossings) / (Double(tail.count) / outRate)
    expect(abs(hz - 440) < 6 && abs(db(tail) + 3) < 0.5, "ring \(Int(inRate))→\(Int(outRate)) keeps pitch (\(hz) Hz)")
}

// A headset wearer's own voice reaches the MacBook mic before the headset's mic reports it.
var talkGate = SpeechGate(sampleRate: 48000), talkBlock = [Float](repeating: 0.2, count: 480)
talkGate.process(&talkBlock, count: 480, thresholdDB: -45)
expect(talkGate.isSpeaking && talkGate.isOpen, "speech is noticed at once")
for _ in 0..<30 { talkBlock = [Float](repeating: 0, count: 480); talkGate.process(&talkBlock, count: 480, thresholdDB: -45) }
expect(!talkGate.isSpeaking && talkGate.isOpen, "the other person can answer while the gate still holds")
var ownVoice = OwnVoiceMute(sampleRate: 48000)
let muted = (0..<4800).map { _ in ownVoice.next(isWearerSpeaking: true) }.last!
let reopened = (0..<9600).map { _ in ownVoice.next(isWearerSpeaking: false) }.last!
expect(muted == 0 && reopened == 1, "own voice is removed, then the other voice comes back")
let slowRing = VoiceRing(inputRate: 48000, outputRate: 48000, waitSeconds: 0.12)
var slowOut: [Float] = [], slowChunk = [Float](repeating: 0, count: 480)
for _ in 0..<100 { slowRing.write([Float](repeating: 1, count: 480), count: 480); slowRing.read(into: &slowChunk, count: 480); slowOut += slowChunk }
let firstHeard = Double(slowOut.firstIndex { $0 > 0 } ?? 0) / 48000
expect(abs(firstHeard - 0.12) < 0.02 && slowOut[24000...].allSatisfy { $0 > 0 }, "a longer wait delays the voice without gaps (\(firstHeard) s)")
expect(HighStereo.isGood(profile: HighStereo.voice, rate: 48000) && !HighStereo.isGood(profile: HighStereo.voice, rate: 24000)
    && !HighStereo.isGood(profile: HighStereo.voice, rate: 16000) && HighStereo.isGood(profile: HighStereo.music, rate: 44100), "only full quality counts as good")

/// Speech as a headset would send it: 16 kHz Opus in frames of exactly 80 bytes.
func opusFrames(of samples: [Float]) -> Data {
    var d = AudioStreamBasicDescription(mSampleRate: 16000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 320, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    let plain = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!, coded = AVAudioFormat(streamDescription: &d)!
    guard let encoder = AVAudioConverter(from: plain, to: coded) else { return Data() }
    encoder.bitRate = 32000; encoder.bitRateStrategy = AVAudioBitRateStrategy_Constant
    let input = AVAudioPCMBuffer(pcmFormat: plain, frameCapacity: AVAudioFrameCount(samples.count))!
    input.frameLength = input.frameCapacity
    input.floatChannelData![0].update(from: samples, count: samples.count)
    let out = AVAudioCompressedBuffer(format: coded, packetCapacity: 100, maximumPacketSize: 400)
    var isUsed = false
    encoder.convert(to: out, error: nil) { _, need in need.pointee = isUsed ? .endOfStream : .haveData; defer { isUsed = true }; return isUsed ? nil : input }
    let sizes = Set((0..<Int(out.packetCount)).map { out.packetDescriptions![$0].mDataByteSize })
    if sizes != [80] { print("Opus frame sizes", sizes) }
    return Data(bytes: out.data, count: Int(out.byteLength))
}
func hex(_ text: String) -> Data { Data(text.split(separator: " ").map { UInt8($0, radix: 16)! }) }
expect(AccessoryLink.request(.keepAlive) == hex("10 00 05 08 37 ba 03 00") && AccessoryLink.reply(55) == hex("10 00 04 08 37 4a 00"), "keep-alive matches a real headset")
expect(AccessoryLink.provideSpeech(dialog: 1) == hex("10 00 08 08 0a 52 04 0a 02 08 01"), "asking for the mic is encoded right")
var reader = AccessoryLink.Reader(), events: [AccessoryLink.Event] = []
for byte in hex("fe 03 01 00") + Data(count: 16) + hex("10 00 05 08 37 ba 03 00 10 00 12 08 0b 5a 0e 0a 04 08 01 10 03 12 02 08 03 1a 02 08 01 10 80 02 ad 00") {
    events += reader.add(Data([byte]))
}
expect(events.count == 4 && events.first == .version && events.last == .voice(hex("ad 00")), "messages survive arriving byte by byte")
if events.count == 4, case .request(11, let body) = events[2] {
    expect(AccessoryLink.codec(in: body) == .msbc && AccessoryLink.dialog(inStartSpeech: body) == 1, "start of speech names its codec and turn")
} else { expect(false, "start of speech is recognised") }
// Replies recorded from a WH-1000XM5.
var sony = AccessoryLink.Reader()
expect(sony.add(hex("10 00 14 08 0a 4a 10 7a 0e 0a 04 08 01 10 01 12 06 08 ff ff ff ff 07"))
    == [.reply(.init(command: 10, error: 0, codec: .opus32k, dialog: 0x7fff_ffff))], "an open mic names its codec and conversation")
expect(sony.add(hex("10 00 08 08 0a 4a 04 08 04 7a 00")) == [.reply(.init(command: 10, error: 4, codec: nil))], "a refused mic is recognised")
expect(sony.add(hex("10 00 0a 08 15 4a 06 52 04 08 01 10 01 10 00 06 08 15 4a 02 52 00"))
    == [.reply(.init(command: 21, error: 0, needsSetup: true)), .reply(.init(command: 21, error: 0))], "a headset says whether it needs setting up")
expect(AccessoryLink.speechState(.speaking) == hex("10 00 06 08 0e 72 02 08 03") && AccessoryLink.request(.overrideAssistant) == hex("10 00 05 08 16 b2 01 00"),
       "speech state and setup are encoded right")
expect(!MicLimits.canOpenAll(phoneLink: 2, assistant: 0) && MicLimits.canOpenAll(phoneLink: 1, assistant: 0), "the Mac opens one ordinary Bluetooth mic")
expect(!MicLimits.canOpenAll(phoneLink: 1, assistant: 1) && MicLimits.canOpenAll(phoneLink: 0, assistant: 2), "an open phone-link mic blocks assistant mics")
expect(MicLimits.start(canOpenAll: true, isChosen: false, keepsQuality: true, assistant: 0) == .all, "both mics are the default when nothing is lost")
expect(MicLimits.start(canOpenAll: true, isChosen: false, keepsQuality: false, assistant: 0) == .mac, "the default never lowers the movie's quality")
expect(MicLimits.start(canOpenAll: true, isChosen: false, keepsQuality: true, assistant: 1) == .mac && MicLimits.start(canOpenAll: false, isChosen: false, keepsQuality: true, assistant: 1) == .mac, "an assistant mic opens only after someone picks it")
expect(MicLimits.start(canOpenAll: false, isChosen: true, keepsQuality: true, assistant: 1) == .assistant, "a chosen pair that can't open both uses the assistant mic")
func gated(_ onlyWearer: Bool) -> (wearer: Float, nearby: Float, whisper: Float) {
    var gate = SpeechGate(sampleRate: 48000), sound = tone(0.1) + tone(0, seconds: 1.5) + tone(0.006) + tone(0, seconds: 8) + tone(0.02)
    sound.withUnsafeMutableBufferPointer { b in for i in stride(from: 0, to: b.count - 480, by: 480) { gate.process(b.baseAddress! + i, count: 480, thresholdDB: -52, onlyWearer: onlyWearer) } }
    return (peak(sound[24000..<40000]), peak(sound[130000..<160000]), peak(sound[(sound.count - 24000)...]))
}
expect(gated(true).wearer > 0.09 && gated(true).nearby == 0 && gated(false).nearby > 0.005, "a headset mic leaves out quieter voices nearby")
expect(gated(true).whisper > 0.018, "the wearer's own quiet voice still gets through")
let opusTone = opusFrames(of: (0..<16000).map { 0.5 * Float(sin(2 * .pi * 300 * Double($0) / 16000)) })
let opusSound = opusTone.isEmpty ? [] : OpusVoice(frameBytes: 80)?.decode(opusTone) ?? []
expect(opusSound.count > 15000 && abs(peak(opusSound[4000..<12000]) - 0.5) < 0.05, "Opus voice decodes at the right level (\(opusSound.count) samples)")
// A headset sends its voice in lumps of 160 ms.
let lumpRing = VoiceRing(inputRate: 16000, outputRate: 48000, waitSeconds: AssistantMic.waitSeconds, slackSeconds: AssistantMic.slackSeconds)
var lumpOut: [Float] = [], lumpChunk = [Float](repeating: 0, count: 480)
for tick in 0..<500 {
    if tick % 16 == [0, 3, 1][tick / 16 % 3] { lumpRing.write([Float](repeating: 1, count: 2560), count: 2560) }
    lumpRing.read(into: &lumpChunk, count: 480); lumpOut += lumpChunk
}
expect(lumpOut[48000...].allSatisfy { $0 > 0 }, "voice that arrives in uneven lumps plays without gaps")
var broken = AccessoryLink.Reader()
expect(broken.add(hex("10 00 03 08 0b 5a")).isEmpty && broken.add(hex("10 00 05 08 37 ba 03 00")).count == 1, "a broken message is skipped")
let coded = try Data(contentsOf: URL(fileURLWithPath: "Tests/voice.msbc")), known = try Data(contentsOf: URL(fileURLWithPath: "Tests/voice.f32"))
var msbc = MSBCDecoder()
let decoded = stride(from: 0, to: coded.count, by: 101).flatMap { msbc.decode(coded.subdata(in: $0..<min($0 + 101, coded.count))) }
let wantedVoice = known.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
expect(decoded.count == wantedVoice.count && zip(decoded, wantedVoice).allSatisfy { abs($0 - $1) < 0.001 }, "mSBC voice matches ffmpeg")

let speechFile = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[1]))
let speechBuffer = AVAudioPCMBuffer(pcmFormat: speechFile.processingFormat, frameCapacity: AVAudioFrameCount(speechFile.length))!
try speechFile.read(into: speechBuffer)
let speech = Array(UnsafeBufferPointer(start: speechBuffer.floatChannelData![0], count: Int(speechBuffer.frameLength)))
for rate in [96000, 48000, 44100, 24000, 16000] {
    let step = max(1, 48000 / rate), pad = rate * 2, length = speech.count / step
    var low: Float = 0
    var audio = (0..<(pad + length + pad)).map { i -> Float in
        let white = Float.random(in: -1...1); low = low * 0.98 + white * 0.02
        return low * 0.2 + white * 0.004 + (i >= pad && i < pad + length ? speech[(i - pad) * step] * 0.3 : 0)
    }
    do {
        let isolator = try VoiceIsolator(sampleRate: Double(rate))
        var gate = SpeechGate(sampleRate: Double(rate)), status: OSStatus = 0
        audio.withUnsafeMutableBufferPointer { b in
            for i in stride(from: 0, to: b.count - 512, by: 512) {
                status |= isolator.process(b.baseAddress! + i, count: 512)
                gate.process(b.baseAddress! + i, count: 512, thresholdDB: -45)
            }
        }
        let noise = db(audio[rate..<(pad - rate / 10)]), voice = db(audio[(pad + rate / 2)..<(pad + length - rate / 2)])
        expect(status == 0 && noise < -100 && voice > -40, "voice at \(rate) Hz: noise \(noise) dB, speech \(voice) dB")
    } catch { expect(false, "voice at \(rate) Hz: \(error.localizedDescription)") }
}
exit(failures == 0 ? 0 : 1)
