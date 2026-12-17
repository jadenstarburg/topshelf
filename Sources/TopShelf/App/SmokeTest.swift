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
        // A quarter of a 13-inch MacBook Air screen (956 pt tall), whatever CI's display is.
        // TOPSHELF_SMOKE_HEIGHT tries another Max height (for example 336).
        controller.openHeightOverride = ProcessInfo.processInfo.environment["TOPSHELF_SMOKE_HEIGHT"].flatMap { Double($0) }.map { CGFloat($0) } ?? 239
        controller.reposition()

        // CI sends real hook events through the helper during the first few seconds.
        var delay = 10.0
        after(delay) { self.snapshot("collapsed") }
        // A toast, the way a new text would arrive.
        delay += 0.3
        after(delay) {
            self.controller.showToast(NotchToast(
                id: "sample",
                target: .inboxItem("chat:sample-1"),
                title: "Sam Rivera",
                body: "Running 10 min late, grab a table if you get there first",
                icon: AppDirectory.icon(for: InboxModel.messagesBundleID)
            ), seconds: 3)
        }
        delay += 1.2
        after(delay) { self.snapshot("toast") }
        delay += 2.2
        // The slim peek strip, the way a new song is announced.
        after(delay) {
            self.controller.showToast(.peek(
                id: "sample-peek",
                title: "Sample Track",
                detail: "Sample Artist",
                icon: self.model.nowPlaying.artwork,
                symbol: "music.note",
                opens: .widget(.music)
            ), seconds: 2.5)
        }
        delay += 1.2
        after(delay) { self.snapshot("peek") }
        delay += 2
        // A power peek: tinted symbol, the way plugging in is announced.
        after(delay) {
            self.controller.showToast(AppModel.powerPeek(.pluggedIn(PowerReading(
                hasBattery: true, onAC: true, percent: 67, charging: true, minutesToEmpty: nil, adapterWatts: 96
            ))), seconds: 2.5)
        }
        delay += 1.2
        after(delay) { self.snapshot("peek-power") }
        delay += 2
        // An agent finishing its turn.
        after(delay) {
            if var session = self.model.agents.sessions.first {
                session.status = .done
                session.lastMessage = "Added the meeting countdown to the notch and pill, built, installed and pushed to main."
                self.controller.showToast(AppModel.agentFinishedPeek(session), seconds: 2.5)
            }
        }
        delay += 1.2
        after(delay) { self.snapshot("peek-agent") }
        delay += 2
        // A video meeting in the ears, in each of its states. The sample
        // calendar comes back afterwards for the Home screenshots.
        let sampleEvents = model.calendar.events
        func meeting(_ id: String, startsIn start: TimeInterval, lasts minutes: Double = 30) -> CalEvent {
            CalEvent(id: id, title: "Weekly sync", start: Date().addingTimeInterval(start), end: Date().addingTimeInterval(start + minutes * 60), isAllDay: false, color: .systemBlue, location: nil, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"), calendarID: "a")
        }
        let earSteps: [(String, () -> [CalEvent])] = [
            // Ten minutes out: video icon and an orange countdown.
            ("ears-meeting", { [meeting("ears-1", startsIn: 10 * 60)] }),
            // A minute and a half out: the left ear is the Join button.
            ("ears-join", { [meeting("ears-2", startsIn: 90)] }),
            // Started three minutes ago and not joined: Join stays, "Now".
            ("ears-join-late", { [meeting("ears-3", startsIn: -3 * 60)] }),
            // Joined: green icon, green countdown to the end.
            ("ears-joined", {
                let event = meeting("ears-4", startsIn: -20 * 60, lasts: 43)
                self.model.calendar.settle(event)
                return [event]
            }),
        ]
        for (name, events) in earSteps {
            after(delay) {
                self.model.calendar.events = events()
                self.model.calendar.refreshNextMeeting()
            }
            delay += 1.2
            after(delay) { self.snapshot(name) }
            delay += 0.3
        }
        after(delay) {
            self.model.calendar.events = sampleEvents
            self.model.calendar.refreshNextMeeting()
        }
        delay += 0.5
        // A level peek, the way a volume key press shows.
        after(delay) {
            self.controller.showToast(AppModel.levelPeek(LevelChange(kind: .volume, level: 0.62)), seconds: 2.5)
        }
        delay += 1.2
        after(delay) { self.snapshot("peek-volume") }
        delay += 2

        let layout = model.layout
        // Sample pages are added below; never save them over the real layout.
        layout.persists = false
        let notch = model.notch
        // Some steps flip the Inbox filter and the Settings category, which save
        // to the real preferences; these are put back once the steps are done.
        let prefs = Prefs.shared
        let savedUnreadOnly = prefs.inboxUnreadOnly
        let savedCategory = prefs.settingsCategory
        let steps: [(String, () -> Void)] = [
            ("home", {
                self.controller.peek(tab: .home, seconds: 120)
                layout.select(0)
            }),
            ("home-tools", { layout.select(1) }),
            ("home-more", {
                // A sample-only page for the widgets that aren't on the default pages.
                layout.pages.append(HomePage(name: "More", slots: [
                    WidgetSlot(kind: .duet, size: .medium),
                    WidgetSlot(kind: .inbox, size: .large),
                    WidgetSlot(kind: .reminders, size: .short),
                    WidgetSlot(kind: .weather, size: .short),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            ("home-music", {
                // Both Now Playing layouts, to show the artwork glow and bars.
                layout.pages.append(HomePage(name: "Music", slots: [
                    WidgetSlot(kind: .music, size: .large),
                    WidgetSlot(kind: .music, size: .medium),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            ("home-agenda", {
                layout.pages.append(HomePage(name: "Plan", slots: [
                    WidgetSlot(kind: .agenda, size: .wide),
                    WidgetSlot(kind: .agenda, size: .medium),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            ("home-clipboard", {
                layout.pages.append(HomePage(name: "Clip", slots: [
                    WidgetSlot(kind: .clipboard, size: .large),
                    WidgetSlot(kind: .clipboard, size: .short),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            // Every widget at Small (narrow), then each one Wide beside two Mediums.
            ("sizes-small-1", {
                layout.pages.append(HomePage(name: "Small 1", slots: [.music, .calendar, .agents, .inbox, .reminders, .duet].map { WidgetSlot(kind: $0, size: .narrow) }))
                layout.select(layout.pages.count - 1)
            }),
            ("sizes-small-2", {
                layout.pages.append(HomePage(name: "Small 2", slots: [.timer, .weather, .agenda, .clipboard, .shelf].map { WidgetSlot(kind: $0, size: .narrow) }))
                layout.select(layout.pages.count - 1)
            }),
            // A page of only Short widgets: side by side under a half-height island.
            ("fit-short", {
                layout.pages.append(HomePage(name: "Fit", slots: [.music, .timer, .weather].map { WidgetSlot(kind: $0, size: .short) }))
                layout.select(layout.pages.count - 1)
            }),
            // Two Medium widgets: a narrower island.
            ("fit-narrow", {
                layout.pages.append(HomePage(name: "Fit 2", slots: [.music, .reminders].map { WidgetSlot(kind: $0, size: .medium) }))
                layout.select(layout.pages.count - 1)
            }),
            ("sizes-short", {
                layout.pages.append(HomePage(name: "Short", slots: [.music, .calendar, .agents, .inbox, .duet, .timer, .agenda, .shelf].map { WidgetSlot(kind: $0, size: .short) }))
                layout.select(layout.pages.count - 1)
            }),
            // Half height at other widths: two half-height Wides stack in one
            // wide column, then two half-height Smalls in one narrow column.
            ("sizes-stack", {
                layout.pages.append(HomePage(name: "Stack", slots: [
                    WidgetSlot(kind: .music, size: .short, stackWidth: .wide),
                    WidgetSlot(kind: .inbox, size: .short, stackWidth: .wide),
                    WidgetSlot(kind: .timer, size: .short, stackWidth: .narrow),
                    WidgetSlot(kind: .reminders, size: .short, stackWidth: .narrow),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            // Three Reminders widgets, each showing different lists: all, one, two.
            ("sizes-lists", {
                layout.pages.append(HomePage(name: "Lists", slots: [
                    WidgetSlot(kind: .reminders, size: .medium),
                    WidgetSlot(kind: .reminders, size: .medium, lists: ["list-work"]),
                    WidgetSlot(kind: .reminders, size: .medium, lists: ["list-home", "list-errands"]),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            // Different widths never share a column, so each keeps its own.
            ("sizes-stack-mixed", {
                layout.pages.append(HomePage(name: "Stack 2", slots: [
                    WidgetSlot(kind: .agents, size: .short, stackWidth: .large),
                    WidgetSlot(kind: .weather, size: .short),
                ]))
                layout.select(layout.pages.count - 1)
            }),
            // The Calendar widget alone at Wide: month grid, divider, event list.
            ("sizes-wide-calendar-only", {
                layout.pages.append(HomePage(name: "Calendar", slots: [WidgetSlot(kind: .calendar, size: .wide)]))
                layout.select(layout.pages.count - 1)
            }),
        ] + SmokeTest.widePages.map { kinds in
            ("sizes-wide-\(kinds[0].rawValue)", {
                layout.pages.append(HomePage(name: "Wide", slots: [WidgetSlot(kind: kinds[0], size: .wide)] + kinds.dropFirst().map { WidgetSlot(kind: $0, size: .medium) }))
                layout.select(layout.pages.count - 1)
            })
        } + [
            ("home-edit", {
                layout.select(0)
                layout.editing = true
            }),
            // The Inbox on its default Unread view, then with All.
            ("inbox", {
                layout.editing = false
                prefs.inboxUnreadOnly = true
                notch.tab = .inbox
            }),
            ("inbox-all", { prefs.inboxUnreadOnly = false }),
            ("notifications", { notch.tab = .notifications }),
            ("agents", { notch.tab = .agents }),
            // A file dragged onto the notch.
            ("drop", {
                notch.tab = .home
                self.controller.keepsFileDrag = true
                notch.fileDrag = true
            }),
            ("settings", {
                self.controller.keepsFileDrag = false
                notch.fileDrag = false
                prefs.settingsCategory = SettingsCategory.general.rawValue
                // A pretend "update ready" so the Updates row shows its button.
                Updater.shared.showSample()
                notch.tab = .settings
            }),
        ] + SettingsCategory.allCases.filter { $0 != .general }.map { category in
            ("settings-\(category.rawValue)", { prefs.settingsCategory = category.rawValue })
        }
        for (name, action) in steps where SmokeTest.only.map({ name.hasPrefix($0) || name == "home" }) ?? true {
            delay += 0.3
            after(delay, action)
            delay += 1.2
            after(delay) { self.snapshot(name) }
        }

        // Hold on Home so CI can take a real screen capture (the only way to see the glass).
        after(delay + 0.3) {
            // Put back the two settings the steps above flipped; they save to
            // the owner's real preferences.
            prefs.inboxUnreadOnly = savedUnreadOnly
            prefs.settingsCategory = savedCategory
            notch.tab = .home
            layout.select(0)
            print("SMOKE hold")
        }
        // Back to the resting state, with a simulated notch safe area, to check
        // that the collapsed island's contents sit where they should.
        let notchHeight = model.notch.notchSize.height
        after(delay + 8) {
            self.controller.close()
            self.panel.contentView?.additionalSafeAreaInsets = NSEdgeInsets(top: notchHeight, left: 0, bottom: 0, right: 0)
        }
        after(delay + 10) { self.snapshot("notch-collapsed") }
        after(delay + 10.2) { self.controller.peek(tab: .home, seconds: 120) }
        after(delay + 12.2) { self.snapshot("notch-open") }
        // A display without a notch: the resting island becomes a pill.
        after(delay + 12.4) {
            self.controller.close()
            self.panel.contentView?.additionalSafeAreaInsets = NSEdgeInsets()
            self.model.notch.hasNotch = false
        }
        after(delay + 14) { self.snapshot("pill") }
        // A video meeting about to start: the pill widens for its Join button
        // and counts down to the start.
        after(delay + 14.2) {
            let now = Date()
            self.model.calendar.events = [
                CalEvent(id: "live", title: "Design review", start: now.addingTimeInterval(90), end: now.addingTimeInterval(31 * 60), isAllDay: false, color: .systemBlue, location: nil, joinURL: URL(string: "https://zoom.us/j/123"), calendarID: "a"),
            ]
            // Agent sessions stay: CI checks for them at the end, and with agent
            // alerts off (the default) they don't take an ear anyway.
            self.model.calendar.refreshNextMeeting()
        }
        after(delay + 15.2) { self.snapshot("pill-meeting") }
        // A FaceTime call that could be handed to this Mac: a green icon, no pop-up.
        after(delay + 15.4) {
            self.model.calendar.events = []
            self.model.calendar.refreshNextMeeting()
            self.model.inbox.setSampleCall(SystemNotification(id: "call", appID: "com.apple.FaceTime", title: "FaceTime Video", subtitle: nil, body: "Hand FaceTime Over to This Mac", date: Date()))
        }
        after(delay + 16.4) { self.snapshot("pill-call") }
        after(delay + 16.8) {
            for session in self.model.agents.sessions {
                print("SMOKE session \(session.id) status=\(session.status.label) activity=\(session.activity)")
            }
            print("SMOKE now-playing source=\(self.model.nowPlaying.source)")
            if let weather = self.model.weather.snapshot {
                print("SMOKE weather ok temp=\(weather.temperature) code=\(weather.code) hours=\(weather.hours.count)")
            } else {
                print("SMOKE weather missing error=\(self.model.weather.error ?? "none")")
            }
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
        model.audioOutputs.loadSample([
            AudioOutput(id: 1, name: "MacBook Pro Speakers", kind: .builtIn),
            AudioOutput(id: 2, name: "AirPods Pro", kind: .bluetooth),
            AudioOutput(id: 3, name: "Living Room", kind: .airPlay),
        ], current: 1)
        // Sample cover art, colorful enough to show the glow and colored bars.
        model.nowPlaying.artwork = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemOrange])?.draw(in: rect, angle: 45)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 105, dy: 105)).fill()
            return true
        }
        // Sample shelf items and a running timer, without touching saved state.
        model.shelf.persists = false
        model.shelf.add(urls: [Bundle.main.bundleURL, Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")])
        model.timer.start()

        let today = Calendar.current.startOfDay(for: Date())
        model.reminders.usesSampleData = true
        model.reminders.access = .granted
        model.reminders.lists = [
            ReminderList(id: "list-errands", title: "Errands", color: .systemGreen),
            ReminderList(id: "list-home", title: "Home", color: .systemOrange),
            ReminderList(id: "list-work", title: "Work", color: .systemBlue),
        ]
        model.reminders.items = RemindersModel.sorted([
            ReminderItem(id: "r1", title: "Send invoice", due: today.addingTimeInterval(-86_400), hasTime: false, list: "Work", listID: "list-work", color: .systemBlue),
            ReminderItem(id: "r2", title: "Pick up packet", due: Date().addingTimeInterval(3 * 3600), hasTime: true, list: "Home", listID: "list-home", color: .systemOrange),
            ReminderItem(id: "r3", title: "Book hotel for race weekend", due: today.addingTimeInterval(3 * 86_400), hasTime: false, list: "Home", listID: "list-home", color: .systemOrange),
            ReminderItem(id: "r4", title: "Renew library card", due: nil, hasTime: false, list: "Errands", listID: "list-errands", color: .systemGreen),
        ])
        let parsed = RemindersModel.parse("call the vet tomorrow at 3pm")
        print("SMOKE reminder-parse title=\(parsed.title) due=\(parsed.due.map { "\($0)" } ?? "nil") hasTime=\(parsed.hasTime)")

        model.clipboard.loadSample([
            (.text("https://example.com/topshelf/releases"), Date().addingTimeInterval(-40)),
            (.text("Running 10 min late, grab a table if you get there first"), Date().addingTimeInterval(-300)),
            (.files([Bundle.main.bundleURL]), Date().addingTimeInterval(-900)),
            (.image(NSApp.applicationIconImage), Date().addingTimeInterval(-1800)),
            (.text("func sweep(now: Date = Date()) {\n    let hours = Prefs.shared.shelfExpiryHours"), Date().addingTimeInterval(-3600)),
        ])

        let earlier = Date().addingTimeInterval(-900)
        model.inbox.loadSample(
            conversations: [
                Conversation(id: "sample-1", name: nil, identifier: "Sam Rivera", isGroup: false, messages: [
                    ChatMessage(id: 1, text: "Are we still on for lunch?", isFromMe: false, date: earlier, sender: "Sam Rivera", isRead: true),
                    ChatMessage(id: 2, text: "Yes, noon at the usual place", isFromMe: true, date: earlier.addingTimeInterval(120), sender: nil, isRead: true),
                    ChatMessage(id: 3, text: "Running 10 min late, grab a table if you get there first", isFromMe: false, date: Date().addingTimeInterval(-60), sender: "Sam Rivera", isRead: false),
                ]),
                Conversation(id: "sample-2", name: "Trail crew", identifier: "chat2", isGroup: true, messages: [
                    ChatMessage(id: 4, text: "6am Saturday at the trailhead?", isFromMe: false, date: earlier.addingTimeInterval(-3000), sender: "Jordan", isRead: true),
                ]),
            ],
            notifications: [
                SystemNotification(id: "n1", appID: "com.apple.mail", title: "Alex Chen", subtitle: "Race weekend plans", body: "Booked the cabin for Friday and Saturday. Can you bring the cooler?", date: Date().addingTimeInterval(-300)),
                SystemNotification(id: "n4", appID: "com.apple.iCal", title: "Dentist", subtitle: nil, body: "Tomorrow at 9:00 AM", date: Date().addingTimeInterval(-200)),
                SystemNotification(id: "n3", appID: "sample.duet", title: "Claude Duet", subtitle: nil, body: "Your Thursday flight is booked. Want me to add it to your calendar?", date: Date().addingTimeInterval(-120)),
                SystemNotification(id: "n2", appID: "com.apple.reminders", title: "Reminders", subtitle: nil, body: "Stretch after the run", date: earlier.addingTimeInterval(-1200)),
            ]
        )

        let now = Date()
        model.calendar.access = .granted
        model.calendar.usesSampleData = true
        model.calendar.events = [
            CalEvent(id: "1", title: "Weekly sync", start: now.addingTimeInterval(8 * 60), end: now.addingTimeInterval(38 * 60), isAllDay: false, color: .systemBlue, location: nil, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"), calendarID: "a"),
            CalEvent(id: "2", title: "Planning review", start: now.addingTimeInterval(95 * 60), end: now.addingTimeInterval(155 * 60), isAllDay: false, color: .systemOrange, location: "Room 2", joinURL: nil, calendarID: "a"),
            CalEvent(id: "3", title: "Long run", start: now.addingTimeInterval(4 * 3600), end: now.addingTimeInterval(5 * 3600), isAllDay: false, color: .systemGreen, location: nil, joinURL: nil, calendarID: "b"),
        ]
        model.calendar.refreshNextMeeting()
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

    /// One page per widget at Wide, with two others at Medium beside it.
    static let widePages: [[WidgetKind]] = [
        [.music, .agents, .calendar],
        [.calendar, .inbox, .reminders],
        [.reminders, .duet, .timer],
        [.weather, .shelf, .clipboard],
        [.agents, .weather, .music],
        [.inbox, .timer, .shelf],
        [.duet, .clipboard, .agenda],
        [.timer, .calendar, .agents],
        [.shelf, .reminders, .inbox],
        [.clipboard, .music, .duet],
    ]

    /// TOPSHELF_SMOKE_ONLY=sizes renders just the Home steps whose names start
    /// with that, for a quicker look while working on widgets.
    static let only = ProcessInfo.processInfo.environment["TOPSHELF_SMOKE_ONLY"]

}
