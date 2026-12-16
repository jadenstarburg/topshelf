import CoreGraphics

/// Turns two-finger trackpad scrolls over the notch into one gesture each:
/// pull down to open, push up to close, flick sideways to dismiss a peek.
///
/// Directions are where your fingers went, whatever the Natural scrolling
/// setting. Only real trackpad gestures count (they have began/ended phases);
/// a mouse wheel is ignored so scrolling past the menu bar never opens anything.
/// The coasting that follows a flick is ignored too.
struct NotchGestureTracker {
    enum Direction: Equatable { case down, up, sideways }

    /// How far the fingers travel before it counts, in points of scroll.
    static let verticalDistance: CGFloat = 28
    static let sidewaysDistance: CGFloat = 40
    /// One axis must clearly win, so a diagonal drift does nothing.
    static let dominance: CGFloat = 1.5

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var fired = false

    /// - Parameters:
    ///   - began: first event of a new gesture
    ///   - hasPhases: false for a plain mouse wheel
    ///   - momentum: true for the coasting after the fingers lift
    ///   - inverted: `NSEvent.isDirectionInvertedFromDevice` (Natural scrolling)
    /// - Returns: a direction once per gesture, the moment it's clear.
    mutating func feed(dx: CGFloat, dy: CGFloat, began: Bool, hasPhases: Bool, momentum: Bool, inverted: Bool) -> Direction? {
        guard hasPhases, !momentum else { return nil }
        if began {
            x = 0
            y = 0
            fired = false
        }
        guard !fired else { return nil }
        // With Natural scrolling the content follows the fingers, so a positive
        // delta means the fingers moved down; without it, the reverse.
        let fingersDown = inverted ? dy : -dy
        x += dx
        y += fingersDown
        if abs(y) >= NotchGestureTracker.verticalDistance, abs(y) >= abs(x) * NotchGestureTracker.dominance {
            fired = true
            return y > 0 ? .down : .up
        }
        if abs(x) >= NotchGestureTracker.sidewaysDistance, abs(x) >= abs(y) * NotchGestureTracker.dominance {
            fired = true
            return .sideways
        }
        return nil
    }
}
