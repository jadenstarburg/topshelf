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
    let hookServer = HookServer()

    weak var controller: NotchController?
    private var lastClosed = Date.distantPast
    private var cancellables = Set<AnyCancellable>()

    /// The collapsed island grows "ears" when there is something worth a glance.
    var showsEars: Bool {
        nowPlaying.track?.isPlaying == true || !agents.sessions.isEmpty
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

        nowPlaying.start()
        agents.start()
        // The smoke test must not trigger a system permission dialog.
        calendar.start(requestIfNeeded: !smokeTest)

        notch.$isOpen
            .removeDuplicates()
            .sink { [weak self] open in
                guard let self else { return }
                if open {
                    self.agents.markSeen()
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
    }

    /// Decides which tab greets you when the island opens.
    private func chooseTab(dragging: Bool) {
        if dragging {
            // Opened by dragging something onto the notch: that's for the image tools.
            notch.tab = .images
        } else if agents.attentionCount > 0 {
            notch.tab = .agents
        } else if Date().timeIntervalSince(lastClosed) > 4 {
            // A quick out-and-back keeps your place; otherwise start at Home.
            notch.tab = .home
        }
    }
}
