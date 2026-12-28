import Foundation

/// Turns a mic's slider (0...1) into how much its voice is amplified. Half way is a normal voice.
enum MicVolume {
    private static let highest: Float = 12
    static func gain(share: Float) -> Float { highest * share * share }
    static func share(gain: Float) -> Float { min((gain / highest).squareRoot(), 1) }
}

/// Turns down a voice that gets too loud and leaves normal speech alone.
struct Softener {
    private static let threshold: Float = 0.25
    /// Above the threshold, six times louder in comes out about 1.3 times louder.
    private static let ratio: Float = 6
    private static let attackSeconds: Float = 0.003
    private static let releaseSeconds: Float = 0.25

    private var level: Float = 0
    private let attack: Float
    private let release: Float

    init(sampleRate: Double) {
        attack = 1 - exp(-1 / (Self.attackSeconds * Float(sampleRate)))
        release = 1 - exp(-1 / (Self.releaseSeconds * Float(sampleRate)))
    }

    mutating func process(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let now = abs(samples[i])
            level += (now - level) * (now > level ? attack : release)
            if level > Self.threshold { samples[i] *= pow(level / Self.threshold, 1 / Self.ratio - 1) }
        }
    }
}

/// Moves the movie's loudness smoothly: down quickly when someone speaks, back up slowly.
struct MovieGain {
    private static let downSeconds: Float = 0.06
    private static let upSeconds: Float = 0.4

    private(set) var value: Float = 1
    private let down: Float
    private let up: Float

    init(sampleRate: Double) {
        down = 1 - exp(-1 / (Self.downSeconds * Float(sampleRate)))
        up = 1 - exp(-1 / (Self.upSeconds * Float(sampleRate)))
    }

    mutating func next(target: Float) -> Float {
        value += (target - value) * (target < value ? down : up)
        return value
    }
}

/// Keeps amplified sound from distorting: it dips the moment a peak would pass the ceiling, then recovers.
struct Limiter {
    static let ceiling: Float = 0.95
    private static let releaseSeconds: Float = 0.15

    private var gain: Float = 1
    private let release: Float

    init(sampleRate: Double) { release = 1 - exp(-1 / (Self.releaseSeconds * Float(sampleRate))) }

    /// All channels share one gain, so the sound doesn't wander between the ears.
    mutating func process(_ samples: UnsafeMutablePointer<Float>, frames: Int, channels: Int) {
        for frame in 0..<frames {
            var peak: Float = 0
            for channel in 0..<channels { peak = max(peak, abs(samples[frame * channels + channel])) }
            gain = min(gain + (1 - gain) * release, peak > Self.ceiling ? Self.ceiling / peak : 1)
            guard gain < 1 else { continue }
            for channel in 0..<channels { samples[frame * channels + channel] *= gain }
        }
    }
}
