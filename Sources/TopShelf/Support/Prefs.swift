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

    /// Seconds the pointer must rest on the notch before it opens (0 = instant).
    @Published var hoverDelay: Double { didSet { defaults.set(hoverDelay, forKey: "hoverDelay") } }
    @Published var hapticOnOpen: Bool { didSet { defaults.set(hapticOnOpen, forKey: "hapticOnOpen") } }
    /// Hold permission prompts so they can be answered from the notch.
    @Published var approveFromNotch: Bool { didSet { defaults.set(approveFromNotch, forKey: "approveFromNotch") } }
    /// How long a permission prompt waits for the notch before falling back to the terminal.
    @Published var permissionHoldSeconds: Double { didSet { defaults.set(permissionHoldSeconds, forKey: "permissionHoldSeconds") } }
    @Published var autoOpenOnAttention: Bool { didSet { defaults.set(autoOpenOnAttention, forKey: "autoOpenOnAttention") } }
    /// Poll `claude agents --json` to find sessions that started before hooks were installed.
    @Published var discoverClaudeSessions: Bool { didSet { defaults.set(discoverClaudeSessions, forKey: "discoverClaudeSessions") } }
    @Published var saveNextToOriginal: Bool { didSet { defaults.set(saveNextToOriginal, forKey: "saveNextToOriginal") } }
    @Published var hiddenCalendarIDs: [String] { didSet { defaults.set(hiddenCalendarIDs, forKey: "hiddenCalendarIDs") } }

    private init() {
        let store = UserDefaults.standard
        store.register(defaults: [
            "hoverDelay": 0.0,
            "hapticOnOpen": true,
            "approveFromNotch": true,
            "permissionHoldSeconds": 300.0,
            "autoOpenOnAttention": true,
            "discoverClaudeSessions": true,
            "saveNextToOriginal": true,
        ])
        hoverDelay = store.double(forKey: "hoverDelay")
        hapticOnOpen = store.bool(forKey: "hapticOnOpen")
        approveFromNotch = store.bool(forKey: "approveFromNotch")
        permissionHoldSeconds = store.double(forKey: "permissionHoldSeconds")
        autoOpenOnAttention = store.bool(forKey: "autoOpenOnAttention")
        discoverClaudeSessions = store.bool(forKey: "discoverClaudeSessions")
        saveNextToOriginal = store.bool(forKey: "saveNextToOriginal")
        hiddenCalendarIDs = store.stringArray(forKey: "hiddenCalendarIDs") ?? []
    }
}
