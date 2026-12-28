import SwiftUI

/// One tile per pair of headphones: click it to turn that pair on or off.
struct HeadsetsCard: View {
    let model: DuoModel
    @AppStorage("showsHeadsets") private var isOpen = true

    private var needsMore: Bool { model.connected.count < 2 }

    private var pairNew: some View {
        Button {
            guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else { return }
            NSWorkspace.shared.open(url)
        } label: {
            Label("Pair new headphones…", systemImage: "plus").font(.callout).foregroundStyle(.secondary).contentShape(.rect)
        }
        .buttonStyle(.plain).padding(.leading, 10)
    }

    private var connectAnother: some View {
        Menu {
            ForEach(model.paired) { headset in Button(headset.name) { model.connect(headset) } }
        } label: {
            Label("Connect another", systemImage: "plus").font(.callout).foregroundStyle(.secondary)
        }
        .plainMenu().padding(.leading, 8)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down").imageScale(.small).rotationEffect(.degrees(isOpen ? 0 : -90))
                    Text("Headphones").fontWeight(.semibold)
                    Spacer()
                    Text("\(model.headsets.count) of \(model.connected.count) on")
                }
                .font(.callout).foregroundStyle(.secondary).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Hide headphones" : "Show headphones")
            if isOpen {
                ForEach(Array(model.connected.enumerated()), id: \.element.uid) { index, headset in
                    HeadsetTile(model: model, headset: headset, tint: Brand.tint(index))
                }
                if model.hasMixedRates {
                    Text("These run at different sample rates. If one sounds off pitch, click the clock on the other.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                // With two connected, more are a choice, so they stay in a menu until one is connecting.
                ForEach(needsMore ? model.paired : model.paired.filter { $0.isElsewhere || model.connecting.contains($0.id) }) { ConnectTile(model: model, headset: $0) }
                if needsMore { pairNew } else if !model.paired.isEmpty { connectAnother }
            }
        }
    }
}

private struct HeadsetTile: View {
    let model: DuoModel
    let headset: AudioDevice
    let tint: Color

    private var isOn: Bool { model.isIncluded(headset) }
    private var name: String { shortName(headset.name) }
    private var level: Float? { isOn ? model.volumes[headset.uid] : nil }

    var body: some View {
        VolumeTile(name: name, icon: symbol(headset.name), tint: tint, isOn: isOn, level: level, details: details,
                   toggle: { model.setIncluded(headset.address.lowercased(), !isOn) }, setLevel: { model.setVolume(headset, $0) }) {
            if model.usedElsewhere.contains(headset.address) {
                Button("Move to Mac") { model.bringHere(headset) }.disabled(model.connecting.contains(headset.address.lowercased()))
            } else if isOn, model.headsets.count > 1 { clockButton }
        }
    }

    private var details: Text {
        var parts: [Text] = []
        if !isOn { parts.append(Text("Off")) }
        if model.usedElsewhere.contains(headset.address) { return Text("Used elsewhere") }
        if let level = model.batteries[headset.address.lowercased()] { parts.append(Text("\(Image(systemName: batterySymbol(level))) \(level)%")) }
        if isOn, let rate = model.rates[headset.uid], rate > 0 {
            parts.append(Text("\((rate / 1000).formatted(.number.precision(.fractionLength(0...1)))) kHz"))
        }
        // Some USB adapters have no volume the Mac can set.
        if isOn, level == nil { parts.append(Text("Use its own volume buttons")) }
        guard let first = parts.first else { return Text("Connected") }
        return parts.dropFirst().reduce(first) { Text("\($0)  ·  \($1)") }
    }

    private func batterySymbol(_ level: Int) -> String {
        "battery.\(level > 87 ? 100 : level > 62 ? 75 : level > 37 ? 50 : level > 12 ? 25 : 0)percent"
    }

    private var clockButton: some View {
        let isClock = model.isClock(headset)
        return Button { model.useAsClock(headset) } label: {
            Image(systemName: isClock ? "clock.fill" : "clock").foregroundStyle(isClock ? .primary : .tertiary)
                .frame(width: 24, height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isClock ? "Main clock: the other headphones follow its timing" : "Make this the main clock")
        .accessibilityLabel(isClock ? "\(name) is the main clock" : "Make \(name) the main clock")
    }
}

private struct ConnectTile: View {
    let model: DuoModel
    let headset: PairedHeadset

    var body: some View {
        HStack(spacing: 12) {
            IconDisc(symbol: symbol(headset.name), tint: .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(shortName(headset.name)).foregroundStyle(.secondary).lineLimit(1)
                if headset.isElsewhere { Text("Used elsewhere").font(.callout).foregroundStyle(.tertiary) }
            }
            Spacer()
            if model.connecting.contains(headset.id) {
                ProgressView().controlSize(.small).accessibilityLabel("Connecting \(headset.name)")
            } else {
                Button(headset.isElsewhere ? "Move to Mac" : "Connect") { model.connect(headset) }
                    .accessibilityLabel(headset.isElsewhere ? "Move \(headset.name) to this Mac" : "Connect \(headset.name)")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
    }
}
