import AppKit
import Combine

/// Owns every feature model and wires them together. Views receive the
/// individual models they need; this is the one place that knows about all of them.
final class AppModel {
    static let shared = AppModel()

    let notch = NotchState()
    let nowPlaying = NowPlayingModel()
    let calendar = CalendarModel()
    let agents = AgentStore()
    let cloud = CloudStore()
    let layout = HomeLayout()
    let timer = TimerModel()
    let weather = WeatherModel()
    let shelf = ShelfModel()
    let inbox = InboxModel()
    let reminders = RemindersModel()
    let power = PowerModel()
    let levels = LevelsModel()
    let camera = CameraModel()
    let clipboard = ClipboardModel()
    let audioOutputs = AudioOutputModel()
    let hookServer = HookServer()

    weak var controller: NotchController?
    private var lastClosed = Date.distantPast
    private var startedAt = Date()
    private var meetingTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    /// The collapsed island grows "ears" only for live things: music, a running
    /// timer, a meeting countdown (and agents if that setting is on). Unread
    /// counts never take an ear; they show on the tab bar's dots instead.
    var showsEars: Bool {
        nowPlaying.track?.isPlaying == true || (Prefs.shared.agentAlerts && !agents.sessions.isEmpty)
            || timer.isActive
            || meetingCountdown != nil || inbox.activeCall != nil || camera.inUse || camera.micInUse
    }

    /// The event the collapsed notch is counting down to, if the setting is on.
    var meetingCountdown: MeetingCountdown? {
        Prefs.shared.meetingPeeks ? calendar.nextMeeting : nil
    }

    /// The meeting whose Join button is in the left ear right now, if any.
    var liveJoin: CalEvent? {
        meetingCountdown.flatMap { $0.joinLive ? $0.event : nil }
    }

    /// The Join button in the ear was clicked: open the meeting and put the
    /// button away. The island stays shut until the pointer leaves, since the
    /// pointer is still sitting on the notch.
    func joinFromEars(_ event: CalEvent) {
        controller?.stayShutUntilPointerLeaves()
        if let url = event.joinURL { CalendarModel.join(event, url: url) }
        calendar.settle(event)
    }

    func start(smokeTest: Bool) {
        HookInstaller.installHelperBinary()

        hookServer.onMessage = { [weak self] message, connection in
            self?.agents.handle(message, connection: connection)
        }
        if !hookServer.start() {
            NSLog("TopShelf: could not open the hook socket at %@", Paths.socket.path)
        }

        agents.onAttention = { [weak self] session in
            // A chat asking through the notch is a question meant for you: a
            // toast even with agent alerts off (same setting as "finished").
            if session.kind == .chat {
                guard Prefs.shared.agentFinishToasts, let self else { return }
                self.controller?.showToast(AppModel.chatQuestionPeek(session), seconds: 8)
                return
            }
            guard Prefs.shared.agentAlerts, Prefs.shared.autoOpenOnAttention else { return }
            self?.controller?.peek(tab: .agents, seconds: 8)
        }
        // A toast when an agent finishes its turn. Its own setting, on even
        // with agent alerts off: finishing is worth hearing about, waiting isn't.
        agents.onFinish = { [weak self] session in
            guard Prefs.shared.agentFinishToasts, let self else { return }
            self.controller?.showToast(AppModel.agentFinishedPeek(session), seconds: 5)
        }

        timer.onFinish = { [weak self] in
            guard let self else { return }
            if self.notch.isOpen {
                // Already looking at the island: just bring the timer into view.
                self.layout.reveal(.timer)
                self.notch.tab = .home
            } else {
                let minutes = Int((self.timer.duration / 60).rounded())
                self.controller?.showToast(.peek(
                    id: "timer-\(Date().timeIntervalSince1970)",
                    title: "Time's up",
                    detail: "\(minutes) min timer",
                    symbol: "timer",
                    opens: .widget(.timer)
                ), seconds: 6)
            }
        }
        weather.start()
        inbox.onToast = { [weak self] toast in
            guard Prefs.shared.showToasts else { return }
            self?.controller?.showToast(toast)
        }
        if !smokeTest { inbox.start() }
        // The daily update check goes online, so never during the smoke test.
        if !smokeTest { Updater.shared.start() }

        // Meeting countdown and Join button in the ears: checked every ten
        // seconds and whenever the calendar changes. Not in the smoke test,
        // which can see a real calendar on the owner's Mac.
        if !smokeTest {
            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
                self?.calendar.refreshNextMeeting()
            }.relaxed()
            RunLoop.main.add(timer, forMode: .common)
            meetingTimer = timer
            calendar.$events
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.calendar.refreshNextMeeting() }
                .store(in: &cancellables)
        }
        // A Join button clicked anywhere (a Calendar widget, the ear) means
        // you've joined: the ear's Join button stands down.
        NotificationCenter.default.publisher(for: CalendarModel.joinedNotification)
            .compactMap { $0.object as? String }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] key in self?.calendar.settle(key: key) }
            .store(in: &cancellables)

        levels.onChange = { [weak self] change in
            guard Prefs.shared.levelPeeks else { return }
            // Same id for every change of a kind, so the bar updates in place
            // and stays up until 1.5 s after the last press.
            self?.controller?.showToast(AppModel.levelPeek(change), seconds: 1.5)
        }
        levels.isShowing = { [weak self] kind in
            self?.notch.toast?.id == AppModel.levelPeekID(kind)
        }
        if !smokeTest {
            levels.start()
            camera.start()
            audioOutputs.start()
            // Joining from somewhere else (the Zoom app, a link in an email)
            // turns the camera or microphone on: take that as joined. Only a
            // change from off to on counts, so still being in an earlier call
            // doesn't. Subscribed after `start()`, whose first check already
            // ran, so whatever was on at launch isn't mistaken for joining.
            Publishers.Merge(
                camera.$inUse.removeDuplicates().dropFirst(),
                camera.$micInUse.removeDuplicates().dropFirst()
            )
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let event = self.liveJoin else { return }
                self.calendar.settle(event)
            }
            .store(in: &cancellables)
        }

        // Clipboard history: watched only while the setting is on, and forgotten
        // when it's turned off.
        if !smokeTest {
            Prefs.shared.$clipboardHistory
                .receive(on: DispatchQueue.main)
                .sink { [weak self] on in
                    guard let self else { return }
                    if on { self.clipboard.start() } else { self.clipboard.stop(); self.clipboard.clear() }
                }
                .store(in: &cancellables)
        }

        // Shelf: expire old items, and keep the island open while AirDrop is up.
        shelf.onSharing = { [weak self] active in self?.notch.setLock("airdrop", active) }
        if !smokeTest {
            shelf.start()
            Prefs.shared.$shelfExpiryHours
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.shelf.sweep() }
                .store(in: &cancellables)
        }

        power.onEvent = { [weak self] event in self?.peekAtPower(event) }
        // Real hardware only: a CI runner or a charger bumped mid-test shouldn't peek.
        if !smokeTest { power.start() }

        nowPlaying.start()
        startedAt = Date()
        // A new song peeks out under the notch. Keyed on title and artist, so pausing
        // and resuming the same song doesn't count; the short wait lets the new
        // artwork arrive and skips songs you flick straight past.
        nowPlaying.$track
            .map { track in track.map { "\($0.title)\u{1F}\($0.artist)" } }
            .removeDuplicates()
            .debounce(for: .seconds(0.6), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.peekAtTrack() }
            .store(in: &cancellables)
        agents.start()
        // The smoke test must not trigger a system permission dialog.
        calendar.start(requestIfNeeded: !smokeTest)
        reminders.start(requestIfNeeded: !smokeTest)

        notch.$isOpen
            .removeDuplicates()
            .sink { [weak self] open in
                guard let self else { return }
                if open {
                    self.agents.markSeen()
                    self.weather.refreshIfStale()
                } else {
                    self.lastClosed = Date()
                }
            }
            .store(in: &cancellables)
    }

    func stop() {
        nowPlaying.stop()
        power.stop()
        levels.stop()
        camera.stop()
        shelf.stop()
        clipboard.stop()
        audioOutputs.stop()
        hookServer.stop()
    }

    func attach(_ controller: NotchController) {
        self.controller = controller
        controller.showsEars = { [weak self] in self?.showsEars ?? false }
        controller.joinLive = { [weak self] in self?.liveJoin != nil }
        controller.dismissJoin = { [weak self] in
            guard let self, let event = self.liveJoin else { return }
            self.calendar.settle(event)
        }
        controller.willOpen = { [weak self] dragging in self?.chooseTab(dragging: dragging) }
        controller.onSwipe = { [weak self] direction in self?.layout.go(by: direction) }
        // Fit the island to the Home page on show. Received on the main queue so
        // the values have changed by the time it runs.
        Publishers.MergeMany(
            layout.$pages.map { _ in () }.eraseToAnyPublisher(),
            layout.$pageIndex.map { _ in () }.eraseToAnyPublisher(),
            layout.$editing.map { _ in () }.eraseToAnyPublisher(),
            notch.$tab.map { _ in () }.eraseToAnyPublisher(),
            notch.$fileDrag.map { _ in () }.eraseToAnyPublisher(),
            Prefs.shared.$fitIslandToPage.map { _ in () }.eraseToAnyPublisher(),
            Prefs.shared.$agentAlerts.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak controller] in controller?.setPageFit(self?.pageFit) }
        .store(in: &cancellables)
        // Size settings take effect as soon as they change.
        Prefs.shared.$maxHeightFraction
            .dropFirst()
            .sink { [weak controller] _ in
                DispatchQueue.main.async { controller?.reposition() }
            }
            .store(in: &cancellables)
        Prefs.shared.$showOn
            .dropFirst()
            .sink { [weak controller] _ in
                DispatchQueue.main.async { controller?.reposition() }
            }
            .store(in: &cancellables)
        Prefs.shared.$notchHeightAdjustment
            .dropFirst()
            .sink { [weak controller] _ in
                DispatchQueue.main.async { controller?.reposition() }
            }
            .store(in: &cancellables)
    }

    /// What the current Home page needs (see NotchController.setPageFit).
    private var pageFit: (units: CGFloat, allShort: Bool)? {
        guard Prefs.shared.fitIslandToPage, notch.tab == .home, !layout.editing, !notch.fileDrag,
              let page = layout.currentPage, !page.slots.isEmpty else { return nil }
        let columns = layout.columns(for: page)
        let units = columns.reduce(0) { $0 + $1.units }
        // The agent strip under the widgets needs the full height.
        let allShort = !Prefs.shared.agentAlerts && columns.allSatisfy { $0.slots.count == 1 && $0.slots[0].isStacked }
        return (units, allShort)
    }

    private func peekAtTrack() {
        // Whatever was already playing when TopShelf launched isn't news.
        guard Prefs.shared.peekOnTrackChange,
              Date().timeIntervalSince(startedAt) > 5,
              let track = nowPlaying.track, track.isPlaying, !track.title.isEmpty else { return }
        let icon = nowPlaying.artwork ?? track.bundleID.flatMap { AppDirectory.icon(for: $0) }
        controller?.showToast(.peek(
            id: "track-\(track.title)-\(track.artist)",
            title: track.title,
            detail: track.artist,
            icon: icon,
            symbol: "music.note",
            opens: .widget(.music)
        ), seconds: 3)
    }

    static func agentFinishedPeek(_ session: AgentSession) -> NotchToast {
        // Two lines, so the agent's closing message is readable: its last reply
        // when the hook sent one, otherwise just "Finished".
        let message = (session.lastMessage ?? session.activity).trimmingCharacters(in: .whitespacesAndNewlines)
        return NotchToast(
            id: "agent-done-\(session.id)-\(Int(session.updatedAt.timeIntervalSince1970))",
            target: .agentSession(session.id),
            title: "\(session.title) finished",
            body: message.isEmpty ? "Finished" : message,
            icon: nil,
            symbol: "checkmark.circle.fill",
            tint: .systemGreen
        )
    }

    static func chatQuestionPeek(_ session: AgentSession) -> NotchToast {
        NotchToast(
            id: "chat-ask-\(session.id)-\(Int(session.updatedAt.timeIntervalSince1970))",
            target: .agentSession(session.id),
            title: "\(session.appName ?? "Claude") asks",
            body: session.activity.replacingOccurrences(of: "Asking: ", with: ""),
            icon: nil,
            symbol: "questionmark.bubble.fill",
            tint: .systemOrange
        )
    }

    static func levelPeekID(_ kind: LevelKind) -> String {
        kind == .volume ? "level-volume" : "level-brightness"
    }

    static func levelPeek(_ change: LevelChange) -> NotchToast {
        let symbol: String
        switch change.kind {
        case .volume:
            if change.muted { symbol = "speaker.slash.fill" }
            else if change.level < 0.01 { symbol = "speaker.fill" }
            else if change.level < 0.34 { symbol = "speaker.wave.1.fill" }
            else if change.level < 0.67 { symbol = "speaker.wave.2.fill" }
            else { symbol = "speaker.wave.3.fill" }
        case .brightness:
            symbol = change.level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        }
        var toast = NotchToast.peek(
            id: levelPeekID(change.kind),
            title: change.kind == .volume ? "Volume" : "Brightness",
            detail: "",
            symbol: symbol,
            tint: .white,
            opens: .tab(.home)
        )
        toast.level = change.muted ? 0 : change.level
        return toast
    }

    /// Charger in or out, battery low: a short peek with what you'd want to know.
    private func peekAtPower(_ event: PowerEvent) {
        guard Prefs.shared.powerAlerts else { return }
        controller?.showToast(AppModel.powerPeek(event), seconds: 4)
    }

    static func powerPeek(_ event: PowerEvent) -> NotchToast {
        // Theme.success, Theme.attention and Theme.danger, as AppKit colours.
        let green = NSColor(srgbRed: 0.3, green: 0.85, blue: 0.5, alpha: 1)
        let orange = NSColor.orange
        let red = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.4, alpha: 1)
        switch event {
        case .pluggedIn(let reading):
            let watts = reading.adapterWatts.map { " · \($0) W charger" } ?? ""
            return .peek(
                id: "power-in-\(Date().timeIntervalSince1970)",
                // Not charging while plugged in means full, or macOS holding at 80%.
                title: reading.charging ? "Charging" : "Plugged in",
                detail: "\(reading.percent)%\(watts)",
                symbol: "battery.100percent.bolt",
                tint: green,
                opens: .tab(.home)
            )
        case .unplugged(let reading):
            return .peek(
                id: "power-out-\(Date().timeIntervalSince1970)",
                title: "On battery",
                detail: ["\(reading.percent)%", PowerModel.timeLeft(reading.minutesToEmpty)].compactMap { $0 }.joined(separator: " · "),
                symbol: batterySymbol(reading.percent),
                tint: .white,
                opens: .tab(.home)
            )
        case .low(let reading):
            return .peek(
                id: "power-low-\(reading.percent)-\(Date().timeIntervalSince1970)",
                title: "Battery low",
                detail: ["\(reading.percent)%", PowerModel.timeLeft(reading.minutesToEmpty)].compactMap { $0 }.joined(separator: " · "),
                symbol: batterySymbol(reading.percent),
                tint: reading.percent <= 10 ? red : orange,
                opens: .tab(.home)
            )
        }
    }

    private static func batterySymbol(_ percent: Int) -> String {
        switch percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    /// Jumps to the Home page that holds the shelf (used after dropping a file on it).
    func showShelf() {
        layout.reveal(.shelf)
        notch.tab = .home
    }

    /// Decides which tab greets you when the island opens.
    private func chooseTab(dragging: Bool) {
        notch.fileDrag = dragging
        if let toast = notch.toast, !dragging {
            // Opened by reaching for a toast: go straight to what it was about.
            switch toast.target {
            case .inboxItem(let id):
                inbox.selection = id
                notch.tab = inbox.section(ofItemID: id) == .inbox ? .inbox : .notifications
            case .agentSession(let id):
                agents.focusID = id
                notch.tab = .agents
            case .widget(let kind):
                layout.reveal(kind)
                notch.tab = .home
            case .tab(let tab):
                notch.tab = tab
            }
        } else if dragging {
            // Opened by dragging something onto the notch: the Shelf drop target takes over.
        } else if Prefs.shared.agentAlerts, agents.attentionCount > 0 {
            notch.tab = .agents
        } else if let chosen = NotchTab(rawValue: Prefs.shared.openTab) {
            // Settings > General > "Opens to": always land on the chosen tab,
            // wherever you left off. "Last view" (any other value) leaves the
            // tab alone, so the island reopens where you were.
            notch.tab = chosen
        }
    }
}
