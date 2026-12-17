import AppKit
import SwiftUI

/// The groups down the left of Settings. The raw value is what
/// `Prefs.settingsCategory` remembers, and what the smoke test's
/// `settings-<category>` screenshots are named after.
enum SettingsCategory: String, CaseIterable {
    case general, home, calendar, music, inbox, agents

    var title: String {
        switch self {
        case .general: return "General"
        case .home: return "Home"
        case .calendar: return "Calendar"
        case .music: return "Music & system"
        case .inbox: return "Inbox"
        case .agents: return "Agents"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .home: return "house"
        case .calendar: return "calendar"
        case .music: return "music.note"
        case .inbox: return "tray"
        case .agents: return "terminal"
        }
    }
}

/// Settings: a list of categories on the left, the chosen one's settings on
/// the right. The island is short, so each category is laid out in two
/// columns to fit without scrolling; the longest can still scroll.
struct SettingsView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var weather: WeatherModel
    @ObservedObject var layout: HomeLayout
    @ObservedObject var inbox: InboxModel
    /// Lets the city field keep the island open while you type. Optional so
    /// Settings still works where it's built without one.
    var state: NotchState? = nil
    @ObservedObject var updater = Updater.shared

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var claudeInstalled = HookInstaller.isInstalled(.claude)
    @State private var codexInstalled = HookInstaller.isInstalled(.codex)
    @State private var hookNote: String?
    @State private var chatToolInstalled = ChatToolInstaller.isInstalled
    @State private var accessibilityAllowed = DesktopBridge.trusted
    @State private var cityDraft = ""
    @State private var cityNote: String?
    @FocusState private var cityFocused: Bool

    private var current: SettingsCategory {
        SettingsCategory(rawValue: prefs.settingsCategory) ?? .general
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            rail
                .frame(width: 132)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
            // Switching category is instant: it's done often, and a slide would
            // only slow it down. The id starts each category scrolled to the top.
            ScrollView(.vertical, showsIndicators: false) {
                page(current)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .id(current)
        }
        // Notices when Accessibility is turned on in System Settings, so the
        // Allow button goes away without reopening Settings.
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            if accessibilityAllowed != DesktopBridge.trusted { accessibilityAllowed = DesktopBridge.trusted }
        }
    }

    // MARK: - Category list

    private var rail: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Scrolls only if the island is set very short.
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SettingsCategory.allCases, id: \.self) { category in
                        railRow(category)
                    }
                }
            }
            // Outside the scrolling list, so Quit is always in reach.
            PillButton(title: "Quit TopShelf", symbol: "power") {
                NSApp.terminate(nil)
            }
        }
    }

    private func railRow(_ category: SettingsCategory) -> some View {
        let on = category == current
        return Button {
            prefs.settingsCategory = category.rawValue
        } label: {
            HStack(spacing: 7) {
                Image(systemName: category.symbol)
                    .font(.system(size: TextSize.label, weight: .semibold))
                    .frame(width: 16)
                Text(category.title)
                    .font(.system(size: TextSize.label, weight: on ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Color.white : Theme.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(on ? Theme.cardStrong : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle(hover: .rounded(7)))
    }

    @ViewBuilder private func page(_ category: SettingsCategory) -> some View {
        switch category {
        case .general: generalPage
        case .home: homePage
        case .calendar: calendarPage
        case .music: musicPage
        case .inbox: inboxPage
        case .agents: agentsPage
        }
    }

    // MARK: - General

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            columns {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(isOn: $launchAtLogin) { label("Open at login") }
                        .toggleStyle(IslandToggleStyle())
                        .onChange(of: launchAtLogin) { _, enabled in
                            LoginItem.set(enabled)
                            launchAtLogin = LoginItem.isEnabled
                        }
                    HStack {
                        label("Show on")
                        Picker("", selection: $prefs.showOn) {
                            Text("Built-in display").tag("notch")
                            Text("Display with the pointer").tag("pointer")
                            Text("Display in use").tag("active")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .frame(width: 170)
                    }
                    .help("On a display without a notch the island rests as a small pill in the menu bar, shown while something is playing or running")
                    HStack(spacing: 6) {
                        label("Max height")
                        Picker("", selection: $prefs.maxHeightFraction) {
                            Text("20% of screen").tag(0.2)
                            Text("25% of screen").tag(0.25)
                            Text("30% of screen").tag(0.3)
                            Text("35% of screen").tag(0.35)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .frame(width: 130)
                    }
                    HStack(spacing: 4) {
                        label("Notch height")
                        IconButton(symbol: "minus", size: 9, tint: Theme.secondary, help: "Shorter") {
                            prefs.notchHeightAdjustment = max(-4, prefs.notchHeightAdjustment - 1)
                        }
                        Text(String(format: "%+.0f pt", prefs.notchHeightAdjustment))
                            .font(.system(size: TextSize.caption, weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 34)
                        IconButton(symbol: "plus", size: 9, tint: Theme.secondary, help: "Taller") {
                            prefs.notchHeightAdjustment = min(12, prefs.notchHeightAdjustment + 1)
                        }
                    }
                    .help("Nudge the collapsed island until it covers the real notch exactly")
                    toggle("Fit the island to each Home page", $prefs.fitIslandToPage)
                        .help("A page with only a few widgets gets a narrower island, and a page of only Short widgets a shorter one")
                }
            } right: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        label("Hover delay")
                        Slider(value: $prefs.hoverDelay, in: 0...0.5)
                            .controlSize(.mini)
                            .frame(width: 90)
                        Text(prefs.hoverDelay < 0.02 ? "Instant" : String(format: "%.2fs", prefs.hoverDelay))
                            .font(.system(size: TextSize.caption).monospacedDigit())
                            .foregroundStyle(Theme.tertiary)
                    }
                    .help("How long the pointer rests on the notch before it opens. Sweeping past on the way to the menu bar never opens it, unless this is Instant.")
                    HStack {
                        label("Opens to")
                        Picker("", selection: $prefs.openTab) {
                            ForEach(NotchTab.allCases.filter { $0 != .settings }, id: \.self) { tab in
                                Text(tab.label).tag(tab.rawValue)
                            }
                            Divider()
                            Text("Last view").tag("last")
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .frame(width: 130)
                    }
                    .help("The tab you land on every time the island opens, wherever you left off. Last view reopens where you were instead. Reaching for a toast still opens what it was about.")
                    HStack {
                        label("Close after")
                        Picker("", selection: $prefs.closeDelay) {
                            Text("Right away").tag(0.12)
                            Text("Half a second").tag(0.5)
                            Text("1 second").tag(1.0)
                            Text("2 seconds").tag(2.0)
                            Text("5 seconds").tag(5.0)
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        .frame(width: 130)
                        .disabled(prefs.stayOpen)
                    }
                    .help("How long the island waits after the pointer leaves it before closing")
                    toggle("Stay open until I close it", $prefs.stayOpen)
                        .help("The island stays open when the pointer leaves. Close it with the X in the tab bar or a swipe up on its top edge.")
                    toggle("Two-finger swipe: down opens, up closes", $prefs.trackpadGestures)
                        .help("With the pointer on the notch, a two-finger trackpad swipe down opens the island at once, and a swipe up over the open island's top strip closes it. A swipe up or sideways also dismisses whatever is showing under the notch.")
                    toggle("Haptic tap when it opens", $prefs.hapticOnOpen)
                }
            }
            // The tab bar's note sits beside its heading to save a line, and
            // the Updates row shares that line, so General doesn't scroll.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    sectionTitle("Tab bar")
                    Text("Settings always stays.")
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                        .help("Settings always stays in the tab bar, so you can find your way back here.")
                    Spacer(minLength: 12)
                    updatesRow
                }
                HStack(spacing: 16) {
                    ForEach(NotchTab.allCases.filter { $0 != .settings }, id: \.self) { tab in
                        toggle(tab.label, tabBinding(tab))
                    }
                }
            }
        }
    }

    // MARK: - Home

    private var homePage: some View {
        columns {
            section("Home") {
                HStack(spacing: 6) {
                    label("Shelf items leave after")
                    Picker("", selection: $prefs.shelfExpiryHours) {
                        Text("1 hour").tag(1)
                        Text("8 hours").tag(8)
                        Text("1 day").tag(24)
                        Text("1 week").tag(168)
                        Text("Never").tag(0)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 100)
                }
                toggle("Clipboard history (memory only)", $prefs.clipboardHistory)
                PillButton(title: "Reset widgets and pages", symbol: "arrow.counterclockwise", action: layout.resetToDefaults)
            }
        } right: {
            section("Weather") {
                HStack(spacing: 6) {
                    TextField(prefs.weatherCity.isEmpty ? "City" : prefs.weatherCity, text: $cityDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: TextSize.label))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Theme.card, in: Capsule())
                        .focused($cityFocused)
                        .onSubmit(setCity)
                    PillButton(title: "Set", action: setCity)
                }
                Text(cityNote ?? (prefs.weatherCity.isEmpty ? "Type your city, e.g. \"Austin, TX\"." : "Showing \(prefs.weatherCity). Type a city, e.g. \"Austin, TX\"."))
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(2)
                toggle("Celsius", $prefs.weatherCelsius)
            }
            .onChange(of: cityDraft) { _, _ in updateCityLock() }
            .onChange(of: cityFocused) { _, _ in updateCityLock() }
            .onDisappear { state?.setLock("settings-city", false) }
        }
    }

    // MARK: - Calendar

    private var calendarPage: some View {
        columns {
            section("Meetings") {
                toggle("Meeting countdown and Join", $prefs.meetingPeeks)
            }
        } right: {
            section("Calendars") {
                if calendar.access != .granted {
                    PillButton(title: "Allow calendar access") {
                        if calendar.access == .denied {
                            calendar.openPrivacySettings()
                        } else {
                            calendar.requestAccess()
                        }
                    }
                }
                // Two columns of calendars where there's room, so a long list
                // needs less scrolling.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(calendar.calendars) { source in
                        Toggle(isOn: visibility(of: source.id)) {
                            HStack(spacing: 5) {
                                Circle().fill(Color(nsColor: source.color)).frame(width: 7, height: 7)
                                Text(source.title).font(.system(size: TextSize.label)).lineLimit(1)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Music & system

    private var musicPage: some View {
        columns {
            section("Music") {
                toggle("Show each new song under the notch", $prefs.peekOnTrackChange)
                HStack(spacing: 6) {
                    label("Music source")
                    Text(nowPlaying.source == "system" ? "Everything (system-wide)" : "Spotify and Music only")
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.tertiary)
                }
            }
        } right: {
            section("System") {
                toggle("Charger and low-battery alerts", $prefs.powerAlerts)
                toggle("Volume and brightness bar", $prefs.levelPeeks)
            }
        }
    }

    // MARK: - Inbox

    private var inboxPage: some View {
        columns {
            section("Inbox") {
                HStack(spacing: 6) {
                    Image(systemName: inbox.access == .granted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(inbox.access == .granted ? Theme.success : Theme.tertiary)
                    label(inboxStatus)
                }
                toggle("Show only unread in the Inbox", $prefs.inboxUnreadOnly)
                    .help("The Inbox tab lists texts and email you haven't read yet. The switch at the top of its list flips this too.")
                toggle("Flash new ones under the notch", $prefs.showToasts)
            }
        } right: {
            section("macOS settings") {
                HStack(spacing: 6) {
                    PillButton(title: "Full Disk Access…", action: inbox.openFullDiskAccessSettings)
                    PillButton(title: "Banner styles…", action: inbox.openNotificationSettings)
                        .help("Set an app's alert style to None to stop its normal banners")
                }
                if !prefs.mutedApps.isEmpty {
                    Text("Muted: " + prefs.mutedApps.map { AppDirectory.name(for: $0) }.joined(separator: ", "))
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(2)
                }
            }
        }
    }

    // MARK: - Agents

    private var agentsPage: some View {
        columns {
            section("Connections") {
                hookRow(.claude, installed: $claudeInstalled)
                hookRow(.codex, installed: $codexInstalled)
                HStack(spacing: 6) {
                    Image(systemName: chatToolInstalled ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(chatToolInstalled ? Theme.success : Theme.tertiary)
                    label("Ask-in-notch tool for Claude chats")
                    Spacer(minLength: 4)
                    PillButton(title: chatToolInstalled ? "Remove" : "Install") {
                        do {
                            if chatToolInstalled {
                                try ChatToolInstaller.uninstall()
                                hookNote = "Removed from Claude Desktop. Quit and reopen Claude to unload it."
                            } else {
                                try ChatToolInstaller.install()
                                hookNote = "Added to Claude Desktop. Quit and reopen Claude, then ask it to check in with you through the notch."
                            }
                        } catch {
                            hookNote = error.localizedDescription
                        }
                        chatToolInstalled = ChatToolInstaller.isInstalled
                    }
                }
                .help("Lets Claude in Claude Desktop's Chat and Cowork ask you a question in the notch and get your typed answer back")
                HStack(spacing: 6) {
                    Image(systemName: accessibilityAllowed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(accessibilityAllowed ? Theme.success : Theme.tertiary)
                    label("Type replies into Claude Desktop")
                    Spacer(minLength: 4)
                    if !accessibilityAllowed {
                        PillButton(title: "Allow") {
                            DesktopBridge.requestAccess()
                            DesktopBridge.openAccessibilitySettings()
                        }
                    }
                }
                .help("Replies to Claude Code sessions in the Claude app's Code tab are typed into its message box. Needs TopShelf turned on in Privacy & Security > Accessibility; without it, replies are copied for you to paste.")
                if let hookNote {
                    Text(hookNote)
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } right: {
            section("Behavior") {
                toggle("Approve prompts from the notch", $prefs.approveFromNotch)
                toggle("Show when an agent finishes", $prefs.agentFinishToasts)
                toggle("Agent alerts outside the Agents tab", $prefs.agentAlerts)
                    .help("The notch's ears, the strip on Home, the dot on the Agents tab and popping open. Off: agents only show in the Agents tab and widget.")
                if prefs.agentAlerts {
                    toggle("Pop open when an agent needs me", $prefs.autoOpenOnAttention)
                }
                toggle("Find Claude sessions without hooks", $prefs.discoverClaudeSessions)
                HStack(spacing: 6) {
                    label("Wait for me")
                    Picker("", selection: $prefs.permissionHoldSeconds) {
                        Text("30 sec").tag(30.0)
                        Text("2 min").tag(120.0)
                        Text("5 min").tag(300.0)
                        Text("9 min").tag(540.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 90)
                    .help("How long a prompt waits for the notch before the terminal takes over")
                }
            }
        }
    }

    // MARK: - Helpers

    private var inboxStatus: String {
        switch (inbox.notificationsReadable, inbox.messagesReadable) {
        case (true, true): return "Reading notifications and texts"
        case (true, false): return "Reading notifications only"
        case (false, true): return "Reading texts only"
        case (false, false): return "Needs Full Disk Access"
        }
    }

    private func setCity() {
        guard cityDraft.nonEmpty != nil else { return }
        cityNote = "Looking it up…"
        weather.setCity(cityDraft) { problem in
            cityNote = problem
            if problem == nil { cityDraft = "" }
        }
    }

    /// Keep the island open while a city is half-typed, even if the pointer drifts off.
    private func updateCityLock() {
        state?.setLock("settings-city", cityFocused && !cityDraft.isEmpty)
    }

    /// Two equal columns side by side, so a category fits the short island
    /// without scrolling.
    /// Status, one button (Check, or Update when a newer build is waiting) and
    /// the daily-check switch, in one line.
    private var updatesRow: some View {
        HStack(spacing: 8) {
            sectionTitle("Updates")
            Text(updater.status)
                .font(.system(size: TextSize.caption))
                .foregroundStyle(updater.available != nil ? Theme.success : Theme.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(updater.status)
            if updater.available != nil {
                PillButton(title: "Update", symbol: "arrow.down.circle", tint: Theme.success.opacity(0.35)) { updater.install() }
                    .disabled(updater.busy)
                    .help("Download the newest build, check it's signed like this one, swap it in and relaunch")
            } else {
                PillButton(title: "Check", symbol: "arrow.clockwise") { updater.check() }
                    .disabled(updater.busy)
                    .help("Ask GitHub now whether a newer build is out")
            }
            toggle("Daily", $prefs.autoUpdateCheck)
                .fixedSize()
                .help("Check for a newer build once a day")
        }
    }

    private func columns<Left: View, Right: View>(@ViewBuilder _ left: () -> Left, @ViewBuilder right: () -> Right) -> some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) { left() }
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) { right() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle(title)
            content()
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: TextSize.caption, weight: .bold))
            .foregroundStyle(Theme.tertiary)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: TextSize.label)).foregroundStyle(Color.white.opacity(0.85))
    }

    /// On/off for one tab in the floating bar, keeping the bar's order.
    private func tabBinding(_ tab: NotchTab) -> Binding<Bool> {
        Binding(
            get: { prefs.tabBarTabs.contains(tab.rawValue) },
            set: { on in
                var chosen = Set(prefs.tabBarTabs)
                if on { chosen.insert(tab.rawValue) } else { chosen.remove(tab.rawValue) }
                prefs.tabBarTabs = NotchTab.allCases.map { $0.rawValue }.filter { chosen.contains($0) }
            }
        )
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) { label(title) }
            .toggleStyle(IslandToggleStyle())
    }

    private func visibility(of calendarID: String) -> Binding<Bool> {
        Binding(
            get: { !prefs.hiddenCalendarIDs.contains(calendarID) },
            set: { visible in
                var hidden = prefs.hiddenCalendarIDs.filter { $0 != calendarID }
                if !visible { hidden.append(calendarID) }
                prefs.hiddenCalendarIDs = hidden
            }
        )
    }

    private func hookRow(_ target: HookInstaller.Target, installed: Binding<Bool>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: installed.wrappedValue ? "checkmark.circle.fill" : "circle")
                .font(.system(size: TextSize.label))
                .foregroundStyle(installed.wrappedValue ? Theme.success : Theme.tertiary)
            label("\(target.displayName) hooks")
            Spacer(minLength: 4)
            PillButton(title: installed.wrappedValue ? "Remove" : "Install") {
                do {
                    if installed.wrappedValue {
                        try HookInstaller.uninstall(target)
                        hookNote = "Removed from \(target.configURL.lastPathComponent)."
                    } else {
                        try HookInstaller.install(target)
                        hookNote = target == .claude
                            ? "Added to ~/.claude/settings.json. New Claude Code sessions report here."
                            : "Added to ~/.codex/hooks.json. Codex asks you to review new hooks the next time it starts."
                    }
                } catch {
                    hookNote = error.localizedDescription
                }
                installed.wrappedValue = HookInstaller.isInstalled(target)
            }
        }
    }
}
