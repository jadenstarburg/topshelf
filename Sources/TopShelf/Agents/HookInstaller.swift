import Foundation

/// Adds and removes TopShelf's entries in the agents' hook configuration:
///   Claude Code: ~/.claude/settings.json   ("hooks" key)
///   Codex CLI:   ~/.codex/hooks.json       ({"hooks": {...}})
/// Both use the same shape: hooks -> EventName -> [ { hooks: [ {type, command, ...} ] } ].
/// Only entries whose command mentions `topshelf-hook` are ever touched: other
/// hooks stay, including ones sharing a group with ours. A file whose "hooks"
/// isn't shaped as expected is left alone with an error. The file is rewritten
/// only when something actually changed, through a symlink if it is one, with
/// its permissions kept and the previous version saved beside it.
///
/// One thing can't be kept: the file's own key order and spacing. Reading JSON
/// loses them, so the file is written back with keys in alphabetical order.
enum HookInstaller {
    enum Target: String {
        case claude, codex

        var displayName: String { self == .claude ? "Claude Code" : "Codex" }

        var configURL: URL {
            switch self {
            case .claude: return Paths.home.appendingPathComponent(".claude/settings.json")
            case .codex: return Paths.home.appendingPathComponent(".codex/hooks.json")
            }
        }

        var events: [String] {
            switch self {
            case .claude:
                return ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Notification", "Stop"]
            case .codex:
                return ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop"]
            }
        }
    }

    static let marker = "topshelf-hook"

    struct InstallError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: - Helper binary

    /// Copies the hook helper out of the app bundle to a stable path, so the
    /// hook config keeps working even if the app is moved.
    static func installHelperBinary() {
        let fileManager = FileManager.default
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/topshelf-hook")
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("topshelf-hook")
        guard let source = [bundled, sibling].compactMap({ $0 }).first(where: { fileManager.isExecutableFile(atPath: $0.path) }) else {
            return
        }
        try? fileManager.createDirectory(at: Paths.binDir, withIntermediateDirectories: true)
        let temporary = Paths.binDir.appendingPathComponent("topshelf-hook.new")
        try? fileManager.removeItem(at: temporary)
        do {
            try fileManager.copyItem(at: source, to: temporary)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
            // rename() swaps the file atomically, so a hook that is running right now is unaffected.
            if rename(temporary.path, Paths.hookBinary.path) != 0 {
                try? fileManager.removeItem(at: temporary)
            }
        } catch {
            try? fileManager.removeItem(at: temporary)
        }
    }

    // MARK: - Config editing

    private static func command(for target: Target) -> String {
        let path = Paths.hookBinary.path.replacingOccurrences(of: "'", with: "'\\''")
        // `|| true` keeps the agent quiet if the helper is ever missing.
        return "'\(path)' \(target.rawValue) 2>/dev/null || true"
    }

    private static func group(for event: String, target: Target) -> [String: Any] {
        var hook: [String: Any] = ["type": "command", "command": command(for: target)]
        switch event {
        case "PermissionRequest":
            // Blocks while the notch shows Allow / Deny.
            hook["timeout"] = 600
        case "SessionEnd":
            hook["timeout"] = 5
        default:
            // Status updates must never slow the agent down.
            hook["async"] = true
            hook["timeout"] = 10
        }
        return ["hooks": [hook]]
    }

    /// One entry inside a group's "hooks" list.
    private static func isOurHook(_ hook: Any) -> Bool {
        ((hook as? [String: Any])?["command"] as? String)?.contains(marker) ?? false
    }

    private static func isOurs(_ group: Any) -> Bool {
        guard let group = group as? [String: Any], let hooks = group["hooks"] as? [Any] else { return false }
        return hooks.contains(where: isOurHook)
    }

    /// The "hooks" section, or an error if it (or one of the events TopShelf adds
    /// to) is there but isn't shaped the way both agents document. Better to
    /// refuse than to replace something unknown.
    private static func hooksSection(of root: [String: Any], target: Target) throws -> [String: Any] {
        guard let value = root["hooks"] else { return [:] }
        guard let hooks = value as? [String: Any],
              !target.events.contains(where: { hooks[$0] != nil && !(hooks[$0] is [Any]) }) else {
            throw InstallError(message: "The hooks in \(target.configURL.lastPathComponent) aren't laid out the way TopShelf expects, so it was left untouched.")
        }
        return hooks
    }

    private static func readConfig(_ target: Target) throws -> [String: Any] {
        let url = target.configURL
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.isEmpty { return [:] }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw InstallError(message: "\(url.lastPathComponent) isn't valid JSON, so it was left untouched.")
        }
        return root
    }

    private static func writeConfig(_ root: [String: Any], replacing original: [String: Any], target: Target) throws {
        // Nothing to change: leave the file exactly as it is.
        if NSDictionary(dictionary: root).isEqual(to: original) { return }
        let named = target.configURL
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: named.deletingLastPathComponent(), withIntermediateDirectories: true)
        // If the settings file is a link into a dotfiles folder, write to the
        // real file. Writing to the link itself would replace it with a plain file.
        let url = named.resolvingSymlinksInPath()
        let existed = fileManager.fileExists(atPath: url.path)
        let permissions = (try? fileManager.attributesOfItem(atPath: url.path))?[.posixPermissions]
        if existed {
            // One pristine copy of whatever was there before TopShelf first edited it...
            let first = named.appendingPathExtension("topshelf-backup")
            if !fileManager.fileExists(atPath: first.path) {
                try? fileManager.copyItem(at: url, to: first)
            }
            // ...and one of the version just before this edit, replaced each time.
            let previous = named.appendingPathExtension("topshelf-previous")
            try? fileManager.removeItem(at: previous)
            try? fileManager.copyItem(at: url, to: previous)
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
        // An atomic write makes a new file; give it the old one's permissions back.
        if let permissions {
            try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
    }

    static func isInstalled(_ target: Target) -> Bool {
        guard let root = try? readConfig(target), let hooks = root["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { groups in
            (groups as? [Any])?.contains(where: isOurs) ?? false
        }
    }

    static func install(_ target: Target) throws {
        installHelperBinary()
        let original = try readConfig(target)
        var root = original
        var hooks = strippingOurs(from: try hooksSection(of: root, target: target))
        for event in target.events {
            var groups = (hooks[event] as? [Any]) ?? []
            groups.append(group(for: event, target: target))
            hooks[event] = groups
        }
        root["hooks"] = hooks
        try writeConfig(root, replacing: original, target: target)
    }

    static func uninstall(_ target: Target) throws {
        let original = try readConfig(target)
        var root = original
        // Removing is always allowed: anything that isn't ours passes through as it is.
        guard let existing = root["hooks"] as? [String: Any] else { return }
        let hooks = strippingOurs(from: existing)
        if hooks.isEmpty, target == .claude {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }
        try writeConfig(root, replacing: original, target: target)
    }

    private static func strippingOurs(from hooks: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (event, value) in hooks {
            guard let groups = value as? [Any] else {
                result[event] = value
                continue
            }
            // Take our entry out of each group. A group that held only ours goes
            // with it; one that also holds someone else's hook stays, minus ours.
            let kept: [Any] = groups.compactMap { group in
                guard isOurs(group), var dictionary = group as? [String: Any],
                      let entries = dictionary["hooks"] as? [Any] else { return group }
                let others = entries.filter { !isOurHook($0) }
                if others.isEmpty { return nil }
                dictionary["hooks"] = others
                return dictionary
            }
            if !kept.isEmpty { result[event] = kept }
        }
        return result
    }
}
