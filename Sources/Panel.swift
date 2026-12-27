import SwiftUI

enum Brand {
    static let coral = Color(red: 0.93, green: 0.32, blue: 0.42)
    static let sky = Color(red: 0.16, green: 0.52, blue: 0.96)
    static let duo = LinearGradient(colors: [coral, sky], startPoint: .leading, endPoint: .trailing)
    /// Each headset keeps one ear cup's colour.
    static func tint(_ index: Int) -> Color { index.isMultiple(of: 2) ? coral : sky }
}

/// What the panel asks the app to do around it.
struct PanelActions {
    var openSettings: () -> Void
    var openWindow: (() -> Void)?
    var setPinned: ((Bool) -> Void)?
}

/// Every control in one compact panel, used by both the menu bar and the window.
struct DuoPanel: View {
    @Bindable var model: DuoModel
    let actions: PanelActions
    @State private var isPinned = false
    @State private var showsEach = false

    private var isLive: Bool { model.isPlayingToBoth && model.otherOutput == nil }

    var body: some View {
        VStack(spacing: 10) {
            header
            if model.otherOutput != nil {
                Button("Send it to both headphones", action: model.takeOutput).buttonStyle(.borderedProminent).controlSize(.large)
            }
            if !model.headsets.isEmpty { volume }
            if model.headsets.count < 2, !model.paired.isEmpty { connectList }
            WhisperCard(model: model)
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            }
            footer
        }
        .padding(14)
        .frame(width: 340)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Movie Duo").font(.headline)
                Text(model.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("Play to both headphones", isOn: $model.wantsBoth).labelsHidden().toggleStyle(.switch).tint(Brand.sky)
        }
        .padding(.bottom, 2)
    }

    /// One bar for everyday use; the arrow reveals a bar per headset.
    private var volume: some View {
        VStack(spacing: 8) {
            BarRow(title: "Volume", value: model.master, range: 0...1, fill: AnyShapeStyle(Brand.duo), set: model.setMaster) {
                Button(action: model.toggleMute) {
                    Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(model.isMuted ? "Unmute" : "Mute")
                .accessibilityLabel(model.isMuted ? "Unmute" : "Mute")
            }
            if model.headsets.count > 1 {
                if showsEach {
                    ForEach(Array(model.headsets.enumerated()), id: \.element.uid) { index, headset in
                        if let level = model.volumes[headset.uid] {
                            BarRow(title: shortName(headset.name), value: level, range: 0...1,
                                   fill: AnyShapeStyle(Brand.tint(index)), set: { model.setVolume(headset, $0) }) {
                                Image(systemName: symbol(headset.name)).foregroundStyle(Brand.tint(index))
                            }
                        } else {
                            // Some USB adapters have no volume the Mac can set.
                            Text("\(shortName(headset.name)): use its own volume buttons").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                Button { showsEach.toggle() } label: {
                    HStack(spacing: 4) {
                        Text(showsEach ? "Show one volume" : model.headsets.map { shortName($0.name) }.joined(separator: "  +  "))
                        Image(systemName: "chevron.down").imageScale(.small).rotationEffect(.degrees(showsEach ? 180 : 0))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
                .accessibilityLabel(showsEach ? "Show one volume" : "Set each headphone's volume")
            }
        }
        .card()
    }

    private var connectList: some View {
        VStack(spacing: 10) {
            ForEach(model.paired) { headset in
                HStack(spacing: 10) {
                    Image(systemName: symbol(headset.name)).foregroundStyle(.secondary).frame(width: 24)
                    Text(shortName(headset.name)).lineLimit(1)
                    Spacer()
                    if model.connecting.contains(headset.id) { ProgressView().controlSize(.small) } else {
                        Button("Connect") { model.connect(headset) }.accessibilityLabel("Connect \(headset.name)")
                    }
                }
            }
        }
        .card()
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button("Settings…", action: actions.openSettings)
            if let openWindow = actions.openWindow { Button("Open window", action: openWindow) }
            Spacer()
            if let setPinned = actions.setPinned {
                Button { isPinned.toggle(); setPinned(isPinned) } label: { Image(systemName: isPinned ? "pin.fill" : "pin") }
                    .help(isPinned ? "Close when I click elsewhere" : "Keep open")
                    .accessibilityLabel(isPinned ? "Unpin" : "Keep open")
            }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

private func symbol(_ name: String) -> String {
    if name.localizedCaseInsensitiveContains("AirPods Pro") { return "airpodspro" }
    return name.localizedCaseInsensitiveContains("AirPods") ? "airpods" : "headphones"
}

/// "Sam’s AirPods Pro" → "AirPods Pro"
func shortName(_ name: String) -> String {
    name == "External Headphones" ? "Wired headphones" : name.replacing(#/^.+[’']s\s+/#, with: "")
}

/// Every slider in the panel: icon, bar with its name inside, value. All share the same edges.
private struct BarRow<Icon: View>: View {
    let title: String
    let value: Float
    let range: ClosedRange<Float>
    let fill: AnyShapeStyle
    let set: (Float) -> Void
    @ViewBuilder let icon: Icon

    private var percent: Int { Int(((value - range.lowerBound) / (range.upperBound - range.lowerBound) * 100).rounded()) }

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 24)
            LevelBar(title: title, value: value, range: range, fill: fill, set: set)
            Text("\(percent)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing).accessibilityHidden(true)
        }
    }
}

private struct WhisperCard: View {
    @Bindable var model: DuoModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VoiceWave(settings: model.settings, isOn: model.isTalking).frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Whisper Mode").font(.headline)
                    Text(model.isPlayingToBoth ? "Talk without pausing" : "Needs both headphones")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Toggle("Whisper Mode", isOn: $model.wantsTalk).labelsHidden().toggleStyle(.switch).tint(Brand.sky)
            }
            if model.wantsTalk {
                BarRow(title: "Voices", value: model.voiceGain, range: DuoModel.gainRange, fill: AnyShapeStyle(Brand.sky),
                       set: { model.voiceGain = $0 }) { Image(systemName: "person.2.fill") }
                MicPicker(model: model)
            }
        }
        .card()
        .disabled(!model.isPlayingToBoth)
        .opacity(model.isPlayingToBoth ? 1 : 0.6)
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
                    Capsule().fill(isOn ? AnyShapeStyle(Brand.tint(index)) : AnyShapeStyle(.secondary))
                        .frame(width: 3, height: 5 + 19 * level * Self.shape[index])
                }
            }
            .animation(.easeOut(duration: 0.1), value: level)
        }
        .accessibilityHidden(true)
    }
}

/// A Control Center style slider with its name inside.
struct LevelBar: View {
    let title: String
    let value: Float
    let range: ClosedRange<Float>
    let fill: AnyShapeStyle
    let set: (Float) -> Void

    private var share: CGFloat { CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Rectangle().fill(.quaternary)
                Rectangle().fill(fill)
                    .mask(alignment: .leading) { Rectangle().frame(width: area.size.width * min(max(share, 0), 1)) }
                Text(title).font(.callout.weight(.medium)).lineLimit(1).padding(.leading, 12)
            }
            .clipShape(.capsule)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let position = Float(min(max(drag.location.x / area.size.width, 0), 1))
                set(range.lowerBound + position * (range.upperBound - range.lowerBound))
            })
        }
        .frame(height: 28)
        .accessibilityRepresentation { Slider(value: Binding(get: { value }, set: set), in: range) { Text(title) } }
    }
}

private extension View {
    func card() -> some View {
        padding(12).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 16, style: .continuous))
    }
}
