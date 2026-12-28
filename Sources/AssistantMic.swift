import Foundation
import IOBluetooth
import os

/// Listens to a headset's mic over its voice-assistant channel. The phone-call link stays closed,
/// so the movie keeps its normal quality. Nothing is sent to an assistant. Use it on the main thread.
final class AssistantMic: NSObject, IOBluetoothRFCOMMChannelDelegate {
    enum State: Equatable { case connecting, listening, failed(String) }

    static let sampleRate = OpusVoice.sampleRate
    /// The voice arrives in lumps of 160 ms, up to 280 ms apart, so playback has to wait longer than for an ordinary mic.
    static let waitSeconds = 0.3, slackSeconds = 0.2

    private(set) var state = State.connecting { didSet { if state != oldValue { onState?(state) } } }
    var onState: ((State) -> Void)?
    /// 16 kHz mono samples, for each voice path that uses this mic.
    var listeners: [ObjectIdentifier: ([Float]) -> Void] = [:]

    private let device: IOBluetoothDevice
    private var channel: IOBluetoothRFCOMMChannel?
    private var reader = AccessoryLink.Reader()
    private var decode: ((Data) -> [Float])?
    private var nextDialog = AccessoryLink.firstDialog
    /// The conversation the headset has open.
    private var dialog: UInt64?
    private var timer: Timer?
    private var failures = 0
    /// The headset's last reason for refusing its mic.
    private var refusal: UInt64?
    private static let busy: UInt64 = 7
    private static let log = Logger(subsystem: "uz.rasulov.movieduo", category: "voice")
    private var lastActivity = Date.now
    private var isStopped = false

    private static let heartbeat: TimeInterval = 2, silenceLimit: TimeInterval = 3
    private static let maxFailures = 3
    private static let closingTime: TimeInterval = 0.5
    /// A headset needs a moment between closing the channel and opening it again.
    private static var isFreeAt = Date.distantPast

    static func isSupported(address: String) -> Bool { IOBluetoothDevice(addressString: address).flatMap(channelID) != nil }

    private static func channelID(of device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        let digits = Array(AccessoryLink.serviceUUID)
        let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
        var id: BluetoothRFCOMMChannelID = 0
        guard let record = device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: bytes, length: bytes.count)),
              record.getRFCOMMChannelID(&id) == kIOReturnSuccess else { return nil }
        return id
    }

    init?(address: String) {
        guard let device = IOBluetoothDevice(addressString: address) else { return nil }
        self.device = device
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, Self.isFreeAt.timeIntervalSinceNow)) { [weak self] in self?.open() }
    }

    private func open() {
        guard !isStopped else { return }
        guard let id = Self.channelID(of: device) else { return fail("has no assistant channel") }
        let status = device.openRFCOMMChannelAsync(&channel, withChannelID: id, delegate: self)
        if status != kIOReturnSuccess { fail("didn’t open its mic (\(status))") }
    }

    /// Ends the conversation before closing the channel. A headset left in the middle of one keeps the movie muted.
    func stop() {
        guard !isStopped else { return }
        isStopped = true
        timer?.invalidate()
        listeners = [:]
        onState = nil
        guard let channel else { return }
        endTurn()
        send(AccessoryLink.speechState(.idle))
        Self.isFreeAt = .now + Self.closingTime * 2
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closingTime) {
            channel.setDelegate(nil)
            channel.close()
            self.channel = nil
        }
    }

    /// Lets the goodbye reach the headsets before the app quits.
    static func finishClosing() { if isFreeAt > .now { RunLoop.main.run(until: isFreeAt) } }

    private func fail(_ reason: String) {
        timer?.invalidate()
        state = .failed(reason)
    }

    private func send(_ data: Data) {
        var bytes = [UInt8](data)
        guard let channel, channel.writeAsync(&bytes, length: UInt16(bytes.count), refcon: nil) != kIOReturnSuccess, !isStopped else { return }
        fail("lost its mic connection")
    }

    private func askForMic() {
        lastActivity = .now
        send(AccessoryLink.provideSpeech(dialog: nextDialog))
        nextDialog += 1
    }

    private func endTurn() {
        if let dialog { send(AccessoryLink.stopSpeech(dialog: dialog)) }
        dialog = nil
    }

    private func tryAgain(_ reason: String) {
        failures += 1
        guard failures < Self.maxFailures else { return fail(refusal == Self.busy ? "won’t open its mic during a call" : reason) }
        endTurn()
        askForMic()
    }

    private func useCodec(_ codec: AccessoryLink.Codec) {
        switch codec {
        case .opus32k: decode = OpusVoice(frameBytes: 80)?.decode
        case .opus16k: decode = OpusVoice(frameBytes: 40)?.decode
        case .msbc:
            var decoder = MSBCDecoder()
            decode = { decoder.decode($0) }
        case .pcm: decode = nil
        }
        if decode == nil { fail("sends its voice in a format Movie Duo can’t read") }
    }

    private func handle(_ event: AccessoryLink.Event) {
        switch event {
        case .version: break
        case .voice(let data):
            lastActivity = .now
            failures = 0
            if state != .listening {
                state = .listening
                send(AccessoryLink.speechState(.speaking)) // headsets play the movie while the assistant speaks
            }
            guard let samples = decode?(data) else { return }
            listeners.values.forEach { $0(samples) }
        case .request(let command, let body): answer(command, body)
        case .reply(let reply): read(reply)
        }
    }

    private func answer(_ command: UInt64, _ body: Data) {
        send(AccessoryLink.reply(command))
        switch AccessoryLink.Command(rawValue: command) {
        case .startSpeech: // someone pressed the assistant button
            dialog = AccessoryLink.dialog(inStartSpeech: body) ?? dialog
            AccessoryLink.codec(in: body).map(useCodec)
        case .stopSpeech, .endpointSpeech: // headsets may end a turn by themselves
            dialog = nil
            askForMic()
        case .resetConnection: fail("closed its mic connection")
        default: break
        }
    }

    private func read(_ reply: AccessoryLink.Reply) {
        switch AccessoryLink.Command(rawValue: reply.command) {
        case .getDeviceConfiguration:
            if reply.needsSetup {
                send(AccessoryLink.request(.overrideAssistant))
                send(AccessoryLink.request(.completeSetup))
            }
            askForMic()
        case .provideSpeech where reply.error == 0:
            dialog = reply.dialog
            refusal = nil
            useCodec(reply.codec ?? .pcm)
        case .provideSpeech: // the heartbeat asks again
            dialog = nil
            refusal = reply.error
            Self.log.info("the headset refused its mic, error \(reply.error, privacy: .public)")
        default: break
        }
    }

    // MARK: IOBluetoothRFCOMMChannelDelegate

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard !isStopped else { return }
        guard error == kIOReturnSuccess else { return fail("didn’t open its mic (\(error))") }
        lastActivity = .now
        // Without a heartbeat the headset hangs up after five seconds.
        timer = Timer.scheduledTimer(withTimeInterval: Self.heartbeat, repeats: true) { [weak self] _ in
            guard let self else { return }
            send(AccessoryLink.request(.keepAlive))
            if Date.now.timeIntervalSince(lastActivity) > Self.silenceLimit { tryAgain("didn’t send its mic’s sound") }
        }
        send(AccessoryLink.request(.keepAlive))
        send(AccessoryLink.request(.getDeviceConfiguration))
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        guard !isStopped else { return }
        reader.add(Data(bytes: pointer, count: length)).forEach(handle)
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        channel = nil
        guard !isStopped else { return }
        if case .failed = state { return }
        fail("closed its mic connection")
    }
}
