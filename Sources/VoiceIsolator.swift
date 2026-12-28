import AudioToolbox

struct AudioError: LocalizedError {
    let action: String
    let status: OSStatus
    var errorDescription: String? { "\(action) failed (\(status))" }
}

func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw AudioError(action: action, status: status) }
}

/// Apple's voice isolation unit, driven directly so it can run inside a mic callback.
final class VoiceIsolator {
    static let maxFrames = 4096
    private var unit: AudioUnit?
    private var sampleTime = 0.0
    private let input = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)

    init(sampleRate: Double) throws {
        input.initialize(repeating: 0, count: Self.maxFrames)
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw AudioError(action: "Finding voice isolation", status: -1)
        }
        try check(AudioComponentInstanceNew(component, &unit), "Loading voice isolation")
        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        let formatSize = UInt32(MemoryLayout.size(ofValue: format))
        for scope in [kAudioUnitScope_Input, kAudioUnitScope_Output] {
            try check(AudioUnitSetProperty(unit!, kAudioUnitProperty_StreamFormat, scope, 0, &format, formatSize), "Setting voice format")
        }
        var frames = UInt32(Self.maxFrames)
        try check(AudioUnitSetProperty(unit!, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, 4), "Setting block size")
        // The high-quality model leaves less noise under a voice, for 36 ms more delay.
        try check(AudioUnitSetParameter(unit!, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0,
                                        Float(kAUSoundIsolationSoundType_HighQualityVoice), 0), "Choosing the voice model")
        var callback = AURenderCallbackStruct(inputProc: { context, _, _, _, frames, data in
            let me = Unmanaged<VoiceIsolator>.fromOpaque(context).takeUnretainedValue()
            guard let data, let target = data.pointee.mBuffers.mData else { return -1 }
            memcpy(target, me.input, Int(frames) * 4)
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try check(AudioUnitSetProperty(unit!, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                       &callback, UInt32(MemoryLayout.size(ofValue: callback))), "Connecting voice input")
        try check(AudioUnitInitialize(unit!), "Starting voice isolation")
    }

    deinit {
        if let unit { AudioUnitUninitialize(unit); AudioComponentInstanceDispose(unit) }
        input.deallocate()
    }

    func process(_ samples: UnsafeMutablePointer<Float>, count: Int) -> OSStatus {
        guard let unit, count <= Self.maxFrames else { return kAudioUnitErr_TooManyFramesToProcess }
        memcpy(input, samples, count * 4)
        var time = AudioTimeStamp()
        time.mSampleTime = sampleTime
        time.mFlags = .sampleTimeValid
        sampleTime += Double(count)
        var flags = AudioUnitRenderActionFlags()
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(count * 4), mData: samples))
        return AudioUnitRender(unit, &flags, &time, 0, UInt32(count), &list)
    }
}
