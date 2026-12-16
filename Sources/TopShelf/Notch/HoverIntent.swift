import CoreGraphics
import Foundation

/// Decides whether a pointer on the notch means "open", from how fast it's moving.
///
/// A pointer that slows down or stops on the notch wants it. One sweeping across
/// on its way to a menu-bar item doesn't, so the island stays shut until the
/// pointer settles, then waits the hover delay (Settings) before opening.
/// A flick straight up into the notch still opens: the screen edge stops the
/// pointer, which counts as settling.
///
/// Plain logic with no AppKit, so it can be reasoned about (and tested) on its own.
struct HoverIntent {
    enum Decision: Equatable {
        case open
        /// Not yet: evaluate again after this many seconds, even if the pointer
        /// doesn't move (it may have stopped without sending another event).
        case wait(TimeInterval)
        /// Pointer isn't on the notch.
        case idle
    }

    /// Speed (points per second) below which the pointer counts as having arrived.
    /// A deliberate approach slows well under this; a sweep across the menu bar
    /// runs at one to three thousand.
    static let settledSpeed: CGFloat = 600
    /// How far back speed is measured.
    static let window: TimeInterval = 0.08

    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var settledSince: TimeInterval?

    /// Note where the pointer is. Call on every pointer event.
    mutating func record(_ point: CGPoint, at time: TimeInterval) {
        samples.append((time, point))
        // Keep a short history, plus the newest sample older than that: it is
        // where the pointer was before a jump after sitting still.
        if let keep = samples.lastIndex(where: { time - $0.time > 0.3 }), keep > 0 {
            samples.removeFirst(keep)
        }
    }

    /// How fast the pointer has moved over the last `window`, ending at `pointer`.
    func speed(at time: TimeInterval, pointer: CGPoint) -> CGFloat {
        let start = time - Self.window
        if let before = samples.last(where: { $0.time <= start }) {
            // The pointer was still at `before` when the window began.
            return hypot(pointer.x - before.point.x, pointer.y - before.point.y) / CGFloat(Self.window)
        }
        // History doesn't reach back that far: measure from the oldest sample.
        guard let first = samples.first else { return 0 }
        let elapsed = max(time - first.time, 1.0 / 60)
        return hypot(pointer.x - first.point.x, pointer.y - first.point.y) / CGFloat(elapsed)
    }

    mutating func evaluate(inside: Bool, pointer: CGPoint, at time: TimeInterval, dwell: TimeInterval) -> Decision {
        guard inside else {
            settledSince = nil
            return .idle
        }
        if speed(at: time, pointer: pointer) > Self.settledSpeed {
            // Passing through, or still braking: look again in a moment.
            settledSince = nil
            return .wait(0.04)
        }
        let since = settledSince ?? time
        settledSince = since
        let remaining = since + dwell - time
        return remaining <= 0 ? .open : .wait(remaining)
    }

    mutating func reset() {
        settledSince = nil
    }
}
