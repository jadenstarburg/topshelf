import AppKit

/// `TopShelf --smoke-test` drives the app through every tab with sample data,
/// saves a picture of each one, and exits. CI runs this to prove the app
/// launches, lays out, and can round-trip a hook event; it is also a quick way
/// to preview UI changes: screenshots land in ./smoke/.
final class SmokeTest {
    private let model: AppModel
    private let controller: NotchController
    private let panel: NotchPanel
    private let outputDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("smoke")

    init(model: AppModel, controller: NotchController, panel: NotchPanel) {
        self.model = model
        self.controller = controller
        self.panel = panel
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        print("SMOKE start")
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        // Approve one session automatically (CI checks the reply); leave the rest
        // pending so the Agents screenshot shows the approval card.
        model.agents.autoApproveForTesting = { $0.hasSuffix("ci-1") }
        // Screenshots are taken in a fixed order, so don't let an approval pop the island open.
        model.agents.onAttention = nil
        loadSampleData()

        // CI sends real hook events through the helper during the first few seconds.
        var delay = 10.0
        after(delay) { self.snapshot("collapsed") }
        for tab in NotchTab.allCases {
            delay += 0.3
            after(delay) {
                self.controller.peek(tab: tab, seconds: 60)
                self.model.notch.tab = tab
            }
            delay += 1.2
            after(delay) { self.snapshot(tab.rawValue) }
        }
        after(delay + 0.5) {
            let sessions = self.model.agents.sessions
            for session in sessions {
                print("SMOKE session \(session.id) status=\(session.status.label) activity=\(session.activity)")
            }
            print("SMOKE now-playing source=\(self.model.nowPlaying.source)")
            print("SMOKE_OK")
            exit(0)
        }
    }

    private func after(_ seconds: Double, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func loadSampleData() {
        model.nowPlaying.stop()
        model.nowPlaying.track = Track(
            title: "Sample Track",
            artist: "Sample Artist",
            album: "Sample Album",
            bundleID: nil,
            duration: 214,
            elapsed: 61,
            timestamp: Date(),
            rate: 1,
            isPlaying: true
        )
        let now = Date()
        model.calendar.access = .granted
        model.calendar.events = [
            CalEvent(id: "1", title: "Weekly sync", start: now.addingTimeInterval(8 * 60), end: now.addingTimeInterval(38 * 60), isAllDay: false, color: .systemBlue, location: nil, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"), calendarID: "a"),
            CalEvent(id: "2", title: "Planning review", start: now.addingTimeInterval(95 * 60), end: now.addingTimeInterval(155 * 60), isAllDay: false, color: .systemOrange, location: "Room 2", joinURL: nil, calendarID: "a"),
            CalEvent(id: "3", title: "Long run", start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600), isAllDay: false, color: .systemGreen, location: nil, joinURL: nil, calendarID: "b"),
        ]
    }

    /// Renders the panel's own contents to a PNG (no screen-recording permission needed).
    private func snapshot(_ name: String) {
        guard let view = panel.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            print("SMOKE snapshot \(name) unavailable")
            return
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return }
        let url = outputDirectory.appendingPathComponent("\(name).png")
        do {
            try data.write(to: url)
            print("SMOKE snapshot \(name) \(Int(view.bounds.width))x\(Int(view.bounds.height))")
        } catch {
            print("SMOKE snapshot \(name) failed: \(error.localizedDescription)")
        }
    }
}
