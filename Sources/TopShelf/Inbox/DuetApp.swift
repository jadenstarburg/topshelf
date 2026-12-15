import AppKit

/// Claude Duet has no way for another app to send it a message (no API, URL
/// scheme, Shortcuts or AppleScript), so TopShelf does two things instead:
/// it shows Duet's notifications like any other app's, and it gets you to
/// Duet in one click.
enum DuetApp {
    static let webURL = URL(string: "https://claude.ai/duet")!

    /// Where the Duet app is installed, if it is.
    static let appURL: URL? = {
        let fileManager = FileManager.default
        let candidates = [
            "/Applications/Claude Duet.app",
            Paths.home.appendingPathComponent("Applications/Claude Duet.app").path,
        ]
        return candidates.first(where: { fileManager.fileExists(atPath: $0) }).map { URL(fileURLWithPath: $0) }
    }()

    static let bundleID: String? = appURL.flatMap { Bundle(url: $0)?.bundleIdentifier }

    static let icon: NSImage? = appURL.map { NSWorkspace.shared.icon(forFile: $0.path) }

    static var isInstalled: Bool { appURL != nil }

    /// Brings the Duet app forward, or opens Duet on the web if the app isn't installed.
    static func open() {
        if let appURL {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(webURL)
        }
    }

    /// Whether a notification came from Duet.
    static func isDuet(_ appID: String) -> Bool {
        if let bundleID, appID.lowercased() == bundleID.lowercased() { return true }
        return appID.lowercased().contains("duet")
    }
}
