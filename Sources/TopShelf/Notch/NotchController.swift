import AppKit
import Combine
import SwiftUI

enum NotchTab: String, CaseIterable {
    case home, inbox, notifications, agents, settings

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .inbox: return "tray.fill"
        case .notifications: return "bell.fill"
        case .agents: return "terminal.fill"
        case .settings: return "gearshape.fill"
        }
    }

    var label: String {
        switch self {
        case .home: return "Home"
        case .inbox: return "Inbox"
        case .notifications: return "Notifications"
        case .agents: return "Agents"
        case .settings: return "Settings"
        }
    }
}

/// Sizes shared by the controller (hit-testing) and the SwiftUI views (drawing).
/// Tweak these to change how big the island is.
enum NotchMetrics {
    /// A Home page that fits in less than the full island never gets narrower
    /// than this, so the date, the notch gap and the page names still fit.
    static let minFittedWidth: CGFloat = 560
    /// Open island height that isn't the widget row: header and margins.
    static let openChromeHeight: CGFloat = 58
    /// How far below the top of the screen a file drag opens the island.
    static let dragApproachDistance: CGFloat = 150

    /// The open island never exceeds this, however large the screen.
    static let maxOpenSize = CGSize(width: 820, height: 336)
    /// ...and never gets shorter than this, or nothing would fit.
    static let minOpenHeight: CGFloat = 190
    /// Transparent margin around the open island so its shadow is not clipped.
    static let panelPadding: CGFloat = 28
    /// Width of each "ear" shown beside the notch while collapsed.
    static let earWidth: CGFloat = 38
    /// Each ear while a meeting's Join button is up: room for the button in the
    /// left ear. Both ears widen alike so the island stays centred on the notch.
    static let joinEarWidth: CGFloat = 64

    static func earWidth(join: Bool) -> CGFloat { join ? joinEarWidth : earWidth }

    /// Width of the collapsed island. The controller (where the pointer counts)
    /// and the view (what's drawn) both use this, so they can't disagree.
    static func collapsedWidth(notch: CGSize, ears: Bool, join: Bool) -> CGFloat {
        notch.width + (ears ? 2 * earWidth(join: join) : 0) + 2 * closedTopRadius
    }

    /// A notification or text flashed just under the notch, or the slimmer peek strip.
    static func toastSize(notch: CGSize, style: NotchToast.Style = .notification) -> CGSize {
        switch style {
        case .notification:
            return CGSize(width: max(notch.width + 2 * earWidth + 2 * closedTopRadius, 400), height: notch.height + 54)
        case .peek:
            return CGSize(width: max(notch.width + 2 * earWidth + 2 * closedTopRadius, 360), height: notch.height + 34)
        }
    }

    static let closedTopRadius: CGFloat = 6
    /// The open island's top corners flare outward into the menu bar, so the
    /// glass looks poured out of the notch rather than hung under it.
    static let openTopRadius: CGFloat = 24
    static let openBottomRadius: CGFloat = 32
    /// The floating tab bar under the open island, and the gap above it.
    static let tabBarHeight: CGFloat = 36
    static let tabBarGap: CGFloat = 10
    static var tabBarSpace: CGFloat { tabBarHeight + tabBarGap }
}

/// Where the island opens when the pointer goes to a toast.
enum ToastTarget {
    /// Select this Inbox row.
    case inboxItem(String)
    /// Home, on the page that holds this widget.
    case widget(WidgetKind)
    case tab(NotchTab)
    /// The Agents tab, on this session.
    case agentSession(String)
}

/// A brief message shown under the notch without opening the island.
struct NotchToast: Identifiable, Equatable {
    enum Style {
        /// A notification or text: icon, title and up to two lines.
        case notification
        /// The slim one-line strip for small events (a new song, a timer finishing).
        case peek
    }

    let id: String
    let target: ToastTarget
    let title: String
    let body: String
    let icon: NSImage?
    /// SF Symbol drawn when there is no icon.
    var symbol: String? = nil
    /// Colour of that symbol (the accent blue if nil).
    var tint: NSColor? = nil
    var style: Style = .notification
    /// 0...1: draw a level bar (volume, brightness) instead of the detail text.
    var level: Double? = nil

    /// Same message, same toast. The level counts too, so a volume bar that keeps
    /// its id still redraws as the level moves.
    static func == (lhs: NotchToast, rhs: NotchToast) -> Bool { lhs.id == rhs.id && lhs.level == rhs.level }

    /// A peek strip: one line, `title` in bold then `detail`.
    static func peek(id: String, title: String, detail: String, icon: NSImage? = nil, symbol: String, tint: NSColor? = nil, opens target: ToastTarget) -> NotchToast {
        NotchToast(id: id, target: target, title: title, body: detail, icon: icon, symbol: symbol, tint: tint, style: .peek)
    }
}

final class NotchState: ObservableObject {
    @Published var isOpen = false
    @Published var tab: NotchTab = .home
    @Published var notchSize = CGSize(width: 200, height: 32)
    /// Size of the open island for the current screen (see NotchController.reposition).
    @Published var openSize = CGSize(width: 820, height: 240)
    @Published var hasNotch = false
    @Published var isDropTargeted = false
    /// A file is being dragged over the island: show the "shelf or convert" drop targets.
    /// The island was opened by dragging a file onto it: show the Shelf drop target.
    @Published var fileDrag = false
    @Published var toast: NotchToast?

    /// Reasons the island must stay open even if the pointer leaves
    /// (e.g. a half-typed reply). Not published: only the controller reads it.
    private(set) var locks = Set<String>()

    func setLock(_ reason: String, _ active: Bool) {
        if active { locks.insert(reason) } else { locks.remove(reason) }
    }
}

/// Owns the hover behaviour: touch the notch and it opens, leave and it closes.
final class NotchController: NSObject {
    let state: NotchState
    let panel: NotchPanel

    /// Whether the collapsed island currently shows its side "ears".
    var showsEars: () -> Bool = { false }
    /// Whether the left ear is a meeting's Join button right now.
    var joinLive: () -> Bool = { false }
    /// Swiped the Join button away: the app settles that meeting.
    var dismissJoin: () -> Void = {}
    /// Called right before opening so the app can pick the most useful tab.
    var willOpen: (_ dragging: Bool) -> Void = { _ in }
    /// Two-finger horizontal swipe over the open island: -1 = previous, +1 = next.
    var onSwipe: (Int) -> Void = { _ in }

    private var monitors: [Any] = []
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    private var timer: Timer?
    private var screenFrame = CGRect.zero
    private var peekUntil = Date.distantPast
    private var intent = HoverIntent()
    /// Smoke tests pin the open height so screenshots match a real laptop screen.
    var openHeightOverride: CGFloat?
    /// Smoke tests show the drop target with no real drag in progress.
    var keepsFileDrag = false
    private var swipeDistance: CGFloat = 0
    private var swipeConsumed = false
    private var lastSwipe = Date.distantPast
    private var dragIdleTicks = 0
    private var fullOpenSize = CGSize(width: 820, height: 240)
    private var pageFit: (units: CGFloat, allShort: Bool)?
    /// The drag pasteboard's change count while no button is held. If it has
    /// moved on once the button is down, something with content (a file, an
    /// image) is being dragged, not a window or a selection rectangle.
    private var dragBaseline = NSPasteboard(name: .drag).changeCount
    /// Reading the drag pasteboard means asking another process, so it isn't
    /// done on every pointer move: only when the button has just been let go,
    /// and otherwise about once a second.
    private var dragBaselineReadAt: TimeInterval = 0
    private var buttonWasDown = false
    private var toastWork: DispatchWorkItem?
    /// A peek waiting for the current notification to finish (only the latest is kept).
    private var queuedPeek: (NotchToast, TimeInterval)?
    private var gestures = NotchGestureTracker()
    /// After a gesture closes the island or dismisses a peek, the pointer is
    /// still sitting on the notch; don't reopen until it has moved away once.
    private var holdShutUntilPointerLeaves = false

    init(state: NotchState, panel: NotchPanel) {
        self.state = state
        self.panel = panel
        super.init()
    }

    func start() {
        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Mouse-moved monitors need no special permission (only keyboard ones do).
        // Mouse-up is included so the drag baseline is refreshed the moment a drag ends.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.pointerMoved()
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) {
            monitors.append(local)
        }

        if let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            self?.scrolled(event)
            self?.gesture(event)
            return event
        }) {
            monitors.append(scroll)
        }
        // While collapsed the panel is click-through, so scrolls over the notch go
        // to the app underneath; a global monitor still sees them (no permission
        // needed for mouse and scroll events, only for keys).
        if let scroll = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            self?.gesture(event)
        }) {
            monitors.append(scroll)
        }

        // A dropdown (a size menu, a picker in Settings) draws outside the island;
        // keep the island open while it's up, wherever the pointer goes.
        NotificationCenter.default.addObserver(self, selector: #selector(menuBegan), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuEnded), name: NSMenu.didEndTrackingNotification, object: nil)

        // Safety net: re-evaluate a few times a second in case an event was missed
        // or a lock was released while the pointer sat still.
        let timer = Timer(timeInterval: 0.35, target: self, selector: #selector(tick), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        timer?.invalidate()
    }

    // MARK: - Geometry

    @objc private func menuBegan(_ note: Notification) {
        if state.isOpen { state.setLock("menu", true) }
    }

    @objc private func menuEnded(_ note: Notification) {
        // A beat later, so picking an item outside the island doesn't close it
        // before the pointer gets back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.state.setLock("menu", false)
        }
    }

    @objc private func screensChanged() {
        reposition()
    }

    /// The display the island should be on right now, per Settings > Show on.
    private func targetScreen() -> NSScreen? {
        let fallback = NSScreen.main ?? NSScreen.screens.first
        switch Prefs.shared.showOn {
        case "pointer":
            let pointer = NSEvent.mouseLocation
            // The top row of pixels sits at maxY, which `contains` leaves out.
            return NSScreen.screens.first { $0.frame.insetBy(dx: 0, dy: -1).contains(pointer) } ?? fallback
        case "active":
            return fallback
        default:
            return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? fallback
        }
    }

    /// Moves the island to another display when Show on says so. Only while
    /// it's at rest: never mid-open or mid-notification.
    private func followScreen() {
        guard Prefs.shared.showOn != "notch", !state.isOpen, state.toast == nil,
              let screen = targetScreen(), screen.frame != screenFrame else { return }
        reposition()
    }

    /// Finds the notch (or fakes one on displays without it) and parks the panel there.
    func reposition() {
        guard let screen = targetScreen() else { return }
        screenFrame = screen.frame

        let inset = screen.safeAreaInsets.top
        if inset > 0 {
            let left = screen.auxiliaryTopLeftArea?.width ?? 0
            let right = screen.auxiliaryTopRightArea?.width ?? 0
            var width = screen.frame.width - left - right
            if left <= 0 || right <= 0 || width < 100 || width > 420 { width = 200 }
            // macOS rounds the notch height down, which leaves the real notch poking
            // out under the island. A small, user-tunable extra hides it.
            let height = max(20, inset + CGFloat(Prefs.shared.notchHeightAdjustment))
            state.notchSize = CGSize(width: width, height: height)
            state.hasNotch = true
        } else {
            let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
            state.notchSize = CGSize(width: 190, height: min(max(menuBar, 24), 38))
            state.hasNotch = false
        }

        // The island may reach at most a set fraction of the way down the screen.
        let fraction = CGFloat(Prefs.shared.maxHeightFraction)
        let allowed = (screen.frame.height * fraction).rounded(.down)
        let openHeight = openHeightOverride
            ?? min(NotchMetrics.maxOpenSize.height, max(NotchMetrics.minOpenHeight, allowed))
        let openWidth = min(NotchMetrics.maxOpenSize.width, screen.frame.width - 160)
        let openSize = CGSize(width: openWidth, height: openHeight)
        fullOpenSize = openSize
        applyFit(animated: false)

        // The panel always has room for the full island; a fitted one sits in
        // the middle of it, and the clear margin around it lets clicks through.
        let width = openSize.width + 2 * NotchMetrics.panelPadding
        let height = openSize.height + NotchMetrics.tabBarSpace + NotchMetrics.panelPadding
        let frame = NSRect(
            x: screen.frame.midX - width / 2,
            y: screen.frame.maxY - height,
            width: width,
            height: height
        )
        panel.setFrame(frame, display: true)
    }

    /// How much of the island the current Home page needs: its width in layout
    /// units, and whether every widget on it is Short (half height). Nil means
    /// the full island (another tab, edit mode, the setting off).
    func setPageFit(_ fit: (units: CGFloat, allShort: Bool)?) {
        let changed = fit?.units != pageFit?.units || fit?.allShort != pageFit?.allShort
        pageFit = fit
        if changed { applyFit(animated: state.isOpen) }
    }

    private func applyFit(animated: Bool) {
        var size = fullOpenSize
        if let fit = pageFit {
            // Matches ExpandedView's side padding, so units keep their usual width.
            let inset = 2 * (NotchMetrics.openTopRadius + 12)
            let content = fullOpenSize.width - inset
            let needed = (content * fit.units / HomeLayout.maxUnits + inset).rounded(.up)
            size.width = min(fullOpenSize.width, max(NotchMetrics.minFittedWidth, needed))
            if fit.allShort {
                // Half the widget row goes; the header and margins stay.
                let row = fullOpenSize.height - NotchMetrics.openChromeHeight
                size.height = (fullOpenSize.height - row / 2).rounded()
            }
        }
        guard state.openSize != size else { return }
        if animated {
            withAnimation(.snappy(duration: 0.28)) { state.openSize = size }
        } else {
            state.openSize = size
        }
    }

    /// The strip that opens the island when touched: the notch plus any visible ears.
    private var triggerRect: CGRect {
        if let toast = state.toast {
            // Reaching for a toast opens the island on that item.
            let size = NotchMetrics.toastSize(notch: state.notchSize, style: toast.style)
            return CGRect(
                x: screenFrame.midX - size.width / 2,
                y: screenFrame.maxY - size.height,
                width: size.width,
                height: size.height + 40
            )
        }
        let width = NotchMetrics.collapsedWidth(notch: state.notchSize, ears: showsEars(), join: joinLive())
        // Extends past the top edge so a pointer jammed against the screen top still counts.
        return CGRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.maxY - state.notchSize.height,
            width: width,
            height: state.notchSize.height + 40
        )
    }

    /// The left ear while it holds a meeting's Join button (nil otherwise),
    /// from the island's outer edge to the notch. The whole ear counts, so the
    /// island doesn't start opening while you're aiming for the button.
    private var joinRect: CGRect? {
        guard state.toast == nil, joinLive() else { return nil }
        let width = NotchMetrics.collapsedWidth(notch: state.notchSize, ears: true, join: true)
        let left = screenFrame.midX - width / 2
        return CGRect(
            x: left,
            y: screenFrame.maxY - state.notchSize.height,
            width: screenFrame.midX - state.notchSize.width / 2 - left,
            height: state.notchSize.height + 40
        )
    }

    private var openRect: CGRect {
        let slack: CGFloat = 10
        let size = state.openSize
        return CGRect(
            x: screenFrame.midX - size.width / 2 - slack,
            // Includes the floating tab bar underneath, so reaching for it keeps the island open.
            y: screenFrame.maxY - size.height - NotchMetrics.tabBarSpace - slack,
            width: size.width + 2 * slack,
            height: size.height + NotchMetrics.tabBarSpace + slack + 40
        )
    }

    // MARK: - Hover state machine

    @objc private func tick() {
        // Nobody is pointing at a sleeping screen.
        guard ScreenAwake.shared.isAwake else { return }
        if Prefs.shared.showOn == "active" { followScreen() }
        pointerMoved()
        // A drag that ended without a drop: put the normal content back.
        if state.fileDrag, !keepsFileDrag {
            if NSEvent.pressedMouseButtons & 1 == 0 {
                dragIdleTicks += 1
                if dragIdleTicks >= 2 { state.fileDrag = false }
            } else {
                dragIdleTicks = 0
            }
        } else {
            dragIdleTicks = 0
        }
    }

    /// Two-finger gestures on the notch (see NotchGestureTracker):
    /// - closed: pull down over the notch to open
    /// - a peek or notification showing: pull down to open on it, push up or
    ///   flick sideways to dismiss it
    /// - a meeting's Join button in the ear (no toast): push up or flick
    ///   sideways to put it away; the ears go back to the countdown
    /// - open: push up over the top strip (tabs and date) to close. Only there,
    ///   because the lists below scroll with the same motion.
    private func gesture(_ event: NSEvent) {
        guard Prefs.shared.trackpadGestures else { return }
        guard let direction = gestures.feed(
            dx: event.scrollingDeltaX,
            dy: event.scrollingDeltaY,
            began: event.phase.contains(.began) || event.phase.contains(.mayBegin),
            hasPhases: !event.phase.isEmpty || !event.momentumPhase.isEmpty,
            momentum: !event.momentumPhase.isEmpty,
            inverted: event.isDirectionInvertedFromDevice
        ) else { return }
        let pointer = NSEvent.mouseLocation
        if state.isOpen {
            guard direction == .up, topStripRect.contains(pointer), state.locks.isEmpty else { return }
            peekUntil = .distantPast
            holdShutUntilPointerLeaves = true
            close()
        } else if triggerRect.contains(pointer) {
            switch direction {
            case .down:
                open()
            case .up, .sideways:
                if state.toast != nil {
                    holdShutUntilPointerLeaves = true
                    dismissToast()
                } else if joinLive() {
                    holdShutUntilPointerLeaves = true
                    dismissJoin()
                }
            }
        }
    }

    /// The open island's top strip: the black cap with the tabs and the date.
    /// Dragging a file up towards the notch opens the island while the pointer is
    /// still well below the top edge, so you drop on it before reaching the edge
    /// (where macOS would start Mission Control instead).
    private func approachingWithFile(_ pointer: CGPoint) -> Bool {
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return false }
        let width = state.openSize.width
        let zone = CGRect(x: screenFrame.midX - width / 2, y: screenFrame.maxY - NotchMetrics.dragApproachDistance,
                          width: width, height: NotchMetrics.dragApproachDistance + 1)
        // Where the pointer is costs nothing to check; the pasteboard is asked
        // only once the drag is actually in the zone.
        return zone.contains(pointer) && NSPasteboard(name: .drag).changeCount != dragBaseline
    }

    private var topStripRect: CGRect {
        let size = state.openSize
        let band = state.notchSize.height + 30
        return CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - band, width: size.width, height: band)
    }

    /// Turns a horizontal trackpad swipe (or shift-scroll) into a single page flip.
    private func scrolled(_ event: NSEvent) {
        guard state.isOpen, state.tab == .home else { return }
        // Ignore the coasting that follows a swipe.
        guard event.momentumPhase.isEmpty else { return }
        if event.phase.contains(.began) {
            swipeDistance = 0
            swipeConsumed = false
        }
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
        swipeDistance += event.scrollingDeltaX
        let hasGesturePhases = !event.phase.isEmpty
        if hasGesturePhases {
            guard !swipeConsumed, abs(swipeDistance) > 36 else { return }
            swipeConsumed = true
        } else {
            // A plain mouse wheel has no gesture phases; rate-limit instead.
            guard abs(swipeDistance) > 4, Date().timeIntervalSince(lastSwipe) > 0.45 else { return }
            lastSwipe = Date()
        }
        // Content follows the fingers: swiping left brings in the next page.
        onSwipe(swipeDistance < 0 ? 1 : -1)
        swipeDistance = 0
    }

    private func pointerMoved() {
        let pointer = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        let buttonDown = NSEvent.pressedMouseButtons & 1 == 1
        if !buttonDown, buttonWasDown || now - dragBaselineReadAt > 1 {
            dragBaseline = NSPasteboard(name: .drag).changeCount
            dragBaselineReadAt = now
        }
        buttonWasDown = buttonDown
        // Crossing to another display: bring the island along before the
        // pointer reaches the top of it.
        if Prefs.shared.showOn == "pointer", !screenFrame.insetBy(dx: 0, dy: -1).contains(pointer) {
            followScreen()
        }
        intent.record(pointer, at: now)
        if state.isOpen {
            if openRect.contains(pointer) {
                closeWork?.cancel()
                closeWork = nil
                // Once the pointer has arrived, a timed "peek" behaves like a normal hover.
                peekUntil = .distantPast
            } else {
                scheduleClose()
            }
        } else if let join = joinRect, join.contains(pointer), !approachingWithFile(pointer) {
            // The Join button in the ear is clicked where it is rather than
            // opening the island. The panel takes clicks only while the pointer
            // is over that ear, so the menu bar around it is never blocked, and
            // hover-to-open waits until the pointer moves on to the notch.
            // (Holding the button down while clicking stays here; only a file
            // being dragged in opens the island, for the Shelf.)
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            openWork?.cancel()
            openWork = nil
            intent.reset()
        } else {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            considerOpening(at: pointer)
        }
    }

    /// While closed: open when the pointer has settled on the notch (see HoverIntent).
    private func considerOpening(at pointer: CGPoint) {
        let inside = triggerRect.contains(pointer) || approachingWithFile(pointer)
        if holdShutUntilPointerLeaves {
            guard !inside else { return }
            holdShutUntilPointerLeaves = false
        }
        let dwell = Prefs.shared.hoverDelay
        // Dragging a file in needs the drop targets at once, and "Instant" in
        // Settings means exactly that: skip the intent check.
        if inside, dwell < 0.02 || NSEvent.pressedMouseButtons & 1 == 1 {
            open()
            return
        }
        openWork?.cancel()
        openWork = nil
        switch intent.evaluate(inside: inside, pointer: pointer, at: ProcessInfo.processInfo.systemUptime, dwell: dwell) {
        case .open:
            open()
        case .wait(let seconds):
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.state.isOpen else { return }
                self.openWork = nil
                self.considerOpening(at: NSEvent.mouseLocation)
            }
            openWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        case .idle:
            break
        }
    }

    private func scheduleClose() {
        guard closeWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.closeWork = nil
            if self.shouldStayOpen { return }
            self.close()
        }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, Prefs.shared.closeDelay), execute: work)
    }

    private var shouldStayOpen: Bool {
        if Prefs.shared.stayOpen { return true }
        if !state.locks.isEmpty { return true }
        if Date() < peekUntil { return true }
        return openRect.contains(NSEvent.mouseLocation)
    }

    func open() {
        openWork?.cancel()
        openWork = nil
        intent.reset()
        guard !state.isOpen else { return }
        let dragging = NSEvent.pressedMouseButtons & 1 == 1
        willOpen(dragging)
        toastWork?.cancel()
        queuedPeek = nil
        state.toast = nil
        state.isOpen = true
        panel.ignoresMouseEvents = false
        if Prefs.shared.hapticOnOpen {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }

    func close() {
        closeWork?.cancel()
        closeWork = nil
        guard state.isOpen else { return }
        state.isOpen = false
        state.isDropTargeted = false
        state.fileDrag = false
        panel.ignoresMouseEvents = true
        if panel.isKeyWindow {
            // Hand keyboard focus back to whatever app was in front.
            let panel = self.panel
            let state = self.state
            panel.makeFirstResponder(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard !state.isOpen, panel.isKeyWindow else { return }
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
    }

    /// Flashes a message under the notch for a few seconds. Does nothing while the island is open.
    /// A peek never cuts a notification short: it waits and shows once the notification has gone.
    /// Returns false if it was dropped because the island is open.
    @discardableResult
    func showToast(_ toast: NotchToast, seconds: TimeInterval = 5) -> Bool {
        guard !state.isOpen else { return false }
        // A level bar is only useful right now, and Apple's indicator shows anyway:
        // it never interrupts a notification.
        if toast.level != nil, let current = state.toast, current.style == .notification {
            return false
        }
        if toast.style == .peek, let current = state.toast, current.style == .notification {
            queuedPeek = (toast, seconds)
            return true
        }
        toastWork?.cancel()
        state.toast = toast
        scheduleToastEnd(after: seconds)
        return true
    }

    private func scheduleToastEnd(after seconds: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.endToast() }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Keeps the island shut until the pointer has left the notch once, e.g.
    /// after clicking Join in the ear: the ear shrinks back under the pointer,
    /// which would otherwise count as hovering on the notch.
    func stayShutUntilPointerLeaves() {
        openWork?.cancel()
        openWork = nil
        holdShutUntilPointerLeaves = true
    }

    /// Takes the current toast down now (e.g. swiped away).
    func dismissToast() {
        toastWork?.cancel()
        endToast()
    }

    private func endToast() {
        state.toast = nil
        if !state.isOpen { panel.ignoresMouseEvents = true }
        if let (next, seconds) = queuedPeek {
            queuedPeek = nil
            // A short gap so the two read as separate messages.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.showToast(next, seconds: seconds) }
        }
    }

    /// Opens the island on its own for a few seconds (e.g. an agent needs approval).
    func peek(tab: NotchTab, seconds: TimeInterval) {
        peekUntil = Date().addingTimeInterval(seconds)
        if state.isOpen {
            state.tab = tab
        } else {
            open()
            state.tab = tab
        }
    }
}
