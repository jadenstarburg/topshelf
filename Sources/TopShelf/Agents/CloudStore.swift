import AppKit
import Combine

struct CloudSession: Codable, Identifiable, Equatable {
    /// The cloud session id, e.g. "session_01ABC...".
    var id: String
    var title: String
    var lastNote: String?
    var lastSentAt: Date?

    var url: URL? { URL(string: "https://claude.ai/code/\(id)") }
}

/// Claude Code cloud sessions (claude.ai/code) you have pinned to the notch.
///
/// Anthropic doesn't document an API for listing cloud sessions or reading
/// their status, so these are added by pasting a session link. What does work
/// is sending a message: `claude -p "<text>" --cloud <session-id>`.
final class CloudStore: ObservableObject {
    @Published var sessions: [CloudSession] = [] {
        didSet { save() }
    }
    @Published var sendingID: String?

    private let key = "cloudSessions"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([CloudSession].self, from: data) {
            sessions = saved
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sessions) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Accepts a claude.ai/code URL or a bare session id. Returns false if neither is found.
    @discardableResult
    func add(link: String, title: String) -> Bool {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: #"session_[A-Za-z0-9]+"#, options: .regularExpression) else { return false }
        let id = String(text[range])
        if sessions.contains(where: { $0.id == id }) { return true }
        let name = title.nonEmpty ?? "Cloud session \(sessions.count + 1)"
        sessions.append(CloudSession(id: id, title: name, lastNote: nil, lastSentAt: nil))
        return true
    }

    func remove(_ session: CloudSession) {
        sessions.removeAll { $0.id == session.id }
    }

    func open(_ session: CloudSession) {
        if let url = session.url { NSWorkspace.shared.open(url) }
    }

    func send(_ text: String, to session: CloudSession, completion: @escaping (ReplyResult) -> Void) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            completion(.failed("Nothing to send"))
            return
        }
        sendingID = session.id
        let id = session.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome: ReplyResult
            if let cli = ClaudeCLI.locate() {
                let result = Shell.runSync(
                    cli.path,
                    ["-p", message, "--cloud", id, "--output-format", "json"],
                    environment: cli.environment,
                    timeout: 90
                )
                if result.ok {
                    outcome = .sent
                } else {
                    let reason = result.stderr.firstLine.nonEmpty ?? result.stdout.firstLine.nonEmpty ?? "claude exited with \(result.status)"
                    outcome = .failed(reason.truncated(160))
                }
            } else {
                outcome = .failed("Couldn't find the claude CLI")
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.sendingID = nil
                if let index = self.sessions.firstIndex(where: { $0.id == id }) {
                    switch outcome {
                    case .sent:
                        self.sessions[index].lastNote = "Sent: " + message.truncated(120)
                        self.sessions[index].lastSentAt = Date()
                    case .failed(let reason), .clipboard(let reason):
                        self.sessions[index].lastNote = "Failed: " + reason
                    }
                }
                completion(outcome)
            }
        }
    }
}
