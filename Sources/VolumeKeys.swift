import AppKit

/// macOS ignores the volume keys on a joined output, so the app handles them itself.
final class VolumeKeys {
    enum Key: Int { case up = 0, down = 1, mute = 7 }
    var isActive: () -> Bool = { false }
    var onPress: (Key) -> Void = { _ in }
    private var tap: CFMachPort?

    static func askForPermission() {
        // After an update macOS keeps the old build's entry, which looks allowed but isn't, and stops asking.
        // Clearing this app's own entry makes the question appear again.
        if let app = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", app]
            do { try reset.run(); reset.waitUntilExit() } catch { NSLog("MovieDuo: clearing the old permission failed: %@", error.localizedDescription) }
        }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Returns false until the user allows Accessibility access.
    func start() -> Bool {
        if tap != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        let systemDefined = 14
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: CGEventMask(1 << systemDefined), callback: { _, type, event, context in
            let me = Unmanaged<VolumeKeys>.fromOpaque(context!).takeUnretainedValue()
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let mediaKeySubtype = 8, keyDown = 0xA
        guard isActive(), let press = NSEvent(cgEvent: event), press.type == .systemDefined, Int(press.subtype.rawValue) == mediaKeySubtype,
              let key = Key(rawValue: (press.data1 & 0xFFFF0000) >> 16) else { return false }
        if (press.data1 & 0xFF00) >> 8 == keyDown { onPress(key) }
        return true
    }
}
