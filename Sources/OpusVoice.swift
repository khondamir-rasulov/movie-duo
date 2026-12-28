import AVFoundation

/// Decodes the Opus voice a headset sends: 16 kHz mono in 20 ms frames of a fixed size.
final class OpusVoice {
    static let sampleRate = 16_000.0
    private static let framesPerPacket: UInt32 = 320
    private let frameBytes: Int
    private let converter: AVAudioConverter

    /// `frameBytes` is 80 at 32 kbit/s and 40 at 16 kbit/s.
    init?(frameBytes: Int) {
        var description = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: Self.framesPerPacket, mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        guard let coded = AVAudioFormat(streamDescription: &description),
              let plain = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: coded, to: plain) else { return nil }
        self.frameBytes = frameBytes
        self.converter = converter
    }

    /// One message holds one or more whole frames.
    func decode(_ message: Data) -> [Float] {
        let bytes = [UInt8](message)
        return stride(from: 0, through: bytes.count - frameBytes, by: frameBytes).flatMap { decode(frame: bytes[$0..<($0 + frameBytes)]) }
    }

    private func decode(frame: ArraySlice<UInt8>) -> [Float] {
        let packet = AVAudioCompressedBuffer(format: converter.inputFormat, packetCapacity: 1, maximumPacketSize: frameBytes)
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: Self.framesPerPacket * 2) else { return [] }
        frame.withUnsafeBytes { packet.data.copyMemory(from: $0.baseAddress!, byteCount: frameBytes) }
        packet.byteLength = UInt32(frameBytes)
        packet.packetCount = 1
        packet.packetDescriptions?[0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(frameBytes))
        var isUsed = false, problem: NSError?
        let status = converter.convert(to: out, error: &problem) { _, need in
            need.pointee = isUsed ? .noDataNow : .haveData
            defer { isUsed = true }
            return isUsed ? nil : packet
        }
        guard status != .error, let samples = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: samples, count: Int(out.frameLength)))
    }
}
