#if DEMO
import AppKit

/// `MovieDuoDemo <state> [light] --shoot <file.png>` draws the window into a picture and quits.
@MainActor
enum DemoPicture {
    static func start() {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--shoot"), arguments.count > flag + 1 else { return }
        DispatchQueue.main.async { NSApp.appearance = NSAppearance(named: arguments.contains("light") ? .aqua : .darkAqua) }
        if arguments.contains("settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let comma = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43) else { return }
                NSApp.mainMenu?.performKeyEquivalent(with: comma)
                NSApp.windows.first { $0.title == "Movie Duo" }?.orderOut(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            for window in NSApp.windows where window.isVisible && window.title.hasPrefix("Movie Duo") {
                guard let view = window.contentView, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: picture)
                do { try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arguments[flag + 1])) } catch { print(error) }
            }
            exit(0)
        }
    }
}
#endif
