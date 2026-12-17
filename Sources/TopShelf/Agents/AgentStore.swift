import AppKit
import Combine
import Darwin

enum AgentKind: String {
    /// `chat` is Claude Desktop's Chat or Cowork asking through the
    /// ask-in-notch tool (topshelf-hook mcp).
    case claude, codex, chat

    var label: String { self == .codex ? "Codex" : "Claude" }
}

/// Ordered by how urgently the session wants you.
enum AgentStatus: Int, Comparable {
    case idle, working, done, needsInput, needsPermission

    static func < (lhs: AgentStatus, rhs: AgentStatus) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .working: return "Working"
        case .done: return "Finished"
        case .needsInput: return "Asking you"
        case .needsPermission: return "Needs approval"
        }
    }

    var needsAttention: Bool { self == .needsInput || self == .needsPermission }
}

/// A permission prompt the agent is blocked on. The hook helper is waiting on
/// `connection` for our answer.
struct PendingPermission: Identifiable {
    let id = UUID()
    let toolName: String
    let detail: String
    /// Serialized tool input, used to recognise the matching PostToolUse.
    let signature: String
    /// Claude Code's own "always allow" rule suggestions, passed back verbatim.
    let suggestions: [Any]?
    let connection: HookConnection
}

enum PermissionDecision {
    case allow
    case allowAlways
    case deny(String?)
    /// Let the agent's own prompt in the terminal handle it.
    case passToTerminal
}

struct AgentSession: Identifiable {
    let id: String
    let kind: AgentKind
    let sessionID: String
    var cwd: String
    var name: String?
    var status: AgentStatus = .idle
    /// One line describing what is happening right now.
    var activity = "Ready"
    var lastPrompt: String?
    var lastMessage: String?
    var question: String?
    var startedAt = Date()
    var updatedAt = Date()
    var lastHookAt: Date?
    var pid: Int?
    var tty: String?
    var termProgram: String?
    var bundleID: String?
    var tmux: String?
    var tmuxPane: String?
    var pending: [PendingPermission] = []
    /// Finished while the notch was closed and you haven't looked yet.
    var unseen = false
    /// A chat's question waiting for your answer: the reply goes back here.
    var answer: HookConnection?
    /// For chats: "Claude Desktop" or "Claude Duet".
    var appName: String?

    /// Claude Code in the Claude desktop app's Code tab.
    var isDesktop: Bool { kind == .claude && bundleID == DesktopBridge.bundleID }

    /// Where the session runs, shown next to its status.
    var sourceLabel: String? {
        if kind == .chat { return appName ?? "Claude Desktop" }
        if isDesktop { return "Desktop Code tab" }
        if tmuxPane != nil { return "tmux" }
        switch termProgram {
        case "Apple_Terminal": return "Terminal"
        case "iTerm.app": return "iTerm"
        case let other?: return other
        case nil: return nil
        }
    }

    var title: String {
        if let name = name?.nonEmpty { return name }
        let folder = URL(fileURLWithPath: cwd).lastPathComponent
        return folder.isEmpty ? kind.label : folder
    }

    var canType: Bool {
        answer != nil || (isDesktop && DesktopBridge.trusted)
            || tmuxPane != nil || termProgram == "iTerm.app" || termProgram == "Apple_Terminal"
    }
}

/// Live state of every local coding-agent session, fed by hook events.
final class AgentStore: NSObject, ObservableObject {
    @Published var sessions: [AgentSession] = []

    /// A session just started needing you (approval or a question).
    var onAttention: ((AgentSession) -> Void)?
    /// A session just finished its turn.
    var onFinish: ((AgentSession) -> Void)?
    /// The Agents tab selects this session the next time it shows (set when
    /// you click a "finished" toast), then clears it.
    @Published var focusID: String?
    /// Smoke tests set this to auto-approve chosen sessions so the round trip can be verified.
    var autoApproveForTesting: ((String) -> Bool)?

    private var timer: Timer?
    private var discovering = false
    private var ticks = 0

    var attentionCount: Int { sessions.filter { $0.status.needsAttention }.count }
    var workingCount: Int { sessions.filter { $0.status == .working }.count }

    func start() {
        let timer = Timer(timeInterval: 10, target: self, selector: #selector(housekeeping), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.discover() }
    }

    // MARK: - Hook events

    /// Entry point for everything the hook helper sends. Main queue.
    func handle(_ envelope: [String: Any], connection: HookConnection) {
        guard let payload = envelope["payload"] as? [String: Any],
              let sessionID = payload["session_id"] as? String,
              let event = payload["hook_event_name"] as? String else {
            connection.close()
            return
        }
        let kind = AgentKind(rawValue: (envelope["kind"] as? String) ?? "") ?? .claude
        let id = "\(kind.rawValue):\(sessionID)"

        if event == "SessionEnd" {
            connection.close()
            remove(id)
            return
        }

        var session = sessions.first(where: { $0.id == id })
            ?? AgentSession(id: id, kind: kind, sessionID: sessionID, cwd: (payload["cwd"] as? String) ?? "")
        let previousStatus = session.status

        if let cwd = (payload["cwd"] as? String)?.nonEmpty { session.cwd = cwd }
        if let title = (payload["session_title"] as? String)?.nonEmpty { session.name = title }
        if let pid = envelope["pid"] as? Int, pid > 1 { session.pid = pid }
        if let tty = envelope["tty"] as? String { session.tty = tty }
        if let term = envelope["term_program"] as? String { session.termProgram = term }
        if let bundle = envelope["bundle_id"] as? String { session.bundleID = bundle }
        session.tmux = envelope["tmux"] as? String
        session.tmuxPane = envelope["tmux_pane"] as? String
        session.updatedAt = Date()
        session.lastHookAt = Date()

        let toolName = (payload["tool_name"] as? String) ?? ""
        let toolInput = payload["tool_input"]
        var holdConnection = false

        switch event {
        case "SessionStart":
            session.status = .idle
            session.activity = "Ready"

        case "UserPromptSubmit":
            releaseAll(&session)
            session.status = .working
            session.lastPrompt = (payload["prompt"] as? String)?.nonEmpty
            session.activity = "Thinking…"
            session.question = nil
            session.unseen = false

        case "PreToolUse":
            if toolName == "AskUserQuestion" {
                session.status = .needsInput
                session.question = Self.questionText(toolInput)
                session.activity = "Asked: " + (session.question ?? "a question").firstLine
            } else if session.pending.isEmpty {
                session.status = .working
                session.activity = Self.describe(tool: toolName, input: toolInput)
            }

        case "PostToolUse":
            // The tool ran, so any prompt for it was answered (possibly in the terminal).
            let signature = Self.signature(tool: toolName, input: toolInput)
            let answered = session.pending.filter { $0.signature == signature }
            answered.forEach { $0.connection.close() }
            session.pending.removeAll { $0.signature == signature }
            if session.pending.isEmpty {
                session.status = .working
                session.question = nil
            }

        case "PermissionRequest":
            let detail = Self.describe(tool: toolName, input: toolInput)
            session.status = .needsPermission
            session.activity = "Needs approval: " + detail.firstLine
            if Prefs.shared.approveFromNotch {
                let pending = PendingPermission(
                    toolName: toolName,
                    detail: Self.fullDetail(tool: toolName, input: toolInput),
                    signature: Self.signature(tool: toolName, input: toolInput),
                    suggestions: payload["permission_suggestions"] as? [Any],
                    connection: connection
                )
                session.pending.append(pending)
                holdConnection = true
                arm(pending, sessionID: id)
            }

        case "Notification":
            let type = (payload["notification_type"] as? String) ?? ""
            let message = (payload["message"] as? String)?.nonEmpty
            switch type {
            case "permission_prompt":
                if session.pending.isEmpty {
                    session.status = .needsPermission
                    if let message { session.activity = message.firstLine }
                }
            case "agent_needs_input", "elicitation_dialog":
                session.status = .needsInput
                session.question = message
                if let message { session.activity = message.firstLine }
            case "idle_prompt":
                if session.status == .working { session.status = .done }
            default:
                break
            }

        case "Ask":
            // A chat in Claude Desktop asking through the notch. The tool waits
            // on this connection for your answer.
            let question = ((payload["question"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let context = (payload["context"] as? String)?.nonEmpty
            session.appName = (payload["app"] as? String)?.nonEmpty
            session.name = (payload["project"] as? String)?.nonEmpty ?? session.appName
            session.question = context.map { "\($0)\n\n\(question)" } ?? question
            session.lastMessage = nil
            session.status = .needsInput
            session.activity = "Asking: " + question.firstLine
            session.unseen = true
            // A newer question replaces one still waiting.
            session.answer?.close()
            session.answer = connection
            connection.onPeerClosed = { [weak self, weak connection] in
                guard let self, let connection else { return }
                self.questionWithdrawn(id, connection: connection)
            }
            holdConnection = true

        case "Stop":
            if (payload["stop_hook_active"] as? Bool) != true {
                releaseAll(&session)
                session.status = .done
                session.question = nil
                if let message = (payload["last_assistant_message"] as? String)?.nonEmpty {
                    session.lastMessage = message
                    session.activity = message.firstLine
                } else {
                    session.activity = "Finished"
                }
                session.unseen = true
            }

        default:
            break
        }

        if !holdConnection { connection.close() }
        store(session)

        if session.status.needsAttention, !previousStatus.needsAttention {
            onAttention?(session)
        }
        if session.status == .done, previousStatus != .done {
            onFinish?(session)
        }
    }

    /// Wires up a held permission prompt: timeout, terminal-side answer, test auto-approve.
    private func arm(_ pending: PendingPermission, sessionID: String) {
        let pendingID = pending.id
        pending.connection.onPeerClosed = { [weak self] in
            // The helper went away: the prompt was answered elsewhere or timed out.
            self?.drop(pendingID, in: sessionID)
        }
        let hold = max(10, Prefs.shared.permissionHoldSeconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
            self?.respond(sessionID: sessionID, pendingID: pendingID, decision: .passToTerminal)
        }
        if let shouldApprove = autoApproveForTesting, shouldApprove(sessionID) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.respond(sessionID: sessionID, pendingID: pendingID, decision: .allow)
            }
        }
    }

    private func drop(_ pendingID: UUID, in sessionID: String) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].pending.contains(where: { $0.id == pendingID }) else { return }
        sessions[index].pending.removeAll { $0.id == pendingID }
        if sessions[index].pending.isEmpty, sessions[index].status == .needsPermission {
            sessions[index].status = .working
        }
    }

    private func releaseAll(_ session: inout AgentSession) {
        session.pending.forEach { $0.connection.close() }
        session.pending.removeAll()
    }

    // MARK: - Answering

    func respond(sessionID: String, pendingID: UUID, decision: PermissionDecision) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              let pending = sessions[index].pending.first(where: { $0.id == pendingID }) else { return }

        var behavior: [String: Any]?
        switch decision {
        case .allow:
            behavior = ["behavior": "allow"]
        case .allowAlways:
            var allow: [String: Any] = ["behavior": "allow"]
            if let suggestions = pending.suggestions, !suggestions.isEmpty {
                allow["updatedPermissions"] = suggestions
            }
            behavior = allow
        case .deny(let message):
            behavior = ["behavior": "deny", "message": message?.nonEmpty ?? "Denied from the TopShelf notch."]
        case .passToTerminal:
            behavior = nil
        }

        if let behavior {
            pending.connection.reply([
                "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": behavior] as [String: Any],
            ])
        } else {
            pending.connection.close()
        }

        sessions[index].pending.removeAll { $0.id == pendingID }
        sessions[index].updatedAt = Date()
        if sessions[index].pending.isEmpty {
            if case .passToTerminal = decision {
                sessions[index].activity = "Waiting in the terminal"
            } else {
                sessions[index].status = .working
                sessions[index].activity = "Thinking…"
            }
        }
        sortSessions()
    }

    func sendReply(_ text: String, to session: AgentSession, completion: @escaping (ReplyResult) -> Void) {
        if let connection = session.answer {
            connection.reply(["answer": text])
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index].answer = nil
                sessions[index].question = nil
                sessions[index].lastPrompt = text
                sessions[index].status = .idle
                sessions[index].activity = "Answered"
                sessions[index].unseen = false
            }
            completion(.sent)
            return
        }
        let handle: (ReplyResult) -> Void = { [weak self] result in
            if case .sent = result, let self, let index = self.sessions.firstIndex(where: { $0.id == session.id }) {
                self.sessions[index].unseen = false
            }
            completion(result)
        }
        if session.isDesktop {
            let others = sessions.filter { $0.isDesktop && $0.id != session.id }.count
            DesktopBridge.send(text, to: session, others: others, completion: handle)
            return
        }
        TerminalBridge.send(text, to: session, completion: handle)
    }

    func markSeen() {
        for index in sessions.indices where sessions[index].unseen {
            sessions[index].unseen = false
        }
    }

    func dismiss(_ session: AgentSession) {
        // A chat still waiting hears "no answer" and asks in the chat instead.
        sessions.first(where: { $0.id == session.id })?.answer?.close()
        remove(session.id)
    }

    /// The chat stopped waiting (Claude was stopped, or the tool timed out).
    private func questionWithdrawn(_ id: String, connection: HookConnection) {
        guard let index = sessions.firstIndex(where: { $0.id == id }), sessions[index].answer === connection else { return }
        sessions[index].answer = nil
        sessions[index].question = nil
        sessions[index].status = .idle
        sessions[index].activity = "Stopped waiting"
    }

    // MARK: - Bookkeeping

    private func store(_ session: AgentSession) {
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.append(session)
        }
        sortSessions()
    }

    private func sortSessions() {
        // Stable order: sessions that need you first, then oldest first, so rows don't jump around.
        let sorted = sessions.sorted { lhs, rhs in
            if lhs.status.needsAttention != rhs.status.needsAttention { return lhs.status.needsAttention }
            return lhs.startedAt < rhs.startedAt
        }
        if sorted.map(\.id) != sessions.map(\.id) { sessions = sorted }
    }

    private func remove(_ id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].pending.forEach { $0.connection.close() }
        sessions.remove(at: index)
    }

    @objc private func housekeeping() {
        // Drop sessions whose process is gone (terminal closed, crash, ...).
        let now = Date()
        for session in sessions {
            if let pid = session.pid, kill(pid_t(pid), 0) != 0, errno == ESRCH {
                remove(session.id)
            } else if session.pid == nil, now.timeIntervalSince(session.updatedAt) > 6 * 3600 {
                remove(session.id)
            }
        }
        ticks += 1
        if ticks % 3 == 0 { discover() }
    }

    // MARK: - Discovery (sessions that predate the hooks)

    /// `claude agents --json` lists live sessions even when no hook has fired yet.
    private func discover() {
        guard Prefs.shared.discoverClaudeSessions, !discovering else { return }
        discovering = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var listed: [[String: Any]]?
            if let cli = ClaudeCLI.locate() {
                let result = Shell.runSync(cli.path, ["agents", "--json"], environment: cli.environment, timeout: 15)
                if result.ok, let data = result.stdout.data(using: .utf8) {
                    listed = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
                }
            }
            let found = listed
            DispatchQueue.main.async {
                guard let self else { return }
                self.discovering = false
                if let found { self.merge(found) }
            }
        }
    }

    private func merge(_ listed: [[String: Any]]) {
        let now = Date()
        var liveIDs = Set<String>()
        for entry in listed {
            guard let sessionID = entry["sessionId"] as? String else { continue }
            let id = "claude:\(sessionID)"
            liveIDs.insert(id)
            let reported = ((entry["status"] as? String) ?? "").lowercased()
            let status: AgentStatus
            if reported.contains("busy") || reported.contains("run") || reported.contains("work") {
                status = .working
            } else if reported.contains("wait") || reported.contains("input") || reported.contains("permission") || reported.contains("block") {
                status = .needsInput
            } else {
                status = .idle
            }

            if let index = sessions.firstIndex(where: { $0.id == id }) {
                if sessions[index].pid == nil { sessions[index].pid = entry["pid"] as? Int }
                // Follow renames: replies into Claude Desktop find the session by
                // the name Claude shows.
                if let name = (entry["name"] as? String)?.nonEmpty { sessions[index].name = name }
                if sessions[index].bundleID == nil, let pid = sessions[index].pid, DesktopBridge.isDesktopProcess(pid) {
                    sessions[index].bundleID = DesktopBridge.bundleID
                }
                // Hooks are the better source; only trust the listing when they are silent.
                if sessions[index].lastHookAt == nil, sessions[index].status != status {
                    sessions[index].status = status
                    sessions[index].activity = status.label
                    sessions[index].updatedAt = now
                }
            } else {
                var session = AgentSession(id: id, kind: .claude, sessionID: sessionID, cwd: (entry["cwd"] as? String) ?? "")
                session.pid = entry["pid"] as? Int
                session.name = (entry["name"] as? String)?.nonEmpty
                if let pid = session.pid, DesktopBridge.isDesktopProcess(pid) { session.bundleID = DesktopBridge.bundleID }
                session.status = status
                session.activity = status.label
                if let started = entry["startedAt"] as? Double { session.startedAt = Date(timeIntervalSince1970: started / 1000) }
                sessions.append(session)
            }
        }
        // Sessions the CLI no longer lists and that have gone quiet are over.
        for session in sessions where session.kind == .claude && !liveIDs.contains(session.id) {
            if now.timeIntervalSince(session.updatedAt) > 90, session.pending.isEmpty {
                remove(session.id)
            }
        }
        sortSessions()
    }

    // MARK: - Describing tool calls

    private static func signature(tool: String, input: Any?) -> String {
        guard let input, JSONSerialization.isValidJSONObject(input),
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) else { return tool }
        return tool + ":" + String(decoding: data, as: UTF8.self)
    }

    /// Short, one-line summary: "Bash: npm test", "Edit: Sources/App.swift".
    static func describe(tool: String, input: Any?) -> String {
        let dict = input as? [String: Any] ?? [:]
        let keys = ["command", "file_path", "path", "pattern", "url", "query", "description", "prompt"]
        for key in keys {
            if let value = (dict[key] as? String)?.nonEmpty {
                let shown = key == "file_path" || key == "path" ? URL(fileURLWithPath: value).lastPathComponent : value.firstLine
                return "\(tool): \(shown.truncated(90))"
            }
        }
        if let command = dict["command"] as? [String] {
            return "\(tool): \(command.joined(separator: " ").truncated(90))"
        }
        return tool.isEmpty ? "Working…" : tool
    }

    /// Everything you need to decide on an approval.
    static func fullDetail(tool: String, input: Any?) -> String {
        guard let dict = input as? [String: Any], !dict.isEmpty else { return tool }
        if let command = (dict["command"] as? String)?.nonEmpty { return command.truncated(600) }
        if let command = dict["command"] as? [String] { return command.joined(separator: " ").truncated(600) }
        if let path = (dict["file_path"] as? String)?.nonEmpty {
            if let new = (dict["new_string"] as? String)?.nonEmpty { return "\(path)\n\n\(new.truncated(400))" }
            if let content = (dict["content"] as? String)?.nonEmpty { return "\(path)\n\n\(content.truncated(400))" }
            return path
        }
        if JSONSerialization.isValidJSONObject(dict),
           let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            return String(decoding: data, as: UTF8.self).truncated(600)
        }
        return tool
    }

    private static func questionText(_ input: Any?) -> String? {
        guard let dict = input as? [String: Any] else { return nil }
        if let questions = dict["questions"] as? [[String: Any]] {
            let lines = questions.compactMap { question -> String? in
                guard let text = (question["question"] as? String)?.nonEmpty else { return nil }
                let options = (question["options"] as? [[String: Any]])?.compactMap { $0["label"] as? String } ?? []
                return options.isEmpty ? text : text + "\n" + options.enumerated().map { "  \($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            }
            return lines.joined(separator: "\n\n").nonEmpty
        }
        return (dict["question"] as? String)?.nonEmpty
    }
}
