import AppKit

/// Knows whether anyone can see the screen. The quick polls (brightness, clipboard,
/// camera and mic, the music fallback, the hover safety net) ask this first and
/// skip their work while the display is asleep or another user is logged in, so
/// TopShelf goes quiet when the Mac does.
///
/// Main thread only, like the timers that read it.
final class ScreenAwake: NSObject {
    static let shared = ScreenAwake()

    private var displayAsleep = false
    private var sessionAway = false

    var isAwake: Bool { !displayAsleep && !sessionAway }

    private override init() {
        super.init()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(displaySlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(displayWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        // Fast user switching: this account is still running but not on screen.
        center.addObserver(self, selector: #selector(sessionLeft), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(sessionReturned), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    }

    @objc private func displaySlept() { displayAsleep = true }
    @objc private func displayWoke() { displayAsleep = false }
    @objc private func sessionLeft() { sessionAway = true }
    @objc private func sessionReturned() { sessionAway = false }
}

extension Timer {
    /// Lets macOS fire this timer a little late so it can line it up with other
    /// timers and wake the processor less often. A fifth of the interval is too
    /// small to notice (Apple suggests at least a tenth).
    func relaxed() -> Timer {
        tolerance = timeInterval * 0.2
        return self
    }
}
