import AudioToolbox
import CoreAudio
import Foundation

struct AudioDevice: Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: UInt32
    let hasInput: Bool
    let hasOutput: Bool

    var isBluetooth: Bool { transport == kAudioDeviceTransportTypeBluetooth }
    /// The Mac's own jack shows up as separate devices from the speakers and the built-in mic.
    var isJack: Bool { transport == kAudioDeviceTransportTypeBuiltIn && uid.hasPrefix(Self.jackPrefix) }
    var isMacMic: Bool { transport == kAudioDeviceTransportTypeBuiltIn && hasInput && !isJack }
    var isWired: Bool { isJack || transport == kAudioDeviceTransportTypeUSB }
    var isHeadset: Bool { hasOutput && (isBluetooth || isWired) }
    private static let jackPrefix = "BuiltInHeadphone"

    /// The same for a headset's output and its mic, which are separate devices:
    /// "00-11-22-33-44-55:output" and ":input", or a USB name ending in ":1" and ":2".
    var address: String {
        if isJack { return Self.jackPrefix }
        let parts = uid.components(separatedBy: ":")
        return parts.count > 1 ? parts.dropLast().joined(separator: ":") : uid
    }
}

enum Devices {
    static let duoUID = "uz.rasulov.movieduo.output"
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T) -> T? {
        var property = address(selector, scope), value = initial, size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, $0)
        } == noErr ? value : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        let value: Unmanaged<CFString>?? = read(id, selector, initial: nil)
        return (value ?? nil)?.takeRetainedValue() as String? ?? ""
    }

    private static func hasStreams(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Bool {
        var property = address(kAudioDevicePropertyStreams, scope), size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr && size > 0
    }

    static func all() -> [AudioDevice] {
        var property = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map {
            AudioDevice(id: $0, uid: string($0, kAudioDevicePropertyDeviceUID), name: string($0, kAudioObjectPropertyName),
                        transport: read($0, kAudioDevicePropertyTransportType, initial: UInt32(0)) ?? 0,
                        hasInput: hasStreams($0, kAudioObjectPropertyScopeInput),
                        hasOutput: hasStreams($0, kAudioObjectPropertyScopeOutput))
        }
    }

    /// True while any app plays to or records from the device.
    static func isRunning(_ id: AudioObjectID) -> Bool { read(id, kAudioDevicePropertyDeviceIsRunningSomewhere, initial: UInt32(0)) == 1 }

    static func sampleRate(_ id: AudioObjectID) -> Double { read(id, kAudioDevicePropertyNominalSampleRate, initial: 0.0) ?? 0 }

    static func volume(_ id: AudioObjectID) -> Float? {
        read(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, initial: Float(0))
    }

    static func setVolume(_ id: AudioObjectID, _ value: Float) {
        var property = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var level = value
        let status = AudioObjectSetPropertyData(id, &property, 0, nil, 4, &level)
        if status != noErr { NSLog("MovieDuo: setting volume failed (%d)", status) }
    }

    static var defaultOutput: AudioObjectID { read(system, kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(0)) ?? 0 }

    static func setDefaultOutput(_ id: AudioObjectID) throws {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice), device = id
        try check(AudioObjectSetPropertyData(system, &property, 0, nil, 4, &device), "Switching the sound output")
    }

    /// Builds one output that plays the same sound on every given headset.
    static func createDuo(_ outputs: [AudioDevice]) throws -> AudioObjectID {
        let members: [[String: Any]] = outputs.enumerated().map { index, device in
            [kAudioSubDeviceUIDKey: device.uid, kAudioSubDeviceDriftCompensationKey: index == 0 ? 0 : 1]
        }
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Movie Duo", kAudioAggregateDeviceUIDKey: duoUID,
            kAudioAggregateDeviceSubDeviceListKey: members, kAudioAggregateDeviceMainSubDeviceKey: outputs[0].uid,
            kAudioAggregateDeviceIsStackedKey: 1, kAudioAggregateDeviceIsPrivateKey: 0
        ]
        var id = AudioObjectID(0)
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &id), "Joining the headphones")
        return id
    }

    static func destroyDuo() {
        for device in all() where device.uid == duoUID { AudioHardwareDestroyAggregateDevice(device.id) }
    }

    static func onDeviceListChange(_ handler: @escaping () -> Void) {
        var property = address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(system, &property, .main) { _, _ in handler() }
    }
}
