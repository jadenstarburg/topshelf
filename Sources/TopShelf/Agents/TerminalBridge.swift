import AppKit
import Foundation

enum ReplyResult {
    /// Typed into the agent's terminal and submitted.
    case sent
    /// Couldn't type it for you; the text is on the clipboard and the terminal was brought forward.
    case clipboard(String)
    case failed(String)
}

/// Types text into the terminal an agent is running in, and brings that terminal forward.
///
/// There is no official API for pushing a message into a running interactive
/// session, so this drives the terminal instead:
///   tmux         -> `tmux send-keys`        (works with any terminal app)
///   iTerm2       -> AppleScript `write text`
///   Terminal.app -> AppleScript `do script ... in tab`
///   anything else (Ghostty, Warp, VS Code, ...) -> clipboard + focus
enum TerminalBridge {
    private static let tmuxCandidates = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"]

    private static let bundleIDs = [
        "Apple_Terminal": "com.apple.Terminal",
        "iTerm.app": "com.googlecode.iterm2",
        "ghostty": "com.mitchellh.ghostty",
        "WarpTerminal": "dev.warp.Warp-Stable",
        "vscode": "com.microsoft.VSCode",
        "WezTerm": "com.github.wez.wezterm",
        "kitty": "net.kovidgoyal.kitty",
        "Hyper": "co.zeit.hyper",
    ]

    static func send(_ text: String, to session: AgentSession, completion: @escaping (ReplyResult) -> Void) {
        // Terminals submit on newline, so a multi-line reply is sent as one line.
        let message = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard !message.isEmpty else {
            completion(.failed("Nothing to send"))
            return
        }

        if let pane = session.tmuxPane, let tmux = tmuxCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let socketPath = session.tmux?.split(separator: ",").first.map(String.init)
            let prefix: [String] = socketPath.map { ["-S", $0] } ?? []
            Shell.run(tmux, prefix + ["send-keys", "-t", pane, "-l", "--", message]) { typed in
                guard typed.ok else {
                    fallback(message, session: session, reason: typed.stderr.firstLine, completion: completion)
                    return
                }
                // Enter goes separately so the agent's input box sees typing, then a submit.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    Shell.run(tmux, prefix + ["send-keys", "-t", pane, "Enter"]) { _ in completion(.sent) }
                }
            }
            return
        }

        guard let tty = session.tty else {
            fallback(message, session: session, reason: nil, completion: completion)
            return
        }

        switch session.termProgram {
        case "iTerm.app":
            let script = """
            on run argv
                set targetTTY to item 1 of argv
                set msg to item 2 of argv
                tell application "iTerm2"
                    repeat with w in windows
                        repeat with t in tabs of w
                            repeat with s in sessions of t
                                if (tty of s) is targetTTY then
                                    tell s to write text msg newline false
                                    delay 0.15
                                    tell s to write text ""
                                    return "ok"
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return "notfound"
            end run
            """
            runScript(script, [tty, message], message: message, session: session, completion: completion)
        case "Apple_Terminal":
            let script = """
            on run argv
                set targetTTY to item 1 of argv
                set msg to item 2 of argv
                tell application "Terminal"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if (tty of t) is targetTTY then
                                do script msg in t
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end tell
                return "notfound"
            end run
            """
            runScript(script, [tty, message], message: message, session: session, completion: completion)
        default:
            fallback(message, session: session, reason: nil, completion: completion)
        }
    }

    private static func runScript(_ script: String, _ arguments: [String], message: String, session: AgentSession, completion: @escaping (ReplyResult) -> Void) {
        Shell.appleScript(script, arguments: arguments) { result in
            if result.ok, result.stdout.contains("ok") {
                completion(.sent)
            } else {
                let reason = result.ok ? "Couldn't find the terminal tab" : result.stderr.firstLine
                fallback(message, session: session, reason: reason, completion: completion)
            }
        }
    }

    private static func fallback(_ message: String, session: AgentSession, reason: String?, completion: @escaping (ReplyResult) -> Void) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message, forType: .string)
        focus(session)
        completion(.clipboard(reason?.nonEmpty ?? "Copied. Press ⌘V in the terminal."))
    }

    /// Brings the agent's terminal (and, where possible, its exact tab) to the front.
    static func focus(_ session: AgentSession) {
        if let tty = session.tty {
            if session.termProgram == "iTerm.app" {
                let script = """
                on run argv
                    set targetTTY to item 1 of argv
                    tell application "iTerm2"
                        repeat with w in windows
                            repeat with t in tabs of w
                                repeat with s in sessions of t
                                    if (tty of s) is targetTTY then
                                        select w
                                        tell t to select
                                        tell s to select
                                        activate
                                        return "ok"
                                    end if
                                end repeat
                            end repeat
                        end repeat
                        activate
                    end tell
                end run
                """
                Shell.appleScript(script, arguments: [tty])
                return
            }
            if session.termProgram == "Apple_Terminal" {
                let script = """
                on run argv
                    set targetTTY to item 1 of argv
                    tell application "Terminal"
                        repeat with w in windows
                            repeat with t in tabs of w
                                if (tty of t) is targetTTY then
                                    set selected of t to true
                                    set frontmost of w to true
                                    activate
                                    return "ok"
                                end if
                            end repeat
                        end repeat
                        activate
                    end tell
                end run
                """
                Shell.appleScript(script, arguments: [tty])
                return
            }
        }
        guard let bundleID = session.bundleID ?? session.termProgram.flatMap({ bundleIDs[$0] }),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}

/// Finds the `claude` CLI. GUI apps don't inherit your shell's PATH, so this
/// checks the usual install locations and then asks a login shell.
enum ClaudeCLI {
    struct Location {
        let path: String
        let environment: [String: String]
    }

    private static var cached: Location?
    private static var searched = false
    private static let lock = NSLock()

    /// Call off the main thread (it may spawn a shell the first time).
    static func locate() -> Location? {
        lock.lock()
        defer { lock.unlock() }
        if searched { return cached }
        searched = true

        let home = Paths.home.path
        var environment = ProcessInfo.processInfo.environment
        let extraPaths = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
        environment["PATH"] = (extraPaths + [environment["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")

        for directory in extraPaths {
            let candidate = directory + "/claude"
            if FileManager.default.isExecutableFile(atPath: candidate) {
                cached = Location(path: candidate, environment: environment)
                return cached
            }
        }

        // Version managers (nvm, volta, ...) only set PATH in interactive shells.
        let probe = Shell.runSync("/bin/zsh", ["-lic", "echo __TS__$(command -v claude)__TS__$PATH"], timeout: 8)
        let parts = probe.stdout.components(separatedBy: "__TS__")
        if parts.count >= 3 {
            let path = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if path.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: path) {
                environment["PATH"] = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
                cached = Location(path: path, environment: environment)
            }
        }
        return cached
    }
}
