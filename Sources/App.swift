import SwiftUI

/// Where the app shows itself. Opening it from Applications always brings up the window.
enum Appearance {
    static let menuBarKey = "showsMenuBarIcon"
    static let dockKey = "showsDockIcon"
    static func isOn(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = DuoModel()
    private var menuBar: MenuBar?
    private lazy var mainWindow = makeWindow("Movie Duo", DuoPanel(model: model, actions: PanelActions(openSettings: { [weak self] in self?.showSettings() })))
    private lazy var settingsWindow = makeWindow("Movie Duo Settings", SettingsView(model: model, appearanceChanged: { [weak self] in self?.applyAppearance() }))

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBar(model: model, openSettings: { [weak self] in self?.showSettings() }, openWindow: { [weak self] in self?.showMain() })
        applyAppearance()
        if Appearance.isOn(Appearance.dockKey) { showMain() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showMain(); return false }

    /// Restores the normal sound output however the app is quit.
    func applicationWillTerminate(_ notification: Notification) { model.quit() }

    func showMain() { show(mainWindow) }
    func showSettings() { show(settingsWindow) }

    private func applyAppearance() {
        menuBar?.isVisible = Appearance.isOn(Appearance.menuBarKey)
        NSApp.setActivationPolicy(Appearance.isOn(Appearance.dockKey) ? .regular : .accessory)
    }

    private func show(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
    }

    private func makeWindow(_ title: String, _ view: some View) -> NSWindow {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName(title)
        return window
    }
}

@main
struct MovieDuoApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // The windows belong to the delegate, so the menu bar panel can open them too.
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
                }
                CommandGroup(before: .windowList) { Button("Movie Duo") { delegate.showMain() }.keyboardShortcut("0") }
            }
    }
}
