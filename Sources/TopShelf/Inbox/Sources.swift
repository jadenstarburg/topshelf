import AppKit
import Contacts
import Foundation

// The two places macOS keeps what TopShelf's Inbox shows. Neither has a public
// API; both are local SQLite files that need Full Disk Access to read:
//   notifications: ~/Library/Group Containers/group.com.apple.usernoted/db2/db
//   messages:      ~/Library/Messages/chat.db
// Apple can change either without notice. If the Inbox goes quiet after a macOS
// update, the queries and decoders in this file are where to look.

// MARK: - System notifications

struct SystemNotification: Identifiable, Equatable {
    let id: String
    let appID: String
    let title: String?
    let subtitle: String?
    let body: String?
    let date: Date

    var headline: String { title ?? subtitle ?? AppDirectory.name(for: appID) }
    var text: String { [title == nil ? nil : subtitle, body].compactMap { $0 }.joined(separator: " — ") }
}

enum NotificationDatabase {
    static let url = Paths.home.appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")

    static var isReadable: Bool {
        FileHandle(forReadingAtPath: url.path) != nil
    }

    /// Changes whenever macOS writes a notification.
    static var signature: String {
        FileWatch.signature(of: [url.path, url.path + "-wal"])
    }

    /// Everything Notification Center is currently holding, newest first.
    /// Returns nil when the database can't be read (usually: no Full Disk Access).
    static func read() -> [SystemNotification]? {
        // usernoted keeps the live file open, so work on a private copy.
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("TopShelf-notifications", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("db")
        for suffix in ["", "-wal", "-shm"] {
            let target = URL(fileURLWithPath: copy.path + suffix)
            try? fileManager.removeItem(at: target)
            let source = URL(fileURLWithPath: url.path + suffix)
            if suffix.isEmpty {
                do { try fileManager.copyItem(at: source, to: target) } catch { return nil }
            } else {
                try? fileManager.copyItem(at: source, to: target)
            }
        }
        guard let database = SQLiteDB(path: copy.path, writable: true) else { return nil }

        var found: [SystemNotification] = []
        let ok = database.query("""
            SELECT r.data, r.uuid, r.delivered_date, a.identifier
            FROM record r LEFT JOIN app a ON a.app_id = r.app_id
            ORDER BY r.delivered_date DESC LIMIT 150
            """) { row in
            guard let data = row[0].data,
                  let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return }
            let request = plist["req"] as? [String: Any] ?? [:]
            guard let appID = (plist["app"] as? String) ?? row[3].string else { return }
            let rawID = (plist["uuid"] as? Data) ?? row[1].data
            let id = rawID.map { $0.map { String(format: "%02x", $0) }.joined() } ?? UUID().uuidString
            func text(_ key: String) -> String? { (request[key] as? String)?.nonEmpty }
            let seconds = row[2].double ?? (plist["date"] as? Double) ?? Date().timeIntervalSinceReferenceDate
            found.append(SystemNotification(
                id: id,
                appID: appID,
                title: text("titl"),
                subtitle: text("subt"),
                body: text("body"),
                date: Date(timeIntervalSinceReferenceDate: seconds)
            ))
        }
        return ok ? found : nil
    }
}

// MARK: - Messages

struct ChatMessage: Identifiable, Equatable {
    let id: Int64
    let text: String
    let isFromMe: Bool
    let date: Date
    /// Phone number or email of whoever sent it (nil for your own messages).
    let sender: String?
    var isRead: Bool
}

struct Conversation: Identifiable, Equatable {
    /// Messages' own chat identifier; replies are addressed to it.
    let id: String
    var name: String?
    let identifier: String
    let isGroup: Bool
    var messages: [ChatMessage]
    /// Everyone in a group chat (their phone numbers or emails), from Messages'
    /// own member list. Used to name a group that has no name of its own.
    var members: [String] = []

    var lastDate: Date { messages.last?.date ?? .distantPast }
}

/// One row out of chat.db, before it is filed into a conversation.
struct RawMessage {
    let message: ChatMessage
    let chatID: String
    let chatName: String?
    let chatIdentifier: String
    let isGroup: Bool
    /// The group's full member list; empty for one-to-one chats.
    var members: [String] = []
}

enum MessagesDatabase {
    static let url = Paths.home.appendingPathComponent("Library/Messages/chat.db")

    static var isReadable: Bool {
        FileHandle(forReadingAtPath: url.path) != nil
    }

    static var signature: String {
        FileWatch.signature(of: [url.path, url.path + "-wal"])
    }

    /// Messages newer than `after` (or the latest few hundred when `after` is nil), oldest first.
    static func read(after: Int64?) -> [RawMessage]? {
        guard let database = SQLiteDB(path: url.path) else { return nil }
        var found: [RawMessage] = []
        let ok = database.query("""
            SELECT m.ROWID, m.text, m.attributedBody, m.is_from_me, m.date, m.is_read, h.id,
                   c.guid, c.display_name, c.chat_identifier, c.style,
                   m.associated_message_type, m.item_type, m.cache_has_attachments
            FROM message m
            JOIN chat_message_join j ON j.message_id = m.ROWID
            JOIN chat c ON c.ROWID = j.chat_id
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE m.ROWID > ?1
            ORDER BY m.ROWID DESC LIMIT 300
            """, arguments: [after ?? 0]) { row in
            guard let rowID = row[0].int, let chatID = row[7].string else { return }
            // Skip tapbacks ("Liked ...") and group housekeeping rows.
            let association = row[11].int ?? 0
            if (2000...3999).contains(association) || (row[12].int ?? 0) != 0 { return }

            var text = row[1].string?.nonEmpty ?? row[2].data.flatMap(decodeAttributedBody) ?? ""
            // U+FFFC marks where an attachment sits in the text.
            text = text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                guard (row[13].int ?? 0) != 0 else { return }
                text = "Attachment"
            }

            let fromMe = (row[3].int ?? 0) != 0
            let raw = row[4].double ?? 0
            // Stored as nanoseconds since 2001 on modern macOS, seconds on old ones.
            let seconds = raw > 100_000_000_000 ? raw / 1_000_000_000 : raw
            found.append(RawMessage(
                message: ChatMessage(
                    id: rowID,
                    text: text,
                    isFromMe: fromMe,
                    date: Date(timeIntervalSinceReferenceDate: seconds),
                    sender: fromMe ? nil : row[6].string,
                    isRead: fromMe || (row[5].int ?? 0) != 0
                ),
                chatID: chatID,
                chatName: row[8].string?.nonEmpty,
                chatIdentifier: row[9].string ?? chatID,
                isGroup: (row[10].int ?? 45) == 43
            ))
        }
        guard ok else { return nil }
        // A group's members come from Messages' member list, not from who
        // happened to write recently: otherwise a quiet member never shows in
        // the group's name, and a group where one person wrote looks like them alone.
        let groups = Set(found.filter { $0.isGroup }.map { $0.chatID })
        if !groups.isEmpty {
            var members: [String: [String]] = [:]
            _ = database.query("""
                SELECT c.guid, h.id
                FROM chat c
                JOIN chat_handle_join j ON j.chat_id = c.ROWID
                JOIN handle h ON h.ROWID = j.handle_id
                WHERE c.style = 43
                """, arguments: []) { row in
                guard let guid = row[0].string, groups.contains(guid), let handle = row[1].string else { return }
                if members[guid]?.contains(handle) != true { members[guid, default: []].append(handle) }
            }
            for index in found.indices {
                found[index].members = members[found[index].chatID] ?? []
            }
        }
        return found.reversed()
    }

    /// Row ids of incoming messages Messages itself still counts as unread.
    static func unreadIDs(after: Int64) -> Set<Int64>? {
        guard let database = SQLiteDB(path: url.path) else { return nil }
        var ids = Set<Int64>()
        let ok = database.query(
            "SELECT ROWID FROM message WHERE is_from_me = 0 AND is_read = 0 AND ROWID > ?1",
            arguments: [after]
        ) { row in
            if let id = row[0].int { ids.insert(id) }
        }
        return ok ? ids : nil
    }

    /// Since macOS 13 the `text` column is usually empty and the body lives in
    /// `attributedBody`, an NSAttributedString in Apple's old "typedstream"
    /// archive format. The characters are the first NSString in the archive:
    /// a `+` marker, a length, then UTF-8 bytes.
    static func decodeAttributedBody(_ blob: Data) -> String? {
        let bytes = [UInt8](blob)
        for anchor in ["NSMutableString", "NSString"] {
            let pattern = Array(anchor.utf8)
            guard let start = firstIndex(of: pattern, in: bytes) else { continue }
            if let text = extract(from: bytes, after: start + pattern.count) { return text }
        }
        return nil
    }

    private static func firstIndex(of pattern: [UInt8], in bytes: [UInt8]) -> Int? {
        guard !pattern.isEmpty, bytes.count >= pattern.count else { return nil }
        for index in 0...(bytes.count - pattern.count) where bytes[index] == pattern[0] {
            if Array(bytes[index..<(index + pattern.count)]) == pattern { return index }
        }
        return nil
    }

    private static func extract(from bytes: [UInt8], after start: Int) -> String? {
        guard start < bytes.count, let marker = bytes[start...].firstIndex(of: 0x2B) else { return nil }
        var cursor = marker + 1
        guard cursor < bytes.count else { return nil }
        var length = Int(bytes[cursor])
        // Lengths over 127 are written as a tag byte plus a little-endian integer.
        let widths: [UInt8: Int] = [0x81: 2, 0x82: 4, 0x83: 8]
        if let width = widths[bytes[cursor]] {
            guard cursor + width < bytes.count else { return nil }
            length = 0
            for offset in 0..<width {
                length |= Int(bytes[cursor + 1 + offset]) << (8 * offset)
            }
            cursor += width
        }
        cursor += 1
        // Compared this way round on purpose: a damaged message can claim a length
        // near the largest number there is, and adding that to `cursor` would
        // crash the app rather than just fail the check.
        guard length > 0, length <= bytes.count - cursor else { return nil }
        return String(decoding: bytes[cursor..<(cursor + length)], as: UTF8.self)
    }

    /// Sends through the Messages app, which picks iMessage, SMS or RCS itself.
    static func send(_ text: String, toChat chatID: String, completion: @escaping (String?) -> Void) {
        let script = """
        on run argv
            set theBody to item 1 of argv
            set theChat to item 2 of argv
            tell application "Messages"
                send theBody to (first chat whose id is theChat)
            end tell
            return "ok"
        end run
        """
        Shell.appleScript(script, arguments: [text, chatID], timeout: 25) { result in
            if result.ok {
                completion(nil)
            } else if result.stderr.contains("-1743") {
                completion("Allow TopShelf to control Messages in System Settings > Privacy & Security > Automation")
            } else {
                completion(result.stderr.firstLine.nonEmpty ?? "Messages couldn't send that")
            }
        }
    }
}

// MARK: - Helpers

enum FileWatch {
    /// Size and modification time of some files, as a cheap "did anything change" check.
    static func signature(of paths: [String]) -> String {
        paths.map { path -> String in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return "-" }
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes[.size] as? Int) ?? 0
            return "\(modified):\(size)"
        }.joined(separator: "|")
    }
}

/// App names and icons by bundle identifier. Main thread only.
enum AppDirectory {
    private static var names: [String: String] = [:]
    private static var icons: [String: NSImage] = [:]

    private static func location(of bundleID: String) -> URL? {
        // System senders look like "_system_center_:com.apple.something".
        let cleaned = bundleID.components(separatedBy: ":").last ?? bundleID
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: cleaned)
    }

    static func name(for bundleID: String) -> String {
        if let known = names[bundleID] { return known }
        var name = bundleID.components(separatedBy: ".").last?.capitalized ?? bundleID
        if let url = location(of: bundleID) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        names[bundleID] = name
        return name
    }

    static func icon(for bundleID: String) -> NSImage? {
        if let known = icons[bundleID] { return known }
        guard let url = location(of: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }

    static func open(_ bundleID: String) {
        guard let url = location(of: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}

/// Turns phone numbers and emails into names from your Contacts.
final class ContactsDirectory {
    private var names: [String: String] = [:]
    private let lock = NSLock()

    /// Asks for Contacts access if needed, then builds the lookup table.
    func load(completion: @escaping () -> Void) {
        let store = CNContactStore()
        store.requestAccess(for: .contacts) { granted, _ in
            guard granted else {
                DispatchQueue.main.async(execute: completion)
                return
            }
            let found = Box([String: String]())
            let keys = [
                CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
                CNContactPhoneNumbersKey, CNContactEmailAddressesKey,
            ] as [CNKeyDescriptor]
            let request = CNContactFetchRequest(keysToFetch: keys)
            try? store.enumerateContacts(with: request) { contact, _ in
                let person = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                let name = person.isEmpty ? contact.organizationName : person
                guard !name.isEmpty else { return }
                for phone in contact.phoneNumbers {
                    found.value[ContactsDirectory.normalize(phone.value.stringValue)] = name
                }
                for email in contact.emailAddresses {
                    found.value[ContactsDirectory.normalize(email.value as String)] = name
                }
            }
            self.lock.lock()
            self.names = found.value
            self.lock.unlock()
            DispatchQueue.main.async(execute: completion)
        }
    }

    func name(for handle: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return names[ContactsDirectory.normalize(handle)]
    }

    /// "+1 (555) 123-4567" and "5551234567" should find the same person.
    static func normalize(_ handle: String) -> String {
        let trimmed = handle.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.contains("@") { return trimmed }
        let digits = trimmed.filter(\.isNumber)
        if digits.count >= 10 { return String(digits.suffix(10)) }
        return digits.isEmpty ? trimmed : digits
    }
}
