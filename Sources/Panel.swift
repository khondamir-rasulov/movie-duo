import SwiftUI

enum Brand {
    static let coral = Color(red: 0.93, green: 0.32, blue: 0.42)
    static let sky = Color(red: 0.16, green: 0.52, blue: 0.96)
    static let duo = LinearGradient(colors: [coral, sky], startPoint: .leading, endPoint: .trailing)
    private static let tints = [coral, sky, Color(red: 0.62, green: 0.42, blue: 0.95), Color(red: 0.13, green: 0.68, blue: 0.58)]
    /// The first two headsets get the ear cup colours; more get their own.
    static func tint(_ index: Int) -> Color { tints[index % tints.count] }
}

/// What the panel asks the app to do around it.
struct PanelActions {
    var openSettings: () -> Void
    var openWindow: (() -> Void)?
    var setPinned: ((Bool) -> Void)?
}

/// Everyday controls as a stack of cards, used by both the menu bar and the window.
struct DuoPanel: View {
    @Bindable var model: DuoModel
    let actions: PanelActions
    @State private var isPinned = false

    var body: some View {
        VStack(spacing: 8) {
            mainCard.card()
            HeadsetsCard(model: model).card()
            WhisperCard(model: model).card()
            footer.card(padding: 10)
        }
        .padding(8)
        .frame(width: 340)
        .environment(\.isFloating, actions.setPinned != nil)
    }

    private var mainCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Movie Duo").font(.headline)
                    Text(model.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("Play to all headphones", isOn: $model.wantsBoth).labelsHidden().toggleStyle(.switch).tint(Brand.sky)
            }
            if model.otherOutput != nil {
                Button(action: model.takeOutput) { Text(model.headsets.count > 2 ? "Send it to all headphones" : "Send it to both headphones").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            if !model.headsets.isEmpty {
                HStack(spacing: 12) {
                    Button(action: model.toggleMute) {
                        IconDisc(symbol: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: model.isMuted ? .secondary : Brand.sky)
                    }
                    .buttonStyle(.plain)
                    .help(model.isMuted ? "Unmute" : "Mute")
                    .accessibilityLabel(model.isMuted ? "Unmute" : "Mute")
                    LevelBar(title: "Volume", value: model.master, range: 0...1, fill: AnyShapeStyle(Brand.duo), height: 8, set: model.setMaster)
                }
                if model.isPlayingToBoth {
                    ExtraVolumeButton(isOn: $model.wantsExtraVolume, help: "Makes the movie up to twice as loud")
                    if model.needsMovieSound, !model.isMovieSoundWorking {
                        Text("The movie’s volume changes once sound plays. If it doesn’t, allow Movie Duo under Settings › Permissions.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let version = model.newVersion {
                Link(destination: Updates.page) { Label("Version \(version) is out", systemImage: "arrow.down.circle.fill") }.font(.callout)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Button(action: actions.openSettings) { Label("Settings", systemImage: "gearshape") }.help("Settings")
            if let openWindow = actions.openWindow {
                Button(action: openWindow) { Label("Open window", systemImage: "macwindow") }.help("Open window")
            }
            if let setPinned = actions.setPinned {
                Button { isPinned.toggle(); setPinned(isPinned) } label: { Label(isPinned ? "Unpin" : "Keep open", systemImage: isPinned ? "pin.fill" : "pin") }
                    .help(isPinned ? "Close when I click elsewhere" : "Keep open")
            }
            timerMenu
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.labelStyle(.titleOnly)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private var timerMenu: some View {
        Menu {
            Section("Sleep timer: mute headphones in") {
                ForEach(DuoModel.timerMinutes, id: \.self) { minutes in Button("\(minutes) minutes") { model.setTimer(minutes: minutes) } }
            }
            if model.mutesAt != nil { Button("Turn off timer") { model.setTimer(minutes: nil) } }
        } label: {
            if let time = model.mutesAt {
                Label("Mutes at \(time.formatted(date: .omitted, time: .shortened))", systemImage: "moon.zzz.fill").labelStyle(.titleAndIcon)
            } else {
                Label("Sleep timer", systemImage: "moon.zzz")
            }
        }
        .plainMenu()
        .help("Sleep timer")
    }
}

func symbol(_ name: String) -> String {
    if name.localizedCaseInsensitiveContains("AirPods Pro") { return "airpodspro" }
    return name.localizedCaseInsensitiveContains("AirPods") ? "airpods" : "headphones"
}

/// "Sam’s AirPods Pro" → "AirPods Pro"
func shortName(_ name: String) -> String {
    name == "External Headphones" ? "Wired headphones" : name.replacing(#/^.+[’']s\s+/#, with: "")
}

/// The round icon that starts every row, so all rows share the same edges.
struct IconDisc: View {
    let symbol: String
    let tint: Color
    var isFilled = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(isFilled ? .white : tint)
            .frame(width: Self.size, height: Self.size)
            .background(tint.opacity(isFilled ? 1 : 0.18), in: .circle)
            .contentShape(.circle)
    }

    static let size: CGFloat = 32
}

private struct WhisperCard: View {
    @Bindable var model: DuoModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VoiceWave(settings: model.settings, isOn: model.isTalking).frame(width: IconDisc.size, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Whisper Mode").font(.headline)
                    Text(model.isPlayingToBoth ? "Talk without pausing" : "Needs two headphones")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Toggle("Whisper Mode", isOn: $model.wantsTalk).labelsHidden().toggleStyle(.switch).tint(Brand.sky)
            }
            if model.wantsTalk {
                MicPicker(model: model, showsNotes: false)
                ForEach(model.activeMics, id: \.self) { mic in tile(for: mic) }
                ExtraVolumeButton(isOn: $model.hasExtraVoices, help: "Makes voices up to twice as loud")
                Picker("Movie while talking", selection: $model.movieDuck) {
                    ForEach(DuoModel.duckChoices, id: \.level) { Text($0.name).tag($0.level) }
                }
            }
        }
        .disabled(!model.isPlayingToBoth)
        .opacity(model.isPlayingToBoth ? 1 : 0.6)
    }

    private func tile(for mic: String) -> some View {
        let headset = model.headsets.first { $0.address == mic }, isOn = !model.mutedMics.contains(mic)
        return VolumeTile(name: headset.map { "\(shortName($0.name)) mic" } ?? "MacBook mic", icon: headset.map { symbol($0.name) } ?? "laptopcomputer",
                          tint: Brand.sky, isOn: isOn, level: isOn ? model.micShare(mic) : nil,
                          details: Text(isOn ? (headset == nil ? "Voices near the Mac" : "Whoever wears it") : "Muted"),
                          toggle: { model.toggleMic(mic) }, setLevel: { model.setMicShare(mic, $0) }) {}
    }
}

/// Bars that move while a voice is getting through.
private struct VoiceWave: View {
    let settings: TalkSettings
    let isOn: Bool
    private static let shape: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !isOn)) { _ in
            let level = isOn ? CGFloat(settings.voiceLevel) : 0
            HStack(spacing: 3) {
                ForEach(Self.shape.indices, id: \.self) { index in
                    Capsule().fill(isOn ? AnyShapeStyle(Brand.tint(index % 2)) : AnyShapeStyle(.secondary))
                        .frame(width: 3, height: 5 + 19 * level * Self.shape[index])
                }
            }
            .animation(.easeOut(duration: 0.1), value: level)
        }
        .accessibilityHidden(true)
    }
}

/// A slim slider with its percentage. The whole row height takes the drag, not just the line.
struct LevelBar: View {
    let title: String
    let value: Float
    let range: ClosedRange<Float>
    let fill: AnyShapeStyle
    var height: CGFloat = 6
    let set: (Float) -> Void

    private var share: CGFloat { CGFloat(min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)) }

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { area in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(fill).mask(alignment: .leading) { Capsule().frame(width: area.size.width * share) }
                }
                .frame(height: height)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let position = Float(min(max(drag.location.x / area.size.width, 0), 1))
                    set(range.lowerBound + position * (range.upperBound - range.lowerBound))
                })
            }
            .frame(height: 22)
            Text("\(Int((share * 100).rounded()))%").font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: set), in: range) { Text(title) } }
    }
}

extension EnvironmentValues {
    /// True in the menu bar, where each card floats on its own over the desktop.
    @Entry var isFloating = false
}

private struct Card: ViewModifier {
    @Environment(\.isFloating) private var isFloating
    let padding: CGFloat
    private let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    func body(content: Content) -> some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background { if isFloating { shape.fill(.regularMaterial) } else { shape.fill(.quaternary.opacity(0.45)) } }
            .overlay { shape.strokeBorder(.separator.opacity(isFloating ? 1 : 0.5)) }
    }
}

extension View {
    func card(padding: CGFloat = 14) -> some View { modifier(Card(padding: padding)) }

    /// `.menuStyle(.button)` makes the self-sizing windows here resize forever, and AppKit then stops the app (macOS 27.3).
    func plainMenu() -> some View { menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().opacity(0.6) }
}
