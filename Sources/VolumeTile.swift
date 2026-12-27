import SwiftUI

/// One sound with its own volume: the tile fills up with the level, dragging across it changes
/// it, and the round icon turns it on or off.
struct VolumeTile<Accessory: View>: View {
    let name: String
    let icon: String
    let tint: Color
    let isOn: Bool
    /// Nil when the volume can't be set.
    let level: Float?
    let details: Text
    let toggle: () -> Void
    let setLevel: (Float) -> Void
    @ViewBuilder let accessory: Accessory
    @State private var levelAtDragStart: Float?

    private var toggleName: String { isOn ? "Turn off \(name)" : "Turn on \(name)" }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) { IconDisc(symbol: icon, tint: isOn ? tint : .secondary, isFilled: isOn) }
                .buttonStyle(.plain)
                .help(toggleName)
                .accessibilityLabel(toggleName)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.semibold).foregroundStyle(isOn ? .primary : .secondary)
                details.font(.callout).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .allowsHitTesting(false) // so drags reach the fill behind
            Spacer(minLength: 4)
            accessory
            if let level {
                Text("\(Int((level * 100).rounded()))%").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing).allowsHitTesting(false)
            }
        }
        .padding(10)
        .background { GeometryReader { area in fill(width: area.size.width) } }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .help(level == nil ? "" : "Drag to change the volume")
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            guard let level else { return }
            setLevel(clamp(level + (direction == .increment ? 0.05 : -0.05)))
        }
    }

    private func clamp(_ level: Float) -> Float { min(max(level, 0), 1) }

    private func fill(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(.quaternary.opacity(isOn ? 0.8 : 0.4))
            if let level { Rectangle().fill(tint.opacity(0.32)).frame(width: width * CGFloat(level)) }
        }
        .contentShape(.rect)
        // Moves from the current level instead of jumping to the pointer, so a click never blasts anyone's ears.
        .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
            guard let level else { return }
            let start = levelAtDragStart ?? level
            levelAtDragStart = start
            setLevel(clamp(start + Float(drag.translation.width / width)))
        }.onEnded { _ in levelAtDragStart = nil })
        .onTapGesture { if !isOn { toggle() } }
    }
}

/// Goes past the normal maximum. Lit while on.
struct ExtraVolumeButton: View {
    @Binding var isOn: Bool
    let help: String

    var body: some View {
        Button { isOn.toggle() } label: {
            Label("Extra volume", systemImage: "speaker.plus.fill").font(.callout.weight(.medium))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(isOn ? AnyShapeStyle(Brand.coral) : AnyShapeStyle(.quaternary.opacity(0.8)), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
