import Foundation
import Synchronization

/// Moves several volumes together while keeping the balance between them.
enum LinkedVolume {
    /// `balance` holds each device's share of the loudest one (0...1).
    static func balance(of volumes: [String: Float], previous: [String: Float]) -> [String: Float] {
        let loudest = volumes.values.max() ?? 0
        // At silence the ratio is unknowable, so keep the last good one.
        guard loudest > 0.01 else {
            return volumes.reduce(into: [:]) { $0[$1.key] = previous[$1.key] ?? 1 }
        }
        return volumes.mapValues { $0 / loudest }
    }

    static func volumes(master: Float, balance: [String: Float]) -> [String: Float] {
        let level = min(max(master, 0), 1)
        return balance.mapValues { $0 * level }
    }
}

/// Opens while someone talks and closes shortly after, so silence stays silent.
struct SpeechGate {
    static let defaultHoldSeconds: Float = 0.6
    static let attackSeconds: Float = 0.005
    static let releaseSeconds: Float = 0.15

    private let sampleRate: Float
    private static let speakingSeconds: Float = 0.2
    private var holdLeft: Float = 0
    private var speakingLeft: Float = 0
    /// Smoothed level now, and the loudest it has been lately.
    private var level: Float = 0
    private var wearerDB: Float = -120
    /// People nearby are at least this much quieter in a headset's mic than its wearer.
    private static let nearbyDropDB: Float = 20
    private static let forgetDBPerSecond: Float = 1, levelSeconds: Float = 0.1
    private var gain: Float = 0

    init(sampleRate: Double) { self.sampleRate = Float(sampleRate) }

    var isOpen: Bool { holdLeft > 0 }
    /// Ends sooner than `isOpen`, so someone else can answer without waiting for the gate to close.
    var isSpeaking: Bool { speakingLeft > 0 }

    mutating func process(_ samples: UnsafeMutablePointer<Float>, count: Int, thresholdDB: Float,
                          holdSeconds: Float = defaultHoldSeconds, onlyWearer: Bool = false) {
        guard count > 0 else { return }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let levelDB = 10 * log10(sum / Float(count) + 1e-12)
        let elapsed = Float(count) / sampleRate
        level += (sum / Float(count) - level) * min(1, elapsed / Self.levelSeconds)
        wearerDB = max(wearerDB - Self.forgetDBPerSecond * elapsed, 10 * log10(level + 1e-12))
        let isLoud = levelDB > (onlyWearer ? max(thresholdDB, wearerDB - Self.nearbyDropDB) : thresholdDB)
        holdLeft = isLoud ? holdSeconds : max(0, holdLeft - elapsed)
        speakingLeft = isLoud ? Self.speakingSeconds : max(0, speakingLeft - elapsed)
        let target: Float = isOpen ? 1 : 0
        let seconds = isOpen ? Self.attackSeconds : Self.releaseSeconds
        let step = 1 / (seconds * sampleRate)
        for i in 0..<count {
            gain = target > gain ? min(target, gain + step) : max(target, gain - step)
            samples[i] *= gain
        }
    }
}

/// Silences the MacBook mic for the headset wearer who is speaking, so they don't hear themselves.
struct OwnVoiceMute {
    /// How long the MacBook's sound waits, so a Bluetooth mic can report its wearer first.
    static let waitSeconds = 0.12
    /// The same for a mic read over the assistant channel, whose sound arrives later.
    static let assistantWaitSeconds = 0.4
    private static let closeSeconds: Float = 0.01, openSeconds: Float = 0.08
    private let closeStep: Float, openStep: Float
    private var gain: Float = 1

    init(sampleRate: Double) {
        closeStep = 1 / (Self.closeSeconds * Float(sampleRate))
        openStep = 1 / (Self.openSeconds * Float(sampleRate))
    }

    mutating func next(isWearerSpeaking: Bool) -> Float {
        gain = isWearerSpeaking ? max(0, gain - closeStep) : min(1, gain + openStep)
        return gain
    }
}

/// Lock-free single-writer, single-reader audio queue. The reader resamples and
/// absorbs clock drift between the microphone and the headphones.
final class VoiceRing: @unchecked Sendable {
    private let capacity = 1 << 16
    private let storage: UnsafeMutablePointer<Float>
    private let written = Atomic<Int>(0)
    private var position = 0.0
    private var isPrimed = false
    private let ratio: Double
    private let targetFill: Int
    private let maxFill: Int
    private let channels: Int

    /// Counts are in frames; with two channels the samples alternate left and right.
    init(inputRate: Double, outputRate: Double, channels: Int = 1, waitSeconds: Double = 0.03, slackSeconds: Double = 0.09) {
        self.channels = channels
        storage = .allocate(capacity: capacity * channels)
        storage.initialize(repeating: 0, count: capacity * channels)
        ratio = inputRate / outputRate
        targetFill = Int(inputRate * waitSeconds)
        maxFill = Int(inputRate * (waitSeconds + slackSeconds))
    }

    deinit { storage.deallocate() }

    func write(_ samples: UnsafePointer<Float>, count: Int) {
        let start = written.load(ordering: .relaxed)
        for i in 0..<count {
            let slot = ((start + i) & (capacity - 1)) * channels
            for channel in 0..<channels { storage[slot + channel] = samples[i * channels + channel] }
        }
        written.store(start + count, ordering: .releasing)
    }

    func read(into output: UnsafeMutablePointer<Float>, count: Int) {
        let end = written.load(ordering: .acquiring)
        let needed = Int(Double(count) * ratio) + 2
        let fill = end - Int(position)
        if fill > maxFill + needed { position = Double(end - targetFill - needed) }
        if !isPrimed, end - Int(position) >= targetFill + needed { isPrimed = true }
        guard isPrimed, end - Int(position) >= needed else {
            isPrimed = false
            for i in 0..<(count * channels) { output[i] = 0 }
            return
        }
        for i in 0..<count {
            let index = Int(position)
            let fraction = Float(position - Double(index))
            let here = (index & (capacity - 1)) * channels, next = ((index + 1) & (capacity - 1)) * channels
            for channel in 0..<channels {
                let a = storage[here + channel], b = storage[next + channel]
                output[i * channels + channel] = a + (b - a) * fraction
            }
            position += ratio
        }
    }
}

enum MicLimits {
    /// The Mac keeps only one Bluetooth mic open over the phone-call link; a second one goes silent.
    /// While one is open, macOS tells every headset that a call is active, and headsets then refuse
    /// to open their assistant mic (error 7, busy).
    static func canOpenAll(phoneLink: Int, assistant: Int) -> Bool { phoneLink == 0 || (phoneLink == 1 && assistant == 0) }

    enum Start: Equatable { case all, assistant, mac }

    /// What "both headphone mics" opens. Until someone picks a mic, it must neither lower the movie's quality
    /// nor open an assistant mic, because that can change the voice assistant set on the headphones for good.
    static func start(canOpenAll: Bool, isChosen: Bool, keepsQuality: Bool, assistant: Int) -> Start {
        if canOpenAll, isChosen || (keepsQuality && assistant == 0) { return .all }
        return isChosen && assistant > 0 ? .assistant : .mac
    }
}

/// Battery levels from macOS's Bluetooth report, by lowercase address ("00-11-22-33-44-55").
enum Battery {
    private static let ears = ["device_batteryLevelLeft", "device_batteryLevelRight"]

    static func parse(_ report: Data) -> [String: Int] {
        guard let root = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        let devices = controllers.flatMap { $0["device_connected"] as? [[String: [String: Any]]] ?? [] }.flatMap(\.values)
        return devices.reduce(into: [:]) { levels, device in
            func level(_ key: String) -> Int? { (device[key] as? String).flatMap { Int($0.filter(\.isNumber)) } }
            guard let address = device["device_address"] as? String,
                  let lowest = level("device_batteryLevelMain") ?? ears.compactMap(level).min() else { return }
            levels[address.lowercased().replacingOccurrences(of: ":", with: "-")] = lowest
        }
    }
}

/// The first device in a joined output sets the timing; the others are adjusted to follow it.
enum MainClock {
    static func order<Item>(_ items: [Item], main: String?, id: (Item) -> String) -> [Item] {
        items.filter { id($0) == main } + items.filter { id($0) != main }
    }

    /// The highest sample rate leads, so no headset is held back; ties go to the first.
    static func automatic<Item>(_ items: [Item], rate: (Item) -> Double) -> Item? {
        items.reduce(nil) { best, item in best.map { rate(item) > rate($0) ? item : $0 } ?? item }
    }
}

enum Version {
    static func isNewer(_ tag: String, than current: String) -> Bool {
        let new = numbers(tag), old = numbers(current)
        for i in 0..<max(new.count, old.count) {
            let a = i < new.count ? new[i] : 0, b = i < old.count ? old[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    }
}
