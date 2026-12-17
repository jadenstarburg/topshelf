import AppKit
import SwiftUI

/// Inbox tab (texts and email) or Notifications tab (everything else): the
/// list on the left, the selected one on the right.
struct InboxView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var inbox: InboxModel
    let section: InboxSection

    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        if inbox.access == .denied {
            InboxSetup(inbox: inbox)
        } else {
            let all = inbox.items(in: section)
            // Only the Inbox tab filters; Notifications always lists everything.
            let unreadOnly = section == .inbox && prefs.inboxUnreadOnly
            let items = unreadOnly ? all.filter(inbox.belongsInUnread) : all
            let selected = items.first(where: { $0.id == inbox.selection }) ?? items.first
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    if section == .inbox {
                        UnreadSwitch(unreadOnly: $prefs.inboxUnreadOnly)
                    }
                    list(items, selectedID: selected?.id)
                }
                .frame(width: 250)
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
                detail(selected, nothingUnread: unreadOnly && !all.isEmpty)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .onDisappear { state.setLock("reply", false) }
        }
    }

    private func list(_ items: [InboxItem], selectedID: String?) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                ForEach(items) { item in
                    Button {
                        inbox.selection = item.id
                    } label: {
                        InboxRow(item: dotted(item))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(item.id == selectedID ? Theme.cardStrong : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandButtonStyle(hover: .rounded(8)))
                }
            }
        }
    }

    /// In the Inbox tab the dot follows the Unread view's rule, so an older text
    /// Messages still marks unread (listed under Unread) carries a dot too.
    private func dotted(_ item: InboxItem) -> InboxItem {
        guard section == .inbox, !item.unread, inbox.awaitsReading(item) else { return item }
        return InboxItem(id: item.id, source: item.source, appID: item.appID, title: item.title, preview: item.preview, date: item.date, unread: true)
    }

    @ViewBuilder
    private func detail(_ item: InboxItem?, nothingUnread: Bool) -> some View {
        if let item {
            switch item.source {
            case .conversation(let conversation):
                ConversationDetail(state: state, inbox: inbox, item: item, conversation: conversation)
                    .id(item.id)
            case .notification(let notification):
                NotificationDetail(inbox: inbox, item: item, notification: notification)
                    .id(item.id)
            }
        } else if nothingUnread {
            // Everything is read, but there is something to see under All.
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text("Nothing unread")
                    .font(.system(size: TextSize.body, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                PillButton(title: "Show all") { prefs.inboxUnreadOnly = false }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Image(systemName: section == .inbox ? "tray" : "bell.slash")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text(section == .inbox ? "No texts or email" : "No notifications")
                    .font(.system(size: TextSize.body, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// "Unread | All" at the top of the Inbox list. It flips the same setting as
/// Settings > Inbox > "Show only unread in the Inbox", so the two always agree.
struct UnreadSwitch: View {
    @Binding var unreadOnly: Bool

    var body: some View {
        HStack(spacing: 2) {
            segment("Unread", on: unreadOnly) { unreadOnly = true }
            segment("All", on: !unreadOnly) { unreadOnly = false }
        }
        .padding(2)
        .background(Theme.card, in: Capsule())
    }

    private func segment(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: TextSize.caption, weight: .semibold))
                .foregroundStyle(on ? Color.white : Theme.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(on ? Theme.cardStrong : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle(hover: .capsule))
    }
}

/// App icon, who it's from, and the first line. Shared by the tab, the widget and the toast.
struct InboxRow: View {
    let item: InboxItem
    var showsTime = true

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(bundleID: item.appID, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.title)
                        .font(.system(size: TextSize.body, weight: item.unread ? .bold : .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if showsTime {
                        Text(InboxRow.shortTime(item.date))
                            .font(.system(size: TextSize.caption, weight: .medium))
                            .foregroundStyle(Theme.tertiary)
                    }
                    if item.unread {
                        Circle().fill(Theme.accent).frame(width: 6, height: 6)
                    }
                }
                Text(item.preview.isEmpty ? AppDirectory.name(for: item.appID) : item.preview)
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
        }
    }

    static func shortTime(_ date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
}

struct AppIcon: View {
    let bundleID: String
    let size: CGFloat

    var body: some View {
        if let icon = AppDirectory.icon(for: bundleID) {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: size * 0.5))
                .foregroundStyle(Theme.secondary)
                .frame(width: size, height: size)
                .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        }
    }
}

// MARK: - A text conversation

struct ConversationDetail: View {
    @ObservedObject var state: NotchState
    @ObservedObject var inbox: InboxModel
    let item: InboxItem
    let conversation: Conversation

    @State private var reply = ""
    @State private var note: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(item.title)
                    .font(.system(size: TextSize.body, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                PillButton(title: "Messages", symbol: "arrow.up.forward.app") {
                    AppDirectory.open(InboxModel.messagesBundleID)
                }
                IconButton(symbol: "xmark", size: 9, tint: Theme.tertiary, help: "Hide until the next message") {
                    inbox.dismiss(item)
                }
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 3) {
                        ForEach(conversation.messages.suffix(14)) { message in
                            bubble(message).id(message.id)
                        }
                    }
                }
                .onAppear { scrollToEnd(proxy) }
                .onChange(of: conversation.messages.last?.id) { _, _ in scrollToEnd(proxy) }
            }

            ReplyField(
                text: $reply,
                focused: $focused,
                placeholder: "Reply to \(item.title)…",
                note: note,
                busy: inbox.sendingTo == conversation.id,
                send: send
            )
        }
        .onAppear { inbox.markSeen(item) }
        .onChange(of: conversation.messages.last?.id) { _, _ in inbox.markSeen(item) }
        .onChange(of: reply) { _, _ in updateLock() }
        .onChange(of: focused) { _, _ in updateLock() }
        .onDisappear { state.setLock("reply", false) }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if let last = conversation.messages.last?.id {
            proxy.scrollTo(last, anchor: .bottom)
        }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            if message.isFromMe { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 1) {
                if conversation.isGroup, !message.isFromMe, let sender = message.sender {
                    Text(inbox.senderName(sender))
                        .font(.system(size: TextSize.caption, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                }
                Text(message.text)
                    .font(.system(size: TextSize.body))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(message.isFromMe ? Theme.accent.opacity(0.9) : Theme.cardStrong, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !message.isFromMe { Spacer(minLength: 40) }
        }
    }

    /// Keep the island open while a reply is half-typed or still sending.
    private func updateLock() {
        state.setLock("reply", (focused && !reply.isEmpty) || inbox.sendingTo == conversation.id)
    }

    private func send() {
        let text = reply
        guard text.nonEmpty != nil, inbox.sendingTo == nil else { return }
        note = nil
        inbox.send(text, to: conversation) { problem in
            if let problem {
                note = problem
            } else {
                reply = ""
                note = "Sent"
            }
            updateLock()
        }
    }
}

// MARK: - A notification from another app

struct NotificationDetail: View {
    @ObservedObject var inbox: InboxModel
    let item: InboxItem
    let notification: SystemNotification

    var body: some View {
        let appName = AppDirectory.name(for: notification.appID)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                AppIcon(bundleID: notification.appID, size: 20)
                Text(appName)
                    .font(.system(size: TextSize.label, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                Text(notification.date.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Theme.tertiary)
                Spacer(minLength: 4)
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    if let title = notification.title {
                        Text(title).font(.system(size: TextSize.headline, weight: .semibold))
                    }
                    if let subtitle = notification.subtitle {
                        Text(subtitle).font(.system(size: TextSize.body, weight: .medium)).foregroundStyle(Theme.secondary)
                    }
                    if let body = notification.body {
                        Text(body)
                            .font(.system(size: TextSize.body))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                PillButton(title: "Open \(appName)", symbol: "arrow.up.forward.app", tint: Theme.accent) {
                    if DuetApp.isDuet(notification.appID) {
                        inbox.openDuet()
                    } else {
                        AppDirectory.open(notification.appID)
                    }
                }
                PillButton(title: "Hide") { inbox.dismiss(item) }
                Spacer(minLength: 0)
                PillButton(title: inbox.isMuted(notification.appID) ? "Unmute app" : "Mute app", symbol: "bell.slash") {
                    inbox.toggleMute(notification.appID)
                }
                .help("Muted apps still list here but don't flash in the notch")
            }
        }
        .onAppear { inbox.markSeen(item) }
    }
}

// MARK: - First-time setup

/// Shown until TopShelf has Full Disk Access.
struct InboxSetup: View {
    @ObservedObject var inbox: InboxModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Turn on the Inbox", systemImage: "bell.badge.fill")
                    .font(.system(size: TextSize.headline, weight: .semibold))
                Text("macOS keeps notifications and texts in files that only apps with Full Disk Access can read. Nothing leaves your Mac.")
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    PillButton(title: "1. Open Full Disk Access", symbol: "lock.open.fill", tint: Theme.accent, action: inbox.openFullDiskAccessSettings)
                    PillButton(title: "2. Show TopShelf in Finder", action: inbox.revealApp)
                    PillButton(title: "3. Relaunch", symbol: "arrow.clockwise", action: inbox.relaunch)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                step("1", "Open the Full Disk Access list in System Settings.")
                step("2", "Drag TopShelf from Finder into that list and switch it on.")
                step("3", "Relaunch TopShelf so macOS applies it.")
                step("4", "To stop the normal banners, set each app's alert style to None in Settings > Notifications. They still arrive here.")
            }
            .frame(width: 300, alignment: .leading)
        }
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(number)
                .font(.system(size: TextSize.caption, weight: .bold))
                .frame(width: 16, height: 16)
                .background(Theme.cardStrong, in: Circle())
            Text(text)
                .font(.system(size: TextSize.caption))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Toast and widget

/// A new notification, flashed under the notch. Move the pointer to it to open.
struct ToastView: View {
    let toast: NotchToast
    let notchHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 9) {
                Group {
                    if let icon = toast.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        Image(systemName: toast.symbol ?? "bell.badge.fill")
                            .font(.system(size: toast.symbol == nil ? 13 : 20, weight: .semibold))
                            .foregroundStyle(toast.tint.map { Color(nsColor: $0) } ?? Theme.secondary)
                    }
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(toast.title)
                        .font(.system(size: TextSize.body, weight: .semibold))
                        .lineLimit(1)
                    Text(toast.body)
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14 + NotchMetrics.closedTopRadius)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }
}

/// Home widget: the newest few texts and emails.
struct InboxWidget: View {
    @ObservedObject var state: NotchState
    @ObservedObject var inbox: InboxModel

    var body: some View {
        let items = inbox.items(in: .inbox)
        if inbox.access == .denied {
            VStack(spacing: 6) {
                Image(systemName: "tray")
                    .font(.system(size: TextSize.title, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                PillButton(title: "Set up Inbox") { state.tab = .inbox }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "tray")
                    .font(.system(size: TextSize.title, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text("No texts or email")
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 5) {
                    ForEach(items.prefix(8)) { item in
                        Button {
                            inbox.selection = item.id
                            state.tab = .inbox
                        } label: {
                            InboxRow(item: item, showsTime: false).contentShape(Rectangle())
                        }
                        .buttonStyle(IslandButtonStyle(outset: 3))
                    }
                }
            }
        }
    }
}

/// Home widget: what Claude Duet said last, and a button to go answer it.
struct DuetWidget: View {
    @ObservedObject var inbox: InboxModel
    let size: WidgetSize

    var body: some View {
        let replies = inbox.duetNotifications
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icon = DuetApp.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                } else {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(Theme.secondary)
                }
                // Name and a labelled button when there's room; just the button when narrow.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text("Claude Duet")
                            .font(.system(size: TextSize.label, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 2)
                        shortTime(replies.first)
                        PillButton(title: "Open", symbol: "arrow.up.forward.app", tint: Theme.accent, action: inbox.openDuet)
                            .fixedSize()
                    }
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        shortTime(replies.first)
                        PillButton(title: "Open", symbol: "arrow.up.forward.app", tint: Theme.accent, action: inbox.openDuet)
                            .fixedSize()
                    }
                }
            }
            if replies.isEmpty {
                Text(inbox.notificationsReadable || inbox.usesSampleData
                    ? "Duet's replies show up here when they arrive."
                    : "Turn on the Inbox to see Duet's replies here.")
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(replies.prefix(size == .short ? 1 : 4)) { reply in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(reply.text.isEmpty ? reply.headline : reply.text)
                                    .font(.system(size: TextSize.body))
                                    .lineLimit(size == .short ? 2 : 5)
                                    .fixedSize(horizontal: false, vertical: true)
                                if size != .short {
                                    Text(InboxRow.shortTime(reply.date))
                                        .font(.system(size: TextSize.caption, weight: .medium))
                                        .foregroundStyle(Theme.tertiary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    /// Short has room for two lines of the reply and nothing under them, so its
    /// time sits beside the Open button instead.
    @ViewBuilder private func shortTime(_ reply: SystemNotification?) -> some View {
        if size == .short, let reply {
            Text(InboxRow.shortTime(reply.date))
                .font(.system(size: TextSize.caption, weight: .medium))
                .foregroundStyle(Theme.tertiary)
                .fixedSize()
        }
    }
}
