import CoreAudio
import Foundation

/// Keeps newer AirPods in 48 kHz stereo while their mic is on. Without it macOS drops them to
/// phone-call quality. Apple doesn't document these settings; how they behave was worked out by
/// Airband (MIT, Kaeden Murphy, https://github.com/kaedendev/airband).
///
/// Everything here waits for the headset, so call it away from the main thread.
enum HighStereo {
    enum Problem: Error { case blockedByBluetoothInput, usedByOtherDevice, refused }

    private static let supported = code("shsp"), allowed = code("shal"), format = code("btfo"), currentProfile = code("avcp")
    static let music = code("tacl"), voice = code("tsco"), otherDevice = code("hnet")
    private static let formatKey = "kBluetoothAudioDevicePropertyFormat"
    private static let fullRate = 44_100.0
    private static let settleTime: TimeInterval = 0.06

    private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    static func isSupported(_ output: AudioObjectID) -> Bool {
        var property = Devices.address(format), isSettable = DarwinBoolean(false)
        return Devices.read(output, supported, initial: UInt32(0)) == 1
            && AudioObjectIsPropertySettable(output, &property, &isSettable) == noErr && isSettable.boolValue
    }

    static func profile(_ output: AudioObjectID) -> UInt32? { Devices.read(output, currentProfile, initial: UInt32(0)) }

    static func isGood(profile: UInt32?, rate: Double) -> Bool { profile != otherDevice && rate >= fullRate }

    /// Call with nothing playing to the headset and its mic closed; otherwise macOS picks 24 kHz.
    static func enter(_ output: AudioObjectID) throws {
        if Devices.read(output, allowed, initial: UInt32(1)) == 0 { throw Problem.blockedByBluetoothInput }
        wait(upTo: 1) { !Devices.isRunning(output) }
        // After normal mic use the headset stays in voice mode for about two seconds.
        wait(upTo: 3) { profile(output) != voice }
        if profile(output) == otherDevice { throw Problem.usedByOtherDevice }
        guard set(output, 1), wait(upTo: 1.5, until: { profile(output) == voice }) else {
            set(output, 0)
            throw Problem.refused
        }
        Thread.sleep(forTimeInterval: settleTime)
    }

    /// macOS ignores the request while the headset's mic is still open.
    static func leave(_ output: AudioObjectID, mic: AudioObjectID?) {
        if let mic { wait(upTo: 0.3) { !Devices.isRunning(mic) } }
        Thread.sleep(forTimeInterval: settleTime)
        set(output, 0)
        wait(upTo: 1) { profile(output) != voice }
    }

    @discardableResult
    private static func set(_ output: AudioObjectID, _ value: UInt32) -> Bool {
        var property = Devices.address(format)
        let choice = [formatKey: NSNumber(value: value)] as CFDictionary
        var reference = Unmanaged.passUnretained(choice)
        let status = withExtendedLifetime(choice) {
            AudioObjectSetPropertyData(output, &property, 0, nil, UInt32(MemoryLayout.size(ofValue: reference)), &reference)
        }
        return status == noErr
    }

    @discardableResult
    private static func wait(upTo seconds: TimeInterval, until isDone: () -> Bool) -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while !isDone() {
            guard Date.now < end else { return false }
            Thread.sleep(forTimeInterval: 0.025)
        }
        return true
    }
}
