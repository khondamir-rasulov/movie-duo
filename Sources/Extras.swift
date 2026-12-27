import Foundation
import IOKit.pwr_mgt

/// Keeps the screen on while it is held.
final class KeepAwake {
    private var assertion: IOPMAssertionID?

    func set(_ isOn: Bool) {
        guard isOn != (assertion != nil) else { return }
        if let held = assertion {
            IOPMAssertionRelease(held)
            assertion = nil
            return
        }
        var id = IOPMAssertionID(0)
        let status = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "Movie Duo is playing" as CFString, &id)
        if status == kIOReturnSuccess { assertion = id } else { NSLog("MovieDuo: keeping the screen on failed (%d)", status) }
    }
}

extension Battery {
    /// The same report System Information shows. Takes about 0.1 seconds.
    static func read() async -> [String: Int] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
                process.arguments = ["SPBluetoothDataType", "-json"]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch {
                    NSLog("MovieDuo: reading batteries failed: %@", error.localizedDescription)
                    return continuation.resume(returning: [:])
                }
                let report = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: parse(report))
            }
        }
    }
}

/// Looks for a newer release on GitHub. It only tells the user; downloading is up to them.
enum Updates {
    static let page = URL(string: "https://github.com/khondamir-rasulov/movie-duo/releases/latest")!
    private static let latest = URL(string: "https://api.github.com/repos/khondamir-rasulov/movie-duo/releases/latest")!
    private struct Release: Decodable { let tag_name: String }

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    /// The newer version's number, or nil when this one is up to date.
    static func newer() async throws -> String? {
        let (data, _) = try await URLSession.shared.data(from: latest)
        let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
        return Version.isNewer(tag, than: current) ? tag.trimmingCharacters(in: CharacterSet(charactersIn: "v")) : nil
    }
}
