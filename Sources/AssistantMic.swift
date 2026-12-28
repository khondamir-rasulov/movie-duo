import Foundation
import IOBluetooth

/// Listens to a headset's mic over its voice-assistant channel. The phone-call link stays closed,
/// so the movie keeps its normal quality. Use it on the main thread.
final class AssistantMic: NSObject, IOBluetoothRFCOMMChannelDelegate {
    enum State: Equatable { case connecting, ready, listening, failed(String) }

    private(set) var state = State.connecting { didSet { if state != oldValue { onState?(state) } } }
    var onState: ((State) -> Void)?
    /// 16 kHz mono samples.
    var onVoice: (([Float]) -> Void)?
    /// Every message, for finding out what a headset does.
    var onEvent: ((AccessoryLink.Event) -> Void)?

    private var channel: IOBluetoothRFCOMMChannel?
    private var reader = AccessoryLink.Reader()
    private var decoder = MSBCDecoder()
    private var dialog: UInt64 = 0
    private var timer: Timer?
    private var refusals = 0
    private static let heartbeat: TimeInterval = 2
    private static let maxRefusals = 3

    static func isSupported(_ device: IOBluetoothDevice) -> Bool { channelID(of: device) != nil }

    private static func channelID(of device: IOBluetoothDevice) -> BluetoothRFCOMMChannelID? {
        let bytes = stride(from: 0, to: AccessoryLink.serviceUUID.count, by: 2).compactMap { at -> UInt8? in
            let start = AccessoryLink.serviceUUID.index(AccessoryLink.serviceUUID.startIndex, offsetBy: at)
            return UInt8(AccessoryLink.serviceUUID[start..<AccessoryLink.serviceUUID.index(start, offsetBy: 2)], radix: 16)
        }
        var id: BluetoothRFCOMMChannelID = 0
        guard let record = device.getServiceRecord(for: IOBluetoothSDPUUID(bytes: bytes, length: bytes.count)),
              record.getRFCOMMChannelID(&id) == kIOReturnSuccess else { return nil }
        return id
    }

    func start(_ device: IOBluetoothDevice) {
        guard let id = Self.channelID(of: device) else { return state = .failed("no assistant channel") }
        let status = device.openRFCOMMChannelAsync(&channel, withChannelID: id, delegate: self)
        if status != kIOReturnSuccess { state = .failed("opening the channel: \(status)") }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if state == .listening { send(AccessoryLink.stopSpeech(dialog: dialog)) }
        channel?.setDelegate(nil)
        channel?.close()
        channel = nil
    }

    private func send(_ data: Data) {
        guard let channel else { return }
        var bytes = [UInt8](data)
        let status = channel.writeAsync(&bytes, length: UInt16(bytes.count), refcon: nil)
        if status != kIOReturnSuccess { state = .failed("sending: \(status)") }
    }

    private func askForMic() {
        dialog += 1
        send(AccessoryLink.provideSpeech(dialog: dialog))
    }

    private func handle(_ event: AccessoryLink.Event) {
        onEvent?(event)
        switch event {
        case .version: break
        case .voice(let data):
            state = .listening
            refusals = 0
            onVoice?(decoder.decode(data))
        case .request(let command, let body):
            send(AccessoryLink.reply(command))
            switch AccessoryLink.Command(rawValue: command) {
            case .startSpeech: dialog = AccessoryLink.dialog(inStartSpeech: body) ?? dialog // someone pressed the assistant button
            case .stopSpeech, .endpointSpeech: state = .ready; askForMic() // headsets end a turn by themselves
            case .resetConnection: state = .failed("the headset closed the channel")
            default: break
            }
        case .reply(let command, let error, _):
            guard command == AccessoryLink.Command.provideSpeech.rawValue, error != 0 else { return }
            refusals += 1
            if refusals >= Self.maxRefusals { state = .failed("the headset refused its mic (\(error))") }
        }
    }

    // MARK: IOBluetoothRFCOMMChannelDelegate

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        guard error == kIOReturnSuccess else { return state = .failed("opening the channel: \(error)") }
        state = .ready
        // Without a heartbeat the headset hangs up after five seconds.
        timer = Timer.scheduledTimer(withTimeInterval: Self.heartbeat, repeats: true) { [weak self] _ in
            guard let self else { return }
            send(AccessoryLink.request(.keepAlive))
            if state == .ready { askForMic() }
        }
        send(AccessoryLink.request(.keepAlive))
        askForMic()
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data pointer: UnsafeMutableRawPointer!, length: Int) {
        reader.add(Data(bytes: pointer, count: length)).forEach(handle)
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        timer?.invalidate()
        if case .failed = state { return }
        state = .failed("the channel closed")
    }
}
