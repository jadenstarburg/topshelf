import AppKit
import Combine

/// Which tab a row belongs in. Inbox is for people writing to you (texts and
/// email); Notifications is everything else apps announce.
enum InboxSection {
    case inbox, notifications
}

/// One row in the Inbox or Notifications list: a Messages conversation or a
/// notification from an app.
struct InboxItem: Identifiable {
    enum Source {
        case conversation(Conversation)
        case notification(SystemNotification)
    }

    let id: String
    let source: Source
    let appID: String
    let title: String
    let preview: String
    let date: Date
    let unread: Bool
}

/// Notifications and text messages, gathered so the notch can show them and
/// you can answer texts without switching apps.
final class InboxModel: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published var conversations: [Conversation] = []
    @Published var notifications: [SystemNotification] = []
    /// A call you could take on this Mac (FaceTime's "Hand Over to This Mac",
    /// a phone call on your iPhone). macOS keeps that alert in Notification
    /// Center only while the call lasts, so while it's there the notch shows a
    /// green call icon instead of popping the alert again and again.
    @Published private(set) var activeCall: SystemNotification?
    @Published var access: Access = .unknown
    @Published var messagesReadable = false
    @Published var notificationsReadable = false
    @Published var selection: String?
    @Published var sendingTo: String?
    /// Rows that arrived recently and haven't been looked at in TopShelf. Kept
    /// as a stored number because the collapsed notch checks it constantly.
    @Published private(set) var unreadTotal = 0
    /// The same for the Notifications tab. Not shown on the collapsed notch:
    /// only texts and email earn a badge there.
    @Published private(set) var unreadNotifications = 0

    /// A new notification or text worth flashing in the notch.
    var onToast: ((NotchToast) -> Void)?
    /// Smoke tests feed sample data instead of reading your real databases.
    var usesSampleData = false

    static let messagesBundleID = "com.apple.MobileSMS"

    /// Mail apps whose notifications count as email and go in the Inbox. Add an
    /// app's bundle identifier (lowercase) here to move it from Notifications.
    static let mailApps: Set<String> = [
        "com.apple.mail", "notion.mail.id", "com.readdle.smartemail-mac", "com.readdle.sparkdesktop",
        "com.microsoft.outlook", "com.superhuman.electron", "com.mimestream.mimestream",
        "it.bloop.airmail2", "io.canarymail.mac", "com.freron.mailmate", "org.mozilla.thunderbird",
    ]
    /// Web mail in a browser arrives as the browser's notification, with the site
    /// named in it, so Gmail in Chrome is still email.
    static let webMailSites = ["mail.google.com", "outlook.live.com", "outlook.office.com", "mail.yahoo.com", "app.hey.com", "mail.proton.me"]

    static func section(for notification: SystemNotification) -> InboxSection {
        let app = notification.appID.lowercased()
        if app == messagesBundleID.lowercased() || mailApps.contains(app) { return .inbox }
        let text = [notification.title, notification.subtitle, notification.body].compactMap { $0 }.joined(separator: " ").lowercased()
        if webMailSites.contains(where: { text.contains($0) }) { return .inbox }
        return .notifications
    }

    /// Which tab a row (by its id, as toasts carry it) lives in.
    func section(ofItemID id: String) -> InboxSection {
        guard id.hasPrefix("notification:") else { return .inbox }
        let key = String(id.dropFirst("notification:".count))
        return notifications.first { $0.id == key }.map(InboxModel.section(for:)) ?? .notifications
    }

    private let contacts = ContactsDirectory()
    private let queue = DispatchQueue(label: "topshelf.inbox", qos: .utility)
    private var timer: Timer?
    private var busy = false
    private var messageSignature = ""
    private var notificationSignature = ""
    private var lastRowID: Int64?
    private var loadedNotifications = false
    private var knownNotificationIDs = Set<String>()
    /// Per conversation, the newest message you've looked at in TopShelf.
    private var seenRowIDs: [String: Int64] = [:]
    private var seenNotificationIDs = Set<String>()
    private var dismissedIDs = Set<String>()
    /// The row last shown in a detail pane (see `belongsInUnread`).
    private var openedID: String?
    private let launchedAt = Date()

    func start() {
        let timer = Timer(timeInterval: 1.5, target: self, selector: #selector(poll), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    // MARK: - Reading

    @objc private func poll() {
        guard !usesSampleData, !busy else { return }
        let canReadMessages = MessagesDatabase.isReadable
        let canReadNotifications = NotificationDatabase.isReadable
        if messagesReadable != canReadMessages {
            messagesReadable = canReadMessages
            // Names only matter once there are messages to label.
            if canReadMessages {
                contacts.load { [weak self] in self?.objectWillChange.send() }
            }
        }
        if notificationsReadable != canReadNotifications { notificationsReadable = canReadNotifications }
        let state: Access = (canReadMessages || canReadNotifications) ? .granted : .denied
        if access != state { access = state }
        guard state == .granted else { return }

        let newMessageSignature = canReadMessages ? MessagesDatabase.signature : ""
        let newNotificationSignature = canReadNotifications ? NotificationDatabase.signature : ""
        let messagesChanged = canReadMessages && newMessageSignature != messageSignature
        let notificationsChanged = canReadNotifications && newNotificationSignature != notificationSignature
        guard messagesChanged || notificationsChanged else { return }
        messageSignature = newMessageSignature
        notificationSignature = newNotificationSignature

        busy = true
        let after = lastRowID
        let oldest = conversations.compactMap { $0.messages.first?.id }.min() ?? 0
        queue.async { [weak self] in
            let messages = messagesChanged ? MessagesDatabase.read(after: after) : nil
            let unread = messagesChanged ? MessagesDatabase.unreadIDs(after: max(0, oldest - 1)) : nil
            let notifications = notificationsChanged ? NotificationDatabase.read() : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if let messages { self.merge(messages, isInitial: after == nil) }
                if let unread { self.applyReadState(unread) }
                if let notifications { self.replace(notifications) }
            }
        }
    }

    private func merge(_ incoming: [RawMessage], isInitial: Bool) {
        guard !incoming.isEmpty else {
            if lastRowID == nil { lastRowID = 0 }
            return
        }
        var updated = conversations
        for raw in incoming {
            if let index = updated.firstIndex(where: { $0.id == raw.chatID }) {
                // Someone may have been added or removed since the last read.
                if !raw.members.isEmpty { updated[index].members = raw.members }
                if !updated[index].messages.contains(where: { $0.id == raw.message.id }) {
                    updated[index].messages.append(raw.message)
                    // Enough history to follow the thread, not the whole archive.
                    if updated[index].messages.count > 40 { updated[index].messages.removeFirst(updated[index].messages.count - 40) }
                }
            } else {
                updated.append(Conversation(
                    id: raw.chatID,
                    name: raw.chatName,
                    identifier: raw.chatIdentifier,
                    isGroup: raw.isGroup,
                    messages: [raw.message],
                    members: raw.members
                ))
            }
        }
        lastRowID = max(lastRowID ?? 0, incoming.map { $0.message.id }.max() ?? 0)
        // Keep the conversations that are actually live.
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        conversations = Array(updated.filter { $0.lastDate > cutoff }.sorted { $0.lastDate > $1.lastDate }.prefix(25))
        refreshUnread()

        guard !isInitial else { return }
        for raw in incoming where !raw.message.isFromMe && !raw.message.isRead {
            guard let conversation = conversations.first(where: { $0.id == raw.chatID }) else { continue }
            var title = displayName(for: conversation)
            if conversation.isGroup, let sender = raw.message.sender {
                title = "\(contacts.name(for: sender) ?? sender) · \(title)"
            }
            onToast?(NotchToast(
                id: "message-\(raw.message.id)",
                target: .inboxItem(itemID(for: conversation)),
                title: title,
                body: raw.message.text,
                icon: AppDirectory.icon(for: InboxModel.messagesBundleID)
            ))
        }
    }

    /// Messages you read in the Messages app should stop counting as unread here too.
    private func applyReadState(_ unread: Set<Int64>) {
        var updated = conversations
        for index in updated.indices {
            for position in updated[index].messages.indices where !updated[index].messages[position].isFromMe {
                updated[index].messages[position].isRead = !unread.contains(updated[index].messages[position].id)
            }
        }
        if updated != conversations { conversations = updated }
        refreshUnread()
    }

    private func replace(_ all: [SystemNotification]) {
        knownNotificationIDs.formUnion(all.filter(InboxModel.isCallStatus).map { $0.id })
        let call = all.filter { InboxModel.isCallStatus($0) && $0.date > Date().addingTimeInterval(-3 * 3600) }.max { $0.date < $1.date }
        if call != activeCall { activeCall = call }
        // Call alerts are status, not news: no pop-up, not in the list.
        let latest = all.filter { !InboxModel.isCallStatus($0) }
        let fresh = latest.filter { !knownNotificationIDs.contains($0.id) }
        knownNotificationIDs.formUnion(latest.map { $0.id })
        if notifications != latest { notifications = latest }
        defer {
            loadedNotifications = true
            refreshUnread()
        }
        // Whatever was already waiting at launch isn't news.
        guard loadedNotifications else {
            seenNotificationIDs.formUnion(latest.map { $0.id })
            return
        }
        let muted = Set(Prefs.shared.mutedApps.map { $0.lowercased() })
        for notification in fresh.reversed() {
            let app = notification.appID.lowercased()
            if muted.contains(app) { continue }
            // Texts are announced from the Messages database, with reply support.
            if messagesReadable, app == InboxModel.messagesBundleID.lowercased() { continue }
            onToast?(NotchToast(
                id: "notification-\(notification.id)",
                target: .inboxItem("notification:\(notification.id)"),
                title: notification.title ?? AppDirectory.name(for: notification.appID),
                body: [notification.title == nil ? nil : notification.subtitle, notification.body].compactMap { $0 }.joined(separator: " — "),
                icon: AppDirectory.icon(for: notification.appID)
            ))
        }
    }

    /// FaceTime, phone and call hand-over alerts. Matched by app, and by the
    /// wording of the hand-over alert in case it comes from a system service.
    static let callApps: Set<String> = [
        "com.apple.facetime", "com.apple.telephonyutilities.callservicesd",
        "com.apple.callservicesd", "com.apple.incallservice", "com.apple.mobilephone",
    ]

    static func isCallStatus(_ notification: SystemNotification) -> Bool {
        if callApps.contains(notification.appID.lowercased()) { return true }
        let text = [notification.title, notification.subtitle, notification.body].compactMap { $0 }.joined(separator: " ").lowercased()
        return text.contains("over to this mac") || text.contains("hand facetime") || text.contains("hand off call")
    }

    /// For smoke tests.
    func setSampleCall(_ call: SystemNotification?) { activeCall = call }

    // MARK: - What the views show

    func displayName(for conversation: Conversation) -> String {
        if let name = conversation.name?.nonEmpty { return name }
        if conversation.isGroup {
            // Everyone in the group, by first name. Recent senders are the
            // fallback when Messages' member list couldn't be read.
            let people = conversation.members.isEmpty
                ? Array(Set(conversation.messages.compactMap { $0.sender }))
                : conversation.members
            let names = people.map { contacts.name(for: $0)?.components(separatedBy: " ").first ?? $0 }.sorted()
            if names.isEmpty { return "Group" }
            // A big group lists its first few and counts the rest, as Messages does.
            if names.count > 5 { return names.prefix(4).joined(separator: ", ") + " +\(names.count - 4)" }
            return names.joined(separator: ", ")
        }
        return contacts.name(for: conversation.identifier) ?? conversation.identifier
    }

    func senderName(_ handle: String) -> String {
        contacts.name(for: handle)?.components(separatedBy: " ").first ?? handle
    }

    func itemID(for conversation: Conversation) -> String {
        "chat:\(conversation.id)"
    }

    func unreadCount(in conversation: Conversation) -> Int {
        let seen = seenRowIDs[conversation.id] ?? 0
        let cutoff = launchedAt.addingTimeInterval(-12 * 3600)
        return conversation.messages.filter { !$0.isFromMe && !$0.isRead && $0.id > seen && $0.date > cutoff }.count
    }

    /// One tab's rows, newest first: texts and email for Inbox, the rest for
    /// Notifications.
    func items(in section: InboxSection) -> [InboxItem] {
        var items: [InboxItem] = []
        for conversation in conversations where section == .inbox {
            guard let last = conversation.messages.last else { continue }
            let id = itemID(for: conversation)
            if dismissedIDs.contains(id + "@\(last.id)") { continue }
            items.append(InboxItem(
                id: id,
                source: .conversation(conversation),
                appID: InboxModel.messagesBundleID,
                title: displayName(for: conversation),
                preview: (last.isFromMe ? "You: " : "") + last.text,
                date: last.date,
                unread: unreadCount(in: conversation) > 0
            ))
        }
        let hideMessages = messagesReadable || usesSampleData
        for notification in notifications {
            let id = "notification:\(notification.id)"
            if dismissedIDs.contains(id) { continue }
            if hideMessages, notification.appID.lowercased() == InboxModel.messagesBundleID.lowercased() { continue }
            if InboxModel.section(for: notification) != section { continue }
            items.append(InboxItem(
                id: id,
                source: .notification(notification),
                appID: notification.appID,
                title: notification.title ?? AppDirectory.name(for: notification.appID),
                preview: [notification.title == nil ? nil : notification.subtitle, notification.body].compactMap { $0 }.joined(separator: " — "),
                date: notification.date,
                unread: !seenNotificationIDs.contains(notification.id)
            ))
        }
        return items.sorted { $0.date > $1.date }
    }

    private func refreshUnread() {
        var total = 0
        for conversation in conversations where unreadCount(in: conversation) > 0 {
            let last = conversation.messages.last?.id ?? 0
            if !dismissedIDs.contains(itemID(for: conversation) + "@\(last)") { total += 1 }
        }
        var other = 0
        let hideMessages = messagesReadable || usesSampleData
        for notification in notifications where !seenNotificationIDs.contains(notification.id) {
            if dismissedIDs.contains("notification:\(notification.id)") || isMuted(notification.appID) { continue }
            if hideMessages, notification.appID.lowercased() == InboxModel.messagesBundleID.lowercased() { continue }
            if InboxModel.section(for: notification) == .inbox { total += 1 } else { other += 1 }
        }
        if unreadTotal != total { unreadTotal = total }
        if unreadNotifications != other { unreadNotifications = other }
    }

    /// For smoke tests: load sample rows as if they had just been read from disk.
    func loadSample(conversations: [Conversation], notifications: [SystemNotification]) {
        usesSampleData = true
        access = .granted
        self.conversations = conversations
        self.notifications = notifications
        refreshUnread()
    }

    /// What Claude Duet has said lately, newest first.
    var duetNotifications: [SystemNotification] {
        notifications.filter { DuetApp.isDuet($0.appID) && !dismissedIDs.contains("notification:\($0.id)") }
    }

    /// Opens Duet and counts its notifications as seen.
    func openDuet() {
        let unseen = duetNotifications.filter { !seenNotificationIDs.contains($0.id) }
        if !unseen.isEmpty {
            seenNotificationIDs.formUnion(unseen.map { $0.id })
            refreshUnread()
            objectWillChange.send()
        }
        DuetApp.open()
    }

    // MARK: - Actions

    /// Whether a row belongs in the Inbox tab's Unread view.
    ///
    /// A text counts while Messages still marks one of its incoming messages
    /// unread and you haven't opened the conversation here since it arrived;
    /// email (a notification) counts until you open it here. Unlike the dot and
    /// the tab-bar badge there's no 12-hour window, so an older text you never
    /// read still shows up.
    ///
    /// The row on show in the detail pane always stays, even though showing it
    /// marks it read: otherwise opening the tab would show the newest unread
    /// row, mark it read, drop it, show the next one, and so on until the list
    /// was empty. It also keeps the list from jumping while you read.
    func belongsInUnread(_ item: InboxItem) -> Bool {
        if item.id == openedID || item.id == selection { return true }
        return awaitsReading(item)
    }

    /// Unread in the sense of `belongsInUnread`, ignoring which row is open.
    func awaitsReading(_ item: InboxItem) -> Bool {
        switch item.source {
        case .conversation(let conversation):
            let seen = seenRowIDs[conversation.id] ?? 0
            return conversation.messages.contains { !$0.isFromMe && !$0.isRead && $0.id > seen }
        case .notification(let notification):
            return !seenNotificationIDs.contains(notification.id)
        }
    }

    /// Call when a row is shown in the detail pane.
    func markSeen(_ item: InboxItem) {
        // Recorded before the row turns read, so the Unread view keeps it.
        openedID = item.id
        switch item.source {
        case .conversation(let conversation):
            let newest = conversation.messages.last?.id ?? 0
            if (seenRowIDs[conversation.id] ?? 0) < newest {
                seenRowIDs[conversation.id] = newest
                refreshUnread()
                objectWillChange.send()
            }
        case .notification(let notification):
            if !seenNotificationIDs.contains(notification.id) {
                seenNotificationIDs.insert(notification.id)
                refreshUnread()
                objectWillChange.send()
            }
        }
    }

    /// Hides a row from TopShelf. macOS offers no way to clear it from Notification Center itself.
    func dismiss(_ item: InboxItem) {
        switch item.source {
        case .conversation(let conversation):
            dismissedIDs.insert(item.id + "@\(conversation.messages.last?.id ?? 0)")
        case .notification:
            dismissedIDs.insert(item.id)
        }
        if selection == item.id { selection = nil }
        refreshUnread()
        objectWillChange.send()
    }

    func send(_ text: String, to conversation: Conversation, completion: @escaping (String?) -> Void) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            completion("Nothing to send")
            return
        }
        if usesSampleData {
            completion(nil)
            return
        }
        sendingTo = conversation.id
        MessagesDatabase.send(message, toChat: conversation.id) { [weak self] problem in
            self?.sendingTo = nil
            // The sent message shows up through the normal database poll a moment later.
            self?.messageSignature = ""
            completion(problem)
        }
    }

    func toggleMute(_ appID: String) {
        var muted = Prefs.shared.mutedApps
        if let index = muted.firstIndex(where: { $0.lowercased() == appID.lowercased() }) {
            muted.remove(at: index)
        } else {
            muted.append(appID)
        }
        Prefs.shared.mutedApps = muted
        objectWillChange.send()
    }

    func isMuted(_ appID: String) -> Bool {
        Prefs.shared.mutedApps.contains { $0.lowercased() == appID.lowercased() }
    }

    // MARK: - Permission helpers

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Shows TopShelf.app in Finder so it can be dragged into the Full Disk Access list.
    func revealApp() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// macOS only applies a new Full Disk Access grant to a fresh launch.
    func relaunch() {
        // The path goes in as an argument ($1), never pasted into the command.
        Shell.run("/bin/sh", ["-c", "sleep 0.8; /usr/bin/open \"$1\"", "sh", Bundle.main.bundleURL.path])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            NSApp.terminate(nil)
        }
    }
}
