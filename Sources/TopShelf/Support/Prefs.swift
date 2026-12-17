import Combine
import Foundation

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let supportDir = home.appendingPathComponent(".topshelf", isDirectory: true)
    static let binDir = supportDir.appendingPathComponent("bin", isDirectory: true)
    static let hookBinary = binDir.appendingPathComponent("topshelf-hook")
    static let socket = supportDir.appendingPathComponent("hook.sock")
    static let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        ?? home.appendingPathComponent("Downloads", isDirectory: true)
}

/// User-tunable settings, persisted in UserDefaults. Add a property here, give it
/// a default in `init`, and it is available everywhere via `Prefs.shared`.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let defaults = UserDefaults.standard

    /// Seconds the pointer must rest on the notch before it opens. Quick passes on the
    /// way to the menu bar are ignored (Notch/HoverIntent.swift); 0 = instant, no check.
    @Published var hoverDelay: Double { didSet { defaults.set(hoverDelay, forKey: "hoverDelay") } }
    /// Seconds the open island waits after the pointer leaves before closing.
    @Published var closeDelay: Double { didSet { defaults.set(closeDelay, forKey: "closeDelay") } }
    /// Keep the open island open until you close it (the X in the tab bar, or
    /// a swipe up), however far the pointer wanders.
    @Published var stayOpen: Bool { didSet { defaults.set(stayOpen, forKey: "stayOpen") } }
    /// Home pages that don't need the whole island get a narrower (and, if
    /// every widget is Short, shorter) one.
    @Published var fitIslandToPage: Bool { didSet { defaults.set(fitIslandToPage, forKey: "fitIslandToPage") } }
    /// How wide the month grid is in a Wide Calendar & Reminders widget, in points.
    /// Dragged with the handle between the month and the list; shared by every such widget.
    @Published var agendaGridWidth: Double { didSet { defaults.set(agendaGridWidth, forKey: "agendaGridWidth") } }
    @Published var hapticOnOpen: Bool { didSet { defaults.set(hapticOnOpen, forKey: "hapticOnOpen") } }
    /// Hold permission prompts so they can be answered from the notch.
    @Published var approveFromNotch: Bool { didSet { defaults.set(approveFromNotch, forKey: "approveFromNotch") } }
    /// How long a permission prompt waits for the notch before falling back to the terminal.
    @Published var permissionHoldSeconds: Double { didSet { defaults.set(permissionHoldSeconds, forKey: "permissionHoldSeconds") } }
    /// Agent status outside the Agents tab: the notch's ears, the Home strip,
    /// the tab-bar dot and popping open. Off by default: the owner works with
    /// agents all day and checks the Agents tab when they choose to.
    @Published var agentAlerts: Bool { didSet { defaults.set(agentAlerts, forKey: "agentAlerts") } }
    /// A peek under the notch when an agent finishes its turn.
    @Published var agentFinishToasts: Bool { didSet { defaults.set(agentFinishToasts, forKey: "agentFinishToasts") } }
    @Published var autoOpenOnAttention: Bool { didSet { defaults.set(autoOpenOnAttention, forKey: "autoOpenOnAttention") } }
    /// Poll `claude agents --json` to find sessions that started before hooks were installed.
    @Published var discoverClaudeSessions: Bool { didSet { defaults.set(discoverClaudeSessions, forKey: "discoverClaudeSessions") } }
    /// Tabs shown in the floating tab bar, by name (see NotchTab). Settings is
    /// always shown so you can get back here.
    @Published var tabBarTabs: [String] { didSet { defaults.set(tabBarTabs, forKey: "tabBarTabs") } }
    @Published var hiddenCalendarIDs: [String] { didSet { defaults.set(hiddenCalendarIDs, forKey: "hiddenCalendarIDs") } }
    /// Flash new notifications and texts in the notch as they arrive.
    @Published var showToasts: Bool { didSet { defaults.set(showToasts, forKey: "showToasts") } }
    /// The Inbox tab lists only unread texts and email (the switch at the top of
    /// its list flips this too).
    @Published var inboxUnreadOnly: Bool { didSet { defaults.set(inboxUnreadOnly, forKey: "inboxUnreadOnly") } }
    /// The Settings category last looked at (a `SettingsCategory` raw value), so
    /// Settings reopens where you left it.
    @Published var settingsCategory: String { didSet { defaults.set(settingsCategory, forKey: "settingsCategory") } }
    /// Two-finger swipes on the notch: down opens, up closes, sideways dismisses a peek.
    /// The tab the island opens on (a NotchTab raw value). Reaching for a toast
    /// still goes to what the toast was about.
    @Published var openTab: String { didSet { defaults.set(openTab, forKey: "openTab") } }
    @Published var trackpadGestures: Bool { didSet { defaults.set(trackpadGestures, forKey: "trackpadGestures") } }
    /// Keep the last 20 things you copied (in memory only) for the Clipboard widget.
    @Published var clipboardHistory: Bool { didSet { defaults.set(clipboardHistory, forKey: "clipboardHistory") } }
    /// Hours before a Shelf item leaves on its own; 0 keeps items until you remove them.
    @Published var shelfExpiryHours: Int { didSet { defaults.set(shelfExpiryHours, forKey: "shelfExpiryHours") } }
    /// A level bar under the notch when you change the volume or screen brightness.
    @Published var levelPeeks: Bool { didSet { defaults.set(levelPeeks, forKey: "levelPeeks") } }
    /// Peek with a Join button five minutes before a meeting that has a video link.
    @Published var meetingPeeks: Bool { didSet { defaults.set(meetingPeeks, forKey: "meetingPeeks") } }
    /// Peek when the charger is plugged in or out, and when the battery runs low.
    @Published var powerAlerts: Bool { didSet { defaults.set(powerAlerts, forKey: "powerAlerts") } }
    /// Peek out under the notch with each new song.
    @Published var peekOnTrackChange: Bool { didSet { defaults.set(peekOnTrackChange, forKey: "peekOnTrackChange") } }
    /// Bundle ids whose notifications never flash in the notch (they still list in the Inbox).
    @Published var mutedApps: [String] { didSet { defaults.set(mutedApps, forKey: "mutedApps") } }
    /// Points added to the notch height macOS reports. The physical notch is a
    /// touch taller than the reported value, so the default covers the difference.
    @Published var notchHeightAdjustment: Double { didSet { defaults.set(notchHeightAdjustment, forKey: "notchHeightAdjustment") } }
    /// Which display the island lives on: "notch" (the built-in one, or the
    /// main display when the lid is shut), "pointer" (whichever display the
    /// pointer is on) or "active" (the display with the focused window).
    @Published var showOn: String { didSet { defaults.set(showOn, forKey: "showOn") } }
    /// How far down the screen the open island may reach (0.25 = a quarter).
    @Published var maxHeightFraction: Double { didSet { defaults.set(maxHeightFraction, forKey: "maxHeightFraction") } }
    /// Look for a newer TopShelf on GitHub once a day (see Updater).
    @Published var autoUpdateCheck: Bool { didSet { defaults.set(autoUpdateCheck, forKey: "autoUpdateCheck") } }
    /// Weather location (set from Settings by typing a city) and units.
    @Published var weatherCity: String { didSet { defaults.set(weatherCity, forKey: "weatherCity") } }
    @Published var weatherLatitude: Double { didSet { defaults.set(weatherLatitude, forKey: "weatherLatitude") } }
    @Published var weatherLongitude: Double { didSet { defaults.set(weatherLongitude, forKey: "weatherLongitude") } }
    @Published var weatherCelsius: Bool { didSet { defaults.set(weatherCelsius, forKey: "weatherCelsius") } }

    private init() {
        let store = UserDefaults.standard
        store.register(defaults: [
            "hoverDelay": 0.08,
            "closeDelay": 0.12,
            "stayOpen": false,
            "fitIslandToPage": true,
            "hapticOnOpen": true,
            "autoUpdateCheck": true,
            "agendaGridWidth": 178.0,
            "approveFromNotch": true,
            "permissionHoldSeconds": 300.0,
            "autoOpenOnAttention": true,
            "agentAlerts": false,
            "agentFinishToasts": true,
            "discoverClaudeSessions": true,
            "maxHeightFraction": 0.25,
            "notchHeightAdjustment": 2.0,
            "showOn": "notch",
            "showToasts": true,
            "inboxUnreadOnly": true,
            "settingsCategory": "general",
            "peekOnTrackChange": true,
            "powerAlerts": true,
            "meetingPeeks": true,
            "levelPeeks": true,
            "shelfExpiryHours": 24,
            "clipboardHistory": true,
            "trackpadGestures": true,
            "openTab": "home",
            // No default place: each person types their own city in Settings.
            "weatherCity": "",
            "weatherLatitude": 0.0,
            "weatherLongitude": 0.0,
            "weatherCelsius": false,
        ])
        hoverDelay = store.double(forKey: "hoverDelay")
        closeDelay = store.double(forKey: "closeDelay")
        stayOpen = store.bool(forKey: "stayOpen")
        fitIslandToPage = store.bool(forKey: "fitIslandToPage")
        hapticOnOpen = store.bool(forKey: "hapticOnOpen")
        autoUpdateCheck = store.bool(forKey: "autoUpdateCheck")
        agendaGridWidth = store.double(forKey: "agendaGridWidth")
        approveFromNotch = store.bool(forKey: "approveFromNotch")
        permissionHoldSeconds = store.double(forKey: "permissionHoldSeconds")
        autoOpenOnAttention = store.bool(forKey: "autoOpenOnAttention")
        agentAlerts = store.bool(forKey: "agentAlerts")
        agentFinishToasts = store.bool(forKey: "agentFinishToasts")
        discoverClaudeSessions = store.bool(forKey: "discoverClaudeSessions")
        hiddenCalendarIDs = store.stringArray(forKey: "hiddenCalendarIDs") ?? []
        tabBarTabs = store.stringArray(forKey: "tabBarTabs") ?? NotchTab.allCases.map { $0.rawValue }
        maxHeightFraction = store.double(forKey: "maxHeightFraction")
        notchHeightAdjustment = store.double(forKey: "notchHeightAdjustment")
        showOn = store.string(forKey: "showOn") ?? "notch"
        showToasts = store.bool(forKey: "showToasts")
        inboxUnreadOnly = store.bool(forKey: "inboxUnreadOnly")
        settingsCategory = store.string(forKey: "settingsCategory") ?? "general"
        peekOnTrackChange = store.bool(forKey: "peekOnTrackChange")
        powerAlerts = store.bool(forKey: "powerAlerts")
        meetingPeeks = store.bool(forKey: "meetingPeeks")
        levelPeeks = store.bool(forKey: "levelPeeks")
        shelfExpiryHours = store.integer(forKey: "shelfExpiryHours")
        clipboardHistory = store.bool(forKey: "clipboardHistory")
        trackpadGestures = store.bool(forKey: "trackpadGestures")
        openTab = store.string(forKey: "openTab") ?? "home"
        mutedApps = store.stringArray(forKey: "mutedApps") ?? []
        weatherCity = store.string(forKey: "weatherCity") ?? ""
        weatherLatitude = store.double(forKey: "weatherLatitude")
        weatherLongitude = store.double(forKey: "weatherLongitude")
        weatherCelsius = store.bool(forKey: "weatherCelsius")
    }
}
