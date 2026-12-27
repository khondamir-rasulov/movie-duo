import AppKit
import SwiftUI

/// The menu bar icon and its panel. Unlike a system menu, the panel stays open
/// while a screenshot is taken, and can be pinned.
@MainActor
final class MenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: DuoModel
    private let panel: NSPanel
    private var clickMonitor: Any?
    private var isPinned = false
    private static let gap: CGFloat = 6

    init(model: DuoModel, openSettings: @escaping () -> Void, openWindow: @escaping () -> Void) {
        self.model = model
        panel = FloatingPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        super.init()
        let actions = PanelActions(openSettings: { [weak self] in self?.close(); openSettings() },
                                   openWindow: { [weak self] in self?.close(); openWindow() },
                                   setPinned: { [weak self] in self?.isPinned = $0 })
        let host = NSHostingController(rootView: DuoPanel(model: model, actions: actions)
            .background(.regularMaterial, in: .rect(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.separator)))
        host.sizingOptions = .preferredContentSize
        panel.contentViewController = host
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.title = "Movie Duo menu"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        NotificationCenter.default.addObserver(self, selector: #selector(place), name: NSWindow.didResizeNotification, object: panel)
        updateIcon()
        // For checking the panel without a click on the icon.
        if CommandLine.arguments.contains("--open-panel") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.toggle() } }
    }

    var isVisible: Bool {
        get { item.isVisible }
        set { item.isVisible = newValue }
    }

    private func updateIcon() {
        withObservationTracking {
            item.button?.image = model.isPlayingToBoth && model.otherOutput == nil ? Logo.menuBarPlaying : Logo.menuBarIdle
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateIcon() }
        }
    }

    @objc private func toggle() {
        if panel.isVisible { return close() }
        place()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        item.button?.highlight(true)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeAfterOutsideClick() }
        }
    }

    /// Hangs the panel from the icon, and keeps its top edge still when it grows.
    @objc private func place() {
        guard let button = item.button, let bar = button.window, let screen = bar.screen else { return }
        let icon = bar.convertToScreen(button.convert(button.bounds, to: nil)), size = panel.frame.size
        let x = min(max(icon.midX - size.width / 2, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - size.width - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: icon.minY - Self.gap - size.height))
    }

    private func closeAfterOutsideClick() {
        if !isPinned, !Self.isScreenshotOverlayUnderMouse() { close() }
    }

    func close() {
        panel.orderOut(nil)
        item.button?.highlight(false)
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    /// Screenshot tools cover the whole screen with a floating window while you select an area.
    private static func isScreenshotOverlayUnderMouse() -> Bool {
        let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])?.first,
              let layer = info[kCGWindowLayer as String] as? Int, layer > 0,
              let bounds = info[kCGWindowBounds as String] as? [String: CGFloat], let screen = NSScreen.main else { return false }
        return (bounds["Width"] ?? 0) >= screen.frame.width && (bounds["Height"] ?? 0) >= screen.frame.height
    }
}

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(sender) }
}
