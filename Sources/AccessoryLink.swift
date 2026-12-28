import Foundation

/// The voice-assistant protocol many Bluetooth headphones speak (Alexa Mobile Accessory). It carries
/// the headset's mic over a data channel instead of the phone-call link, so the movie can keep its
/// full quality. Message layout: https://github.com/sizeak/xm3-ama-bridge (MIT).
enum AccessoryLink {
    static let serviceUUID = "931c7e8a540f4686b798e8df0a2ad9f7"

    enum Command: UInt64 {
        case provideSpeech = 10, startSpeech = 11, stopSpeech = 12, endpointSpeech = 13, notifySpeechState = 14
        case getDeviceInformation = 20, getDeviceConfiguration = 21, overrideAssistant = 22, completeSetup = 24
        case resetConnection = 51, keepAlive = 55, getCentralInformation = 103
    }
    enum Codec: UInt64 { case pcm = 0, opus32k = 1, opus16k = 2, msbc = 3 }

    enum SpeechState: UInt64 { case idle = 0, listening = 1, processing = 2, speaking = 3 }

    struct Reply: Equatable {
        let command: UInt64, error: UInt64
        var codec: Codec?
        /// The headset's own number for the conversation. It ignores a stop that names any other.
        var dialog: UInt64?
        /// True until the headset has been told to use this assistant.
        var needsSetup = false
    }

    enum Event: Equatable {
        case version
        case request(command: UInt64, body: Data)
        case reply(Reply)
        case voice(Data)
    }

    private static let replyField: UInt64 = 9, configurationField: UInt64 = 10, dialogField: UInt64 = 14, speechProviderField: UInt64 = 15
    private static let versionLength = 20

    // MARK: Sending

    static func request(_ command: Command, _ body: Data = Data()) -> Data {
        frame(number(1, command.rawValue) + bytes(command.rawValue, body))
    }
    static func reply(_ command: UInt64) -> Data { frame(number(1, command) + bytes(replyField, Data())) }
    /// Conversations started from this side are numbered from here; headsets refuse lower numbers.
    static let firstDialog: UInt64 = 0x8000_0001
    /// Asks the headset to open its mic.
    static func provideSpeech(dialog: UInt64) -> Data { request(.provideSpeech, bytes(1, number(1, dialog))) }
    static func stopSpeech(dialog: UInt64) -> Data { request(.stopSpeech, bytes(2, number(1, dialog))) }

    static func speechState(_ state: SpeechState) -> Data {
        request(.notifySpeechState, state == .idle ? Data() : number(1, state.rawValue))
    }

    private static func frame(_ body: Data) -> Data {
        body.count < 256 ? Data([0x10, 0x00, UInt8(body.count)]) + body
            : Data([0x10, 0x01, UInt8(body.count >> 8), UInt8(body.count & 255)]) + body
    }
    private static func varint(_ value: UInt64) -> Data {
        var rest = value, out = Data()
        while rest >= 0x80 { out.append(UInt8(rest & 0x7f) | 0x80); rest >>= 7 }
        return out + [UInt8(rest)]
    }
    private static func number(_ field: UInt64, _ value: UInt64) -> Data { varint(field << 3) + varint(value) }
    private static func bytes(_ field: UInt64, _ value: Data) -> Data { varint(field << 3 | 2) + varint(UInt64(value.count)) + value }

    // MARK: Receiving

    /// Collects bytes as they arrive and cuts them into messages.
    struct Reader {
        private var pending: [UInt8] = []

        mutating func add(_ data: Data) -> [Event] {
            pending += data
            var events: [Event] = []
            while let (event, length) = next() {
                pending.removeFirst(length)
                if let event { events.append(event) }
            }
            return events
        }

        private func next() -> (Event?, Int)? {
            guard let first = pending.first else { return nil }
            // The greeting has no length. Answering it confuses some headsets, so it's only noted.
            if first == 0xfe { return pending.count >= versionLength ? (.version, versionLength) : nil }
            guard pending.count >= 3 else { return nil }
            let header = Int(pending[0]) << 8 | Int(pending[1]), isLong = header & 1 == 1, start = isLong ? 4 : 3
            guard pending.count >= start else { return nil }
            let length = isLong ? Int(pending[2]) << 8 | Int(pending[3]) : Int(pending[2])
            guard pending.count >= start + length else { return nil }
            let body = Data(pending[start..<(start + length)]), stream = header >> 7 & 0x1f
            return (stream == 0 ? message(body) : .voice(body), start + length)
        }

        private func message(_ body: Data) -> Event? {
            guard let fields = Fields(body), let command = fields.numbers[1] else { return nil }
            guard let reply = fields.data[replyField] else { return .request(command: command, body: fields.data[command] ?? Data()) }
            let inner = Fields(reply), provider = inner?.data[speechProviderField], setup = inner?.data[configurationField].flatMap(Fields.init)
            return .reply(Reply(command: command, error: inner?.numbers[1] ?? 0, codec: codec(in: provider),
                                dialog: (provider.flatMap(Fields.init)?.data[2] ?? inner?.data[dialogField]).flatMap(Fields.init)?.numbers[1],
                                needsSetup: setup.map { $0.numbers[1] == 1 || $0.numbers[2] == 1 } ?? false))
        }
    }

    /// The codec named in a start-speech request or a speech reply; both keep it in the same place.
    static func codec(in body: Data?) -> Codec? {
        guard let body, let settings = Fields(body)?.data[1], let fields = Fields(settings) else { return nil }
        return Codec(rawValue: fields.numbers[2] ?? 0)
    }
    static func dialog(inStartSpeech body: Data) -> UInt64? { Fields(body)?.data[3].flatMap(Fields.init)?.numbers[1] }

    private struct Fields {
        private(set) var numbers: [UInt64: UInt64] = [:], data: [UInt64: Data] = [:]

        init?(_ message: Data) {
            let input = [UInt8](message)
            var at = 0
            func varint() -> UInt64? {
                var value: UInt64 = 0
                for shift in stride(from: UInt64(0), to: 64, by: 7) {
                    guard at < input.count else { return nil }
                    let byte = input[at]
                    at += 1
                    value |= UInt64(byte & 0x7f) << shift
                    if byte < 0x80 { return value }
                }
                return nil
            }
            while at < input.count {
                guard let tag = varint() else { return nil }
                switch tag & 7 {
                case 0: guard let value = varint() else { return nil }; numbers[tag >> 3] = value
                case 2:
                    guard let length = varint(), length <= UInt64(input.count - at) else { return nil }
                    data[tag >> 3] = Data(input[at..<(at + Int(length))])
                    at += Int(length)
                case 1: at += 8
                case 5: at += 4
                default: return nil
                }
            }
        }
    }
}
