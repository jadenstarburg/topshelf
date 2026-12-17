import SwiftUI

/// The outline of a button's highlight.
enum HoverShape {
    /// No highlight; the button only dims while pressed (artwork, pictures).
    case none
    case circle
    case capsule
    case rounded(CGFloat)
    /// A circle of a set width in the middle of the button, for when the
    /// clickable area is bigger than what should light up (a calendar day:
    /// the whole cell takes the click, only the day's circle highlights).
    case disc(CGFloat)
}

/// How buttons in the island answer the pointer, so they feel like the system's:
/// a faint highlight while the pointer is over one, a stronger one and a tiny
/// dip while it's pressed. Use this instead of `.buttonStyle(.plain)`, which
/// gives no feedback at all.
///
/// To change the feel everywhere, edit the numbers in `IslandButtonBody`.
struct IslandButtonStyle: ButtonStyle {
    var hover: HoverShape = .rounded(6)
    /// How far the highlight reaches past the label. Bare icons and lines of
    /// text need a few points of room or the highlight looks pinched.
    var outset: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        IslandButtonBody(configuration: configuration, hover: hover, outset: outset)
    }
}

private struct IslandButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let hover: HoverShape
    let outset: CGFloat

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pressed: Bool { configuration.isPressed }

    /// White laid over the button: nothing at rest, a little on hover, more when pressed.
    private var highlight: Double {
        guard isEnabled else { return 0 }
        if pressed { return 0.16 }
        return hovering ? 0.08 : 0
    }

    /// Only small round buttons dip; a whole row shrinking looks wrong.
    private var dip: CGFloat {
        guard pressed, !reduceMotion else { return 1 }
        switch hover {
        case .circle, .disc: return 0.92
        case .capsule: return 0.97
        case .none, .rounded: return 1
        }
    }

    var body: some View {
        configuration.label
            .overlay { highlightShape.padding(-outset).allowsHitTesting(false) }
            // With no highlight to draw, a press dims the picture instead.
            .opacity(pressed && isPlain ? 0.7 : 1)
            .scaleEffect(dip)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
            // Down is instant, like a real key; letting go eases back.
            .animation(pressed ? nil : .easeOut(duration: 0.15), value: pressed)
    }

    private var isPlain: Bool {
        if case .none = hover { return true }
        return false
    }

    @ViewBuilder private var highlightShape: some View {
        let fill = Color.white.opacity(highlight)
        switch hover {
        case .none: EmptyView()
        case .circle: Circle().fill(fill)
        case .capsule: Capsule().fill(fill)
        case .rounded(let radius): RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
        case .disc(let width): Circle().fill(fill).frame(width: width, height: width)
        }
    }
}
