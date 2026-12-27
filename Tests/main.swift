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
