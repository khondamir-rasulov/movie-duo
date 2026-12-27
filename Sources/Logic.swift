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
    private var holdLeft: Float = 0
    private var gain: Float = 0

    init(sampleRate: Double) { self.sampleRate = Float(sampleRate) }

    var isOpen: Bool { holdLeft > 0 }

    mutating func process(_ samples: UnsafeMutablePointer<Float>, count: Int, thresholdDB: Float,
                          holdSeconds: Float = defaultHoldSeconds) {
        guard count > 0 else { return }
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let levelDB = 10 * log10(sum / Float(count) + 1e-12)
        holdLeft = levelDB > thresholdDB ? holdSeconds : max(0, holdLeft - Float(count) / sampleRate)
        let target: Float = isOpen ? 1 : 0
        let seconds = isOpen ? Self.attackSeconds : Self.releaseSeconds
        let step = 1 / (seconds * sampleRate)
        for i in 0..<count {
            gain = target > gain ? min(target, gain + step) : max(target, gain - step)
            samples[i] *= gain
        }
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

    init(inputRate: Double, outputRate: Double) {
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
        ratio = inputRate / outputRate
        targetFill = Int(inputRate * 0.03)
        maxFill = Int(inputRate * 0.12)
    }

    deinit { storage.deallocate() }

    func write(_ samples: UnsafePointer<Float>, count: Int) {
        let start = written.load(ordering: .relaxed)
        for i in 0..<count { storage[(start + i) & (capacity - 1)] = samples[i] }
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
            for i in 0..<count { output[i] = 0 }
            return
        }
        for i in 0..<count {
            let index = Int(position)
            let fraction = Float(position - Double(index))
            let a = storage[index & (capacity - 1)], b = storage[(index + 1) & (capacity - 1)]
            output[i] = a + (b - a) * fraction
            position += ratio
        }
    }
}
