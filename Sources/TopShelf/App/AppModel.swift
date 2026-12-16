import AppKit
import Combine

/// Owns every feature model and wires them together. Views receive the
/// individual models they need; this is the one place that knows about all of them.
final class AppModel {
    static let shared = AppModel()

    let notch = NotchState()
    let nowPlaying = NowPlayingModel()
    let calendar = CalendarModel()
    let images = ImageToolsModel()
    let agents = AgentStore()
    let cloud = CloudStore()
    let layout = HomeLayout()
    let timer = TimerModel()
    let weather = WeatherModel()
    let shelf = ShelfModel()
    let inbox = InboxModel()
    let reminders = RemindersModel()
    let hookServer = HookServer()

    weak var controller: NotchController?
    private var lastClosed = Date.distantPast
    private var startedAt = Date()
    private var cancellables = Set<AnyCancellable>()

    /// The collapsed island grows "ears" when there is something worth a glance.
    var showsEars: Bool {
        nowPlaying.track?.isPlaying == true || !agents.sessions.isEmpty || timer.isActive || inbox.unreadTotal > 0
    }

    func start(smokeTest: Bool) {
        HookInstaller.installHelperBinary()

        hookServer.onMessage = { [weak self] message, connection in
            self?.agents.handle(message, connection: connection)
        }
        if !hookServer.start() {
            NSLog("TopShelf: could not open the hook socket at %@", Paths.socket.path)
        }

        agents.onAttention = { [weak self] _ in
            guard Prefs.shared.autoOpenOnAttention else { return }
            self?.controller?.peek(tab: .agents, seconds: 8)
        }
        images.requestPeek = { [weak self] in
            self?.controller?.peek(tab: .images, seconds: 6)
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
        hookServer.stop()
    }

    func attach(_ controller: NotchController) {
        self.controller = controller
        controller.showsEars = { [weak self] in self?.showsEars ?? false }
        controller.willOpen = { [weak self] dragging in self?.chooseTab(dragging: dragging) }
        controller.onSwipe = { [weak self] direction in self?.layout.go(by: direction) }
        // Size settings take effect as soon as they change.
        Prefs.shared.$maxHeightFraction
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

    /// Jumps to the Home page that holds the shelf (used after dropping a file on it).
    func showShelf() {
        layout.reveal(.shelf)
        notch.tab = .home
    }

    /// Decides which tab greets you when the island opens.
    private func chooseTab(dragging: Bool) {
        notch.dragChooser = dragging
        if let toast = notch.toast, !dragging {
            // Opened by reaching for a toast: go straight to what it was about.
            switch toast.target {
            case .inboxItem(let id):
                inbox.selection = id
                notch.tab = .inbox
            case .widget(let kind):
                layout.reveal(kind)
                notch.tab = .home
            case .tab(let tab):
                notch.tab = tab
            }
        } else if dragging {
            // Opened by dragging something onto the notch: the drop targets take over.
        } else if agents.attentionCount > 0 {
            notch.tab = .agents
        } else if Date().timeIntervalSince(lastClosed) > 4 {
            // A quick out-and-back keeps your place; otherwise start at Home.
            notch.tab = .home
        }
    }
}
