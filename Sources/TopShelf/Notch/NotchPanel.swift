import AppKit
import SwiftUI

/// Borderless, non-activating panel that floats above the menu bar. It never
/// steals focus from the app you are working in, but it can still become key
/// when a text field inside it is clicked (so you can type a reply to an agent).
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // Click-through while collapsed; NotchController flips this when open.
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Allow the panel to sit over the menu bar instead of being pushed below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// The notch silhouette: square against the top of the screen, with small
/// outward flares at the top corners and rounded bottom corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// 0 gives the tight bottom corners the collapsed island needs to hide the real
    /// notch. 1 stretches each corner's curve 30% further along its edges, which
    /// eases into the bend the way Apple's "continuous" corners do instead of
    /// turning abruptly. Animates with the rest of the shape.
    var smoothing: CGFloat = 0
    /// On a display without a notch the resting island floats in the menu bar
    /// as a pill, a few points clear of the top edge, instead of hanging from it.
    var pill = false

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(topRadius, AnimatablePair(bottomRadius, smoothing)) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second.first
            smoothing = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        if pill {
            let top = min(topRadius, rect.width / 4)
            let body = CGRect(x: rect.minX + top, y: rect.minY + 3, width: rect.width - 2 * top, height: max(0, rect.height - 6))
            // Capped so a large island shrinking into the pill stays a rounded box.
            return Path(roundedRect: body, cornerRadius: min(body.height / 2, 16), style: .continuous)
        }
        let top = min(topRadius, rect.width / 4, rect.height / 2)
        // How far along each edge the bottom curve starts, and how far from the
        // corner its control points sit. At smoothing 0 this is exactly the
        // quadratic corner the island always had.
        let reach = min(bottomRadius * (1 + 0.3 * smoothing), (rect.width - 2 * top) / 2, rect.height - top)
        let pull = min(bottomRadius, reach) / 3
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + top, y: rect.minY + top),
            control: CGPoint(x: rect.minX + top, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + top, y: rect.maxY - reach))
        path.addCurve(
            to: CGPoint(x: rect.minX + top + reach, y: rect.maxY),
            control1: CGPoint(x: rect.minX + top, y: rect.maxY - pull),
            control2: CGPoint(x: rect.minX + top + pull, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top - reach, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.maxX - top, y: rect.maxY - reach),
            control1: CGPoint(x: rect.maxX - top - pull, y: rect.maxY),
            control2: CGPoint(x: rect.maxX - top, y: rect.maxY - pull)
        )
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + top))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - top, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}
