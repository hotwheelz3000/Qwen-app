import SwiftUI

/// Every tappable control answers the finger on touch-down: it compresses, dims a step,
/// and springs back on release. Reduce Motion keeps the dim and drops the scale.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(Theme.press, value: configuration.isPressed)
    }
}

/// A 44 pt square control: `filled` carries the accent, `plain` sits on the surface with a hairline.
struct StudioIconButton: View {
    enum Kind { case plain, filled }

    let systemImage: String
    let label: String
    var kind: Kind = .plain
    let action: () -> Void

    @Environment(\.accentHex) private var accentHex

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(kind == .filled ? Color.onAccent(accentHex) : Theme.text)
                .frame(width: Theme.controlSize, height: Theme.controlSize)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                        .fill(kind == .filled ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.surface))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusControl, style: .continuous)
                        .stroke(kind == .filled ? Color.clear : Theme.border, lineWidth: 1)
                )
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// A small mono readout, like one cell of a hardware display.
struct Readout: View {
    let text: String
    var highlighted = false
    var systemImage: String?

    @Environment(\.colorScheme) private var colorScheme

    /// Where an answer came from, at a glance.
    static func icon(for source: String) -> String {
        switch source {
        case "ESPN": "sportscourt"
        case "WEATHER": "cloud.sun"
        case "WIKIPEDIA": "book"
        case "DICTIONARY": "character.book.closed"
        case "CURRENCY": "dollarsign.circle"
        case "HOLIDAYS": "calendar"
        case "TVMAZE": "tv"
        case "APPLE MUSIC": "music.note"
        case "CONVERT": "arrow.left.arrow.right"
        case "CALC": "plus.forwardslash.minus"
        case "MEMORY": "bookmark"
        default: "cpu"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
        }
            .font(Theme.data)
            .monospacedDigit()
            .foregroundStyle(ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }

    /// Accent text only on the dark ground, where every preset passes 7:1; plain text in light mode.
    private var ink: AnyShapeStyle {
        guard highlighted else { return AnyShapeStyle(Theme.textMuted) }
        return colorScheme == .dark ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.text)
    }
}
