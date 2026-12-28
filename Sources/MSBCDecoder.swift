import Foundation

/// Decodes mSBC, the voice codec Bluetooth headsets use: 57-byte frames holding 7.5 ms at 16 kHz.
/// macOS has no public decoder for it. Follows the SBC decoder in the Bluetooth A2DP specification.
struct MSBCDecoder {
    static let sampleRate = 16_000.0, frameLength = 57, frameSamples = 120
    private static let sync: UInt8 = 0xad
    private static let blocks = 15, bands = 8, bitpool = 26
    private static let loudnessOffset = [-2, 0, 0, 0, 0, 0, 0, 1]

    private var pending: [UInt8] = []
    private var history = [Float](repeating: 0, count: 160)

    mutating func decode(_ data: Data) -> [Float] {
        pending += data
        var output: [Float] = [], at = 0
        while pending.count - at >= Self.frameLength {
            guard pending[at] == Self.sync, pending[at + 1] == 0, pending[at + 2] == 0 else { at += 1; continue }
            output += frame(Array(pending[at..<(at + Self.frameLength)]))
            at += Self.frameLength
        }
        pending.removeFirst(at)
        return output
    }

    private mutating func frame(_ bytes: [UInt8]) -> [Float] {
        var bit = 32 // after sync, two reserved bytes and the checksum
        func read(_ count: Int) -> Int {
            var value = 0
            for _ in 0..<count { value = value << 1 | Int(bytes[bit >> 3] >> UInt8(7 - bit & 7) & 1); bit += 1 }
            return value
        }
        let scales = (0..<Self.bands).map { _ in read(4) }
        let bits = Self.allocate(scales)
        var output: [Float] = []
        output.reserveCapacity(Self.frameSamples)
        for _ in 0..<Self.blocks {
            let samples = (0..<Self.bands).map { band -> Float in
                guard bits[band] > 0 else { return 0 }
                let levels = Float(1 << bits[band] - 1)
                return Float(1 << (scales[band] + 1)) * ((Float(read(bits[band])) * 2 + 1) / levels - 1)
            }
            output += synthesize(samples)
        }
        return output
    }

    /// Shares the frame's bits between the bands, the same way the encoder did.
    private static func allocate(_ scales: [Int]) -> [Int] {
        let need = scales.enumerated().map { band, scale -> Int in
            guard scale > 0 else { return -5 }
            let loudness = scale - loudnessOffset[band]
            return loudness > 0 ? loudness / 2 : loudness
        }
        var count = 0, slice = 0, level = (need.max() ?? 0) + 1
        repeat {
            level -= 1
            count += slice
            slice = need.reduce(0) { $0 + ($1 > level + 1 && $1 < level + 16 ? 1 : $1 == level + 1 ? 2 : 0) }
        } while count + slice < bitpool
        if count + slice == bitpool { count += slice; level -= 1 }
        var bits = need.map { $0 < level + 2 ? 0 : min($0 - level, 16) }
        for band in 0..<bands where count < bitpool {
            if bits[band] >= 2, bits[band] < 16 { bits[band] += 1; count += 1 } else if need[band] == level + 1, bitpool > count + 1 { bits[band] = 2; count += 2 }
        }
        for band in 0..<bands where count < bitpool && bits[band] < 16 { bits[band] += 1; count += 1 }
        return bits
    }

    private mutating func synthesize(_ samples: [Float]) -> [Float] {
        history = (0..<16).map { row in (0..<Self.bands).reduce(Float(0)) { $0 + Self.cosines[row][$1] * samples[$1] } } + history.dropLast(16)
        return (0..<Self.bands).map { column in
            let sum = (0..<5).reduce(Float(0)) { sum, i in
                sum + history[i * 32 + column] * Self.window[i * 16 + column] + history[i * 32 + 24 + column] * Self.window[i * 16 + 8 + column]
            }
            return sum * Float(-Self.bands) / 32768
        }
    }

    private static let cosines: [[Float]] = (0..<16).map { row in
        (0..<bands).map { band in Float(cos((Double(band) + 0.5) * Double(row + 4) * .pi / 8)) }
    }
    private static let window: [Float] = [
        0, 1.56575398e-04, 3.43256425e-04, 5.54620202e-04, 8.23919506e-04, 1.13992507e-03, 1.47640169e-03, 1.78371725e-03,
        2.01182542e-03, 2.10371989e-03, 1.99454554e-03, 1.61656283e-03, 9.02154502e-04, -1.78805361e-04, -1.64973098e-03, -3.49717454e-03,
        5.65949473e-03, 8.02941163e-03, 1.04584443e-02, 1.27472335e-02, 1.46525263e-02, 1.59045603e-02, 1.62208471e-02, 1.53184106e-02,
        1.29371806e-02, 8.85757540e-03, 2.92408442e-03, -4.91578024e-03, -1.46404076e-02, -2.61098752e-02, -3.90751381e-02, -5.31873032e-02,
        6.79989431e-02, 8.29847578e-02, 9.75753918e-02, 1.11196689e-01, 1.23264548e-01, 1.33264415e-01, 1.40753505e-01, 1.45389847e-01,
        1.46955068e-01, 1.45389847e-01, 1.40753505e-01, 1.33264415e-01, 1.23264548e-01, 1.11196689e-01, 9.75753918e-02, 8.29847578e-02,
        -6.79989431e-02, -5.31873032e-02, -3.90751381e-02, -2.61098752e-02, -1.46404076e-02, -4.91578024e-03, 2.92408442e-03, 8.85757540e-03,
        1.29371806e-02, 1.53184106e-02, 1.62208471e-02, 1.59045603e-02, 1.46525263e-02, 1.27472335e-02, 1.04584443e-02, 8.02941163e-03,
        -5.65949473e-03, -3.49717454e-03, -1.64973098e-03, -1.78805361e-04, 9.02154502e-04, 1.61656283e-03, 1.99454554e-03, 2.10371989e-03,
        2.01182542e-03, 1.78371725e-03, 1.47640169e-03, 1.13992507e-03, 8.23919506e-04, 5.54620202e-04, 3.43256425e-04, 1.56575398e-04
    ]
}
