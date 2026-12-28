import AVFoundation
import CoreBluetooth
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: DuoModel
    let appearanceChanged: () -> Void

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings(model: model, appearanceChanged: appearanceChanged) }
            Tab("Headphones", systemImage: "headphones") { HeadphoneSettings(model: model) }
            Tab("Voice", systemImage: "waveform") { VoiceSettings(model: model) }
            Tab("Permissions", systemImage: "hand.raised") { PermissionSettings(model: model) }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 420)
    }
}

private struct GeneralSettings: View {
    @Bindable var model: DuoModel
    let appearanceChanged: () -> Void
    @AppStorage(Appearance.menuBarKey) private var showsMenuBarIcon = true
    @AppStorage(Appearance.dockKey) private var showsDockIcon = true
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                if let loginError { Text(loginError).font(.callout).foregroundStyle(.red) }
                // One of the two always stays on, so the app can't disappear.
                Toggle("Show in menu bar", isOn: $showsMenuBarIcon).disabled(!showsDockIcon)
                Toggle("Show in Dock", isOn: $showsDockIcon).disabled(!showsMenuBarIcon)
                    .onChange(of: showsDockIcon) { appearanceChanged(); NSApp.activate() }
            }
            .onChange(of: showsMenuBarIcon) { appearanceChanged() }
            Section {
                Toggle(isOn: $model.keepsAwake) {
                    Text("Keep the screen on")
                    Text("While Movie Duo is playing, until you mute")
                }
                Toggle(isOn: $model.checksForUpdates) {
                    Text("Check for updates")
                    Text("Asks GitHub once a day. You decide when to download.")
                }
            }
            Section {
                LabeledContent {
                    Button("Reset") { model.resetVoice(); showsMenuBarIcon = true; showsDockIcon = true }
                } label: {
                    Text("Reset settings")
                    Text("Restores the voice, menu bar and Dock settings")
                }
            }
        }
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct HeadphoneSettings: View {
    @Bindable var model: DuoModel
    @State private var known: [PairedHeadset] = []

    var body: some View {
        Form {
            Section {
                ForEach(known) { headset in
                    Toggle(headset.name, isOn: Binding(get: { !model.excluded.contains(headset.id) },
                                                       set: { model.setIncluded(headset.id, $0) }))
                }
            } header: {
                Text("Use with Movie Duo")
            } footer: {
                Text("Movie Duo ignores headphones and speakers that are turned off here.").foregroundStyle(.secondary)
            }
            Section {
                Picker(selection: $model.reconnectSeconds) {
                    ForEach(DuoModel.reconnectChoices, id: \.self) { Text($0 == 0 ? "Off" : "For \($0) seconds").tag($0) }
                } label: {
                    Text("Reconnect if one drops out")
                    Text("Turn this off if you often switch headphones to your phone")
                }
            }
        }
        .onAppear {
            let wired = Devices.all().filter { $0.isHeadset && $0.isWired }.map { PairedHeadset(id: $0.address.lowercased(), name: shortName($0.name)) }
            known = PairedHeadsets.all() + wired
        }
    }
}

private struct VoiceSettings: View {
    @Bindable var model: DuoModel

    var body: some View {
        Form {
            Section { MicPicker(model: model) }
            Section {
                Toggle(isOn: $model.softensLoudVoices) {
                    Text("Soften loud voices")
                    Text("Turns someone down when they shout or sit close to the mic")
                }
                LabeledContent {
                    Slider(value: $model.sensitivity, in: DuoModel.sensitivityRange)
                } label: {
                    Text("Sensitivity")
                    Text("Lower it if people nearby come through")
                }
                LabeledContent {
                    Slider(value: $model.holdSeconds, in: DuoModel.holdRange)
                } label: {
                    Text("Keep listening")
                    Text("\(model.holdSeconds, format: .number.precision(.fractionLength(1))) seconds after your last word, so short pauses aren’t cut off")
                }
            }
        }
    }
}

/// Which mics Whisper Mode uses. The panel leaves the notes out to stay short.
struct MicPicker: View {
    @Bindable var model: DuoModel
    var showsNotes = true

    var body: some View {
        Picker("Microphone", selection: Binding(get: { model.activeMic }, set: { model.micChoice = $0 })) {
            Text("MacBook only").tag(DuoModel.macMic)
            if model.canUseBothMics {
                Text((model.headsets.count > 2 ? "All headphone mics" : "Both headphone mics") + (showsNotes && model.headsets.allSatisfy(model.keepsQuality) ? " (best for talking)" : "")).tag(DuoModel.bothMics)
            }
            ForEach(model.headsets.filter { model.headsetsWithMic.contains($0.address) }, id: \.uid) {
                Text("\(shortName($0.name)) + MacBook").tag($0.address)
            }
        }
        if showsNotes, !notes.isEmpty { Text(notes.joined(separator: "\n")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    /// What changes on each Bluetooth headset whose own mic is on.
    private var notes: [String] {
        model.headsets.filter { $0.isBluetooth && (model.activeMic == DuoModel.bothMics || model.activeMic == $0.address) }.map { headset in
            let name = shortName(headset.name)
            if model.highStereoHeadsets.contains(headset.address) {
                return "\(name): the movie stays in 48 kHz stereo. Squeezing the stem mutes the mic instead of pausing."
            }
            if model.assistantHeadsets.contains(headset.address) {
                let other = model.canUseBothMics || model.headsets.count < 2 ? "" : " The MacBook mic covers the other person, because macOS treats a second Bluetooth mic as a phone call."
                return "\(name): the movie keeps its quality. Movie Duo sets the headphones’ voice assistant to Alexa to reach the mic. Nothing is sent to Amazon.\(other)"
            }
            return "\(name): switches to phone-call quality while its mic is on, and may stop playing the movie."
        }
    }
}

private struct PermissionSettings: View {
    let model: DuoModel

    var body: some View {
        // Permissions change in System Settings, so look again every second.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Form {
                row("Bluetooth", "Lists and connects your headphones", pane: "Bluetooth", isAllowed: CBCentralManager.authorization == .allowedAlways)
                row("Microphone", "Needed for Whisper Mode", pane: "Microphone",
                    isAllowed: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) {
                    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { Task { await AVCaptureDevice.requestAccess(for: .audio) }; return true }
                    return false
                }
                row("Accessibility", "Needed for the keyboard volume keys", pane: "Accessibility", isAllowed: AXIsProcessTrusted()) {
                    model.enableVolumeKeys()
                    return false // macOS often skips its own prompt, so open the page as well
                }
                row("System audio", "Needed to change the movie’s volume. macOS asks the first time.", pane: "ScreenCapture", isAllowed: model.isMovieSoundWorking)
            }
        }
    }

    /// `ask` returns true when macOS shows its own prompt, so System Settings isn't needed.
    private func row(_ title: String, _ reason: String, pane: String, isAllowed: Bool, ask: @escaping () -> Bool = { false }) -> some View {
        LabeledContent {
            if isAllowed { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else {
                Button("Allow…") {
                    guard !ask(), let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") else { return }
                    NSWorkspace.shared.open(url)
                }
            }
        } label: {
            Text(title)
            Text(reason)
        }
    }
}
