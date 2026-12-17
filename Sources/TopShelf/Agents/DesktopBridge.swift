import AppKit
import ApplicationServices

/// Replies to a Claude Code session running in the Claude desktop app's Code
/// tab. Those sessions have no terminal to type into, so TopShelf finds the
/// message box in Claude's window through Accessibility, pastes the reply
/// and presses Return. Without the Accessibility permission, or when the
/// window isn't showing that session, the reply goes on the clipboard instead.
///
/// Undocumented: this depends on how Claude's window looks to Accessibility,
/// which can change with any Claude update. `TopShelf --ax-dump-claude`
/// writes what TopShelf sees to ~/.topshelf/claude-ax.txt for fixing it.
enum DesktopBridge {
    static let bundleID = "com.anthropic.claudefordesktop"

    static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends you to Privacy & Security > Accessibility.
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func send(_ text: String, to session: AgentSession, others: Int, completion: @escaping (ReplyResult) -> Void) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            completion(.failed("Nothing to send"))
            return
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            completion(.failed("Claude isn't running"))
            return
        }
        guard trusted else {
            requestAccess()
            copyAndShow(message, app: app, completion: completion,
                        note: "Copied. To have replies typed into Claude for you, allow TopShelf in Accessibility.")
            return
        }
        app.activate()
        let pid = app.processIdentifier
        let needles = [session.name, URL(fileURLWithPath: session.cwd).lastPathComponent]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 3 }
        // Reading Claude's window can take a moment; not on the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let found = findInput(pid: pid, needles: needles)
            DispatchQueue.main.async {
                // With one Claude Code session in the app there's no doubt which
                // one is showing. With several, the window must name this one.
                guard let input = found.input, found.matched || others == 0 else {
                    copyAndShow(message, app: app, completion: completion,
                                note: "Copied. Open \(session.title) in Claude and press ⌘V.")
                    return
                }
                paste(message, into: input, pid: pid, completion: completion)
            }
        }
    }

    // MARK: - Typing

    private static func paste(_ message: String, into input: AXUIElement, pid: pid_t, completion: @escaping (ReplyResult) -> Void) {
        AXUIElementSetAttributeValue(input, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(message, forType: .string)
        // Clipboard managers (and TopShelf's own history) skip transient items.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            press(9, flags: .maskCommand, pid: pid) // ⌘V
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                press(36, flags: [], pid: pid) // Return
                // Put back whatever you had copied.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    restore(saved, to: pasteboard)
                    completion(.sent)
                }
            }
        }
    }

    private static func press(_ key: CGKeyCode, flags: CGEventFlags, pid: pid_t) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            event.flags = flags
            event.postToPid(pid)
        }
    }

    private static func copyAndShow(_ message: String, app: NSRunningApplication, completion: @escaping (ReplyResult) -> Void, note: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message, forType: .string)
        app.activate()
        completion(.clipboard(note))
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { types[type] = data }
            }
            return types
        }
    }

    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        guard !saved.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(saved.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        })
    }

    // MARK: - Reading Claude's window

    private struct Found {
        var input: AXUIElement?
        var matched = false
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private static func window(of app: AXUIElement) -> AXUIElement? {
        // Claude is built on Electron, which only builds its accessibility
        // tree once something asks for it.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetMessagingTimeout(app, 1.0)
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let value = attribute(app, name), CFGetTypeID(value) == AXUIElementGetTypeID() {
                return (value as! AXUIElement)
            }
        }
        return nil
    }

    /// Walks Claude's front window: the lowest editable text area on screen is
    /// the message box, and `matched` says whether the window names the session.
    private static func findInput(pid: pid_t, needles: [String]) -> Found {
        let app = AXUIElementCreateApplication(pid)
        guard let window = window(of: app) else { return Found() }
        var found = Found()
        let lowered = needles.map { $0.lowercased() }
        func names(_ text: String?) -> Bool {
            guard let text = text?.lowercased(), !text.isEmpty else { return false }
            return lowered.contains { text.contains($0) }
        }
        found.matched = names(string(window, kAXTitleAttribute))

        var lowestY = -CGFloat.greatestFiniteMagnitude
        var queue = [window]
        var visited = 0
        while !queue.isEmpty, visited < 6000 {
            let element = queue.removeFirst()
            visited += 1
            let role = string(element, kAXRoleAttribute) ?? ""
            if role == kAXTextAreaRole as String || (role == kAXTextFieldRole as String && string(element, kAXSubroleAttribute) != "AXSearchField") {
                var point = CGPoint.zero
                if let value = attribute(element, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
                    AXValueGetValue(value as! AXValue, .cgPoint, &point)
                }
                if point.y >= lowestY {
                    lowestY = point.y
                    found.input = element
                }
                continue // its children are just its text
            }
            if !found.matched, role == kAXStaticTextRole as String || role == kAXHeadingRole as String {
                found.matched = names(string(element, kAXValueAttribute)) || names(string(element, kAXTitleAttribute))
            }
            if let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children)
            }
        }
        return found
    }

    // MARK: - Diagnostics

    /// `TopShelf --ax-dump-claude`: writes Claude's front window as TopShelf's
    /// Accessibility sees it, for fixing `findInput` after a Claude update.
    static func dump() {
        let out = Paths.supportDir.appendingPathComponent("claude-ax.txt")
        var lines = ["trusted: \(trusted)"]
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let window = window(of: AXUIElementCreateApplication(app.processIdentifier)) {
            Thread.sleep(forTimeInterval: 0.5)
            var stack: [(AXUIElement, Int)] = [(window, 0)]
            var count = 0
            while let (element, depth) = stack.popLast(), count < 4000 {
                count += 1
                let role = string(element, kAXRoleAttribute) ?? "?"
                let subrole = string(element, kAXSubroleAttribute).map { "/" + $0 } ?? ""
                let text = [string(element, kAXTitleAttribute), string(element, kAXValueAttribute), string(element, kAXDescriptionAttribute)]
                    .compactMap { $0?.replacingOccurrences(of: "\n", with: " ") }
                    .filter { !$0.isEmpty }
                    .map { String($0.prefix(60)) }
                    .joined(separator: " | ")
                var point = CGPoint.zero
                if let value = attribute(element, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
                    AXValueGetValue(value as! AXValue, .cgPoint, &point)
                }
                lines.append(String(repeating: "  ", count: depth) + "\(role)\(subrole) @\(Int(point.y)) \(text)")
                let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
                for child in children.reversed() { stack.append((child, depth + 1)) }
            }
        } else {
            lines.append("No Claude window")
        }
        try? FileManager.default.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
    }
}

/// Adds or removes the ask-in-notch tool in Claude Desktop's MCP config.
enum ChatToolInstaller {
    static let serverName = "topshelf"
    static let configURL = Paths.home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")

    static var isInstalled: Bool {
        guard let servers = readConfig()["mcpServers"] as? [String: Any] else { return false }
        return servers[serverName] != nil
    }

    private static func readConfig() -> [String: Any] {
        guard let data = try? Data(contentsOf: configURL),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return object
    }

    private static func write(_ config: [String: Any]) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep the first copy we ever touched, in case anything goes wrong.
        let backup = configURL.appendingPathExtension("topshelf-backup")
        if fileManager.fileExists(atPath: configURL.path), !fileManager.fileExists(atPath: backup.path) {
            try? fileManager.copyItem(at: configURL, to: backup)
        }
        let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: configURL, options: .atomic)
    }

    static func install() throws {
        HookInstaller.installHelperBinary()
        var config = readConfig()
        if fileExistsButUnreadable { throw NSError(domain: "TopShelf", code: 1, userInfo: [NSLocalizedDescriptionKey: "Claude's config file couldn't be read, so it was left alone."]) }
        var servers = config["mcpServers"] as? [String: Any] ?? [:]
        servers[serverName] = ["command": Paths.hookBinary.path, "args": ["mcp"]]
        config["mcpServers"] = servers
        try write(config)
    }

    static func uninstall() throws {
        var config = readConfig()
        guard var servers = config["mcpServers"] as? [String: Any] else { return }
        servers.removeValue(forKey: serverName)
        config["mcpServers"] = servers
        try write(config)
    }

    /// A config that exists but isn't valid JSON must not be overwritten.
    private static var fileExistsButUnreadable: Bool {
        guard let data = try? Data(contentsOf: configURL), !data.isEmpty else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) == nil
    }
}
