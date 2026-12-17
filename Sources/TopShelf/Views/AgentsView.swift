import AppKit
import SwiftUI

/// Agents tab: sessions on the left, the selected one on the right with
/// approve / deny and a reply box.
struct AgentsView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var store: AgentStore
    @ObservedObject var cloud: CloudStore

    @State private var selection: String?
    @State private var addingCloud = false

    /// The row to show: your pick if it still exists, otherwise whoever needs you most.
    private var selectedID: String? {
        if let selection {
            if selection == "add-cloud" { return selection }
            if store.sessions.contains(where: { $0.id == selection }) { return selection }
            if cloud.sessions.contains(where: { "cloud:" + $0.id == selection }) { return selection }
        }
        if let first = store.sessions.first { return first.id }
        if let first = cloud.sessions.first { return "cloud:" + first.id }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            sidebar.frame(width: 218)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
            detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onDisappear { state.setLock("reply", false) }
        .onAppear(perform: takeFocus)
        .onChange(of: store.focusID) { _, _ in takeFocus() }
    }

    /// Opened from a "finished" toast: show that session.
    private func takeFocus() {
        guard let id = store.focusID else { return }
        selection = id
        store.focusID = nil
    }

    private var sidebar: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(store.sessions) { session in
                    row(
                        id: session.id,
                        title: session.title,
                        subtitle: session.activity.firstLine,
                        badge: session.kind.label,
                        dot: AnyView(StatusDot(status: session.status, unseen: session.unseen))
                    )
                }
                ForEach(cloud.sessions) { session in
                    row(
                        id: "cloud:" + session.id,
                        title: session.title,
                        subtitle: session.lastNote ?? "Cloud session",
                        badge: "Cloud",
                        dot: AnyView(Image(systemName: "cloud.fill").font(.system(size: 8)).foregroundStyle(Theme.secondary))
                    )
                }
                Button {
                    selection = "add-cloud"
                } label: {
                    Label("Add cloud session", systemImage: "plus")
                        .font(.system(size: TextSize.label, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandButtonStyle(hover: .rounded(8)))
            }
        }
    }

    private func row(id: String, title: String, subtitle: String, badge: String, dot: AnyView) -> some View {
        Button {
            selection = id
        } label: {
            HStack(spacing: 7) {
                dot.frame(width: 10)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: TextSize.body, weight: .semibold)).lineLimit(1)
                        Text(badge)
                            .font(.system(size: TextSize.caption, weight: .bold))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Theme.card, in: Capsule())
                    }
                    Text(subtitle)
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(selectedID == id ? Theme.cardStrong : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle(hover: .rounded(8)))
    }

    @ViewBuilder private var detail: some View {
        if let id = selectedID, let session = store.sessions.first(where: { $0.id == id }) {
            AgentDetail(state: state, store: store, session: session)
                .id(session.id)
        } else if let id = selectedID, let session = cloud.sessions.first(where: { "cloud:" + $0.id == id }) {
            CloudDetail(state: state, cloud: cloud, session: session)
                .id(session.id)
        } else if selectedID == "add-cloud" {
            AddCloudSession(state: state, cloud: cloud) { added in
                selection = added.map { "cloud:" + $0 }
            }
        } else {
            EmptyAgents()
        }
    }
}

private struct EmptyAgents: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "terminal")
                .font(.system(size: TextSize.display, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text("No agents running")
                .font(.system(size: TextSize.body, weight: .medium))
                .foregroundStyle(Theme.secondary)
            Text("Install the hooks in Settings, then start Claude Code or Codex in a terminal.")
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Local session detail

struct AgentDetail: View {
    @ObservedObject var state: NotchState
    @ObservedObject var store: AgentStore
    let session: AgentSession

    @State private var reply = ""
    @State private var note: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StatusDot(status: session.status, unseen: session.unseen)
                Text(session.status.label)
                    .font(.system(size: TextSize.label, weight: .semibold))
                    .foregroundStyle(session.status.needsAttention ? Theme.attention : Theme.secondary)
                if let source = session.sourceLabel {
                    Text(source)
                        .font(.system(size: TextSize.caption, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.1), in: Capsule())
                        .fixedSize()
                }
                Text(session.cwd.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 4)
                PillButton(title: session.isDesktop || session.kind == .chat ? "Claude" : "Terminal", symbol: "arrow.up.forward.app") {
                    if session.isDesktop || session.kind == .chat {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: session.bundleID ?? DesktopBridge.bundleID) {
                            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
                        }
                    } else {
                        TerminalBridge.focus(session)
                    }
                }
                .help("Bring this session's window to the front")
                IconButton(symbol: "xmark", size: 9, tint: Theme.tertiary, help: "Hide this session") {
                    store.dismiss(session)
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    if let pending = session.pending.first {
                        permissionCard(pending)
                    } else if session.status == .needsPermission {
                        infoCard("Waiting for approval in the terminal.", tint: Theme.attention)
                    }
                    if let question = session.question, session.status == .needsInput {
                        infoCard(question, tint: Theme.attention)
                    }
                    if let prompt = session.lastPrompt {
                        Text("You: " + prompt.truncated(220))
                            .font(.system(size: TextSize.label))
                            .foregroundStyle(Theme.tertiary)
                            .lineLimit(2)
                    }
                    if session.status == .working {
                        Text(session.activity)
                            .font(.system(size: TextSize.label, design: .monospaced))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(2)
                    } else if let message = session.lastMessage {
                        Text(message.truncated(1500))
                            .font(.system(size: TextSize.body))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ReplyField(
                text: $reply,
                focused: $focused,
                placeholder: placeholder,
                note: note,
                busy: false,
                send: send
            )
        }
        .onChange(of: reply) { _, _ in updateLock() }
        .onChange(of: focused) { _, _ in updateLock() }
        .onDisappear { state.setLock("reply", false) }
    }

    private var placeholder: String {
        if session.answer != nil { return "Answer \(session.appName ?? "Claude")…" }
        if session.canType { return "Reply to \(session.title)…" }
        if session.isDesktop { return "Reply (copies it and opens Claude)…" }
        return "Reply (copies to clipboard and opens the terminal)…"
    }

    /// Keep the island open while a reply is half-written, even if the pointer drifts off.
    private func updateLock() {
        state.setLock("reply", focused && !reply.isEmpty)
    }

    private func send() {
        let text = reply
        guard text.nonEmpty != nil else { return }
        store.sendReply(text, to: session) { result in
            switch result {
            case .sent:
                reply = ""
                note = "Sent"
            case .clipboard(let message):
                reply = ""
                note = message
            case .failed(let message):
                note = message
            }
            updateLock()
        }
    }

    private func permissionCard(_ pending: PendingPermission) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "hand.raised.fill").font(.system(size: TextSize.caption)).foregroundStyle(Theme.attention)
                Text("Wants to use \(pending.toolName)")
                    .font(.system(size: TextSize.label, weight: .semibold))
                if session.pending.count > 1 {
                    Text("+\(session.pending.count - 1) more")
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            Text(pending.detail)
                .font(.system(size: TextSize.label, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(6)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                PillButton(title: "Allow", symbol: "checkmark", tint: Theme.success.opacity(0.85), foreground: .black) {
                    store.respond(sessionID: session.id, pendingID: pending.id, decision: .allow)
                }
                if let suggestions = pending.suggestions, !suggestions.isEmpty {
                    PillButton(title: "Always allow") {
                        store.respond(sessionID: session.id, pendingID: pending.id, decision: .allowAlways)
                    }
                }
                PillButton(title: reply.nonEmpty == nil ? "Deny" : "Deny with reply", symbol: "xmark", tint: Theme.danger.opacity(0.85), foreground: .black) {
                    // Whatever is typed in the reply box is sent along as the reason.
                    store.respond(sessionID: session.id, pendingID: pending.id, decision: .deny(reply.nonEmpty))
                    reply = ""
                    updateLock()
                }
                Spacer(minLength: 0)
                PillButton(title: "In terminal") {
                    store.respond(sessionID: session.id, pendingID: pending.id, decision: .passToTerminal)
                }
                .help("Let the terminal prompt handle this one")
            }
        }
        .padding(9)
        .background(Theme.attention.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func infoCard(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: TextSize.label))
            .foregroundStyle(Color.white.opacity(0.9))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Text box + send button used for local and cloud replies.
struct ReplyField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let placeholder: String
    let note: String?
    let busy: Bool
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: TextSize.body))
                    .focused(focused)
                    .onSubmit(send)
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    IconButton(
                        symbol: "arrow.up.circle.fill",
                        size: 16,
                        tint: text.nonEmpty == nil ? Theme.tertiary : Theme.accent,
                        help: "Send",
                        action: send
                    )
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .frame(height: 30)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            if let note {
                Text(note)
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Cloud sessions

struct CloudDetail: View {
    @ObservedObject var state: NotchState
    @ObservedObject var cloud: CloudStore
    let session: CloudSession

    @State private var reply = ""
    @State private var note: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "cloud.fill").font(.system(size: TextSize.label)).foregroundStyle(Theme.secondary)
                Text(session.title).font(.system(size: TextSize.body, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                PillButton(title: "Open", symbol: "arrow.up.forward.app") { cloud.open(session) }
                IconButton(symbol: "trash", size: 10, tint: Theme.tertiary, help: "Remove from the notch") {
                    cloud.remove(session)
                }
            }
            Text("Live status isn't available for cloud sessions (there's no public API for it). You can open the session or send it a message from here.")
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            if let last = session.lastNote {
                Text(last)
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            ReplyField(
                text: $reply,
                focused: $focused,
                placeholder: "Message \(session.title)…",
                note: note,
                busy: cloud.sendingID == session.id,
                send: send
            )
        }
        .onChange(of: reply) { _, _ in updateLock() }
        .onChange(of: focused) { _, _ in updateLock() }
        .onDisappear { state.setLock("reply", false) }
    }

    private func updateLock() {
        state.setLock("reply", (focused && !reply.isEmpty) || cloud.sendingID == session.id)
    }

    private func send() {
        let text = reply
        guard text.nonEmpty != nil, cloud.sendingID == nil else { return }
        note = "Sending…"
        cloud.send(text, to: session) { result in
            switch result {
            case .sent:
                reply = ""
                note = "Sent"
            case .clipboard(let message), .failed(let message):
                note = message
            }
            updateLock()
        }
    }
}

struct AddCloudSession: View {
    @ObservedObject var state: NotchState
    @ObservedObject var cloud: CloudStore
    let done: (String?) -> Void

    @State private var link = ""
    @State private var title = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pin a cloud session")
                .font(.system(size: TextSize.body, weight: .semibold))
            Text("Paste a claude.ai/code session link. It shows up in this list so you can open it or message it without leaving what you're doing.")
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            field("https://claude.ai/code/session_…", text: $link).focused($focused)
            field("Name (optional)", text: $title)
            HStack(spacing: 6) {
                PillButton(title: "Add", symbol: "plus", tint: Theme.accent) {
                    if cloud.add(link: link, title: title) {
                        let id = link.range(of: #"session_[A-Za-z0-9]+"#, options: .regularExpression).map { String(link[$0]) }
                        state.setLock("reply", false)
                        done(id)
                    } else {
                        error = "That doesn't look like a session link."
                    }
                }
                PillButton(title: "Paste") {
                    link = NSPasteboard.general.string(forType: .string) ?? link
                }
                if let error {
                    Text(error).font(.system(size: TextSize.caption)).foregroundStyle(Theme.danger)
                }
            }
            Spacer(minLength: 0)
        }
        .onChange(of: link) { _, _ in state.setLock("reply", !link.isEmpty) }
        .onDisappear { state.setLock("reply", false) }
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: TextSize.body))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
