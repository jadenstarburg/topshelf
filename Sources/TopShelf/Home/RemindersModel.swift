import AppKit
import Combine
import EventKit

struct ReminderItem: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    /// False for "due that day" reminders with no particular time.
    let hasTime: Bool
    let list: String
    let color: NSColor

    func isOverdue(at now: Date) -> Bool {
        guard let due else { return false }
        return hasTime ? due < now : due < Calendar.current.startOfDay(for: now)
    }

    func dueLabel(at now: Date) -> String? {
        guard let due else { return nil }
        let calendar = Calendar.current
        let time = due.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(due) { return hasTime ? time : "Today" }
        if calendar.isDateInTomorrow(due) { return hasTime ? "Tmrw \(time)" : "Tomorrow" }
        if calendar.isDateInYesterday(due) { return "Yesterday" }
        let days = abs(calendar.dateComponents([.day], from: now, to: due).day ?? 0)
        return days < 6
            ? due.formatted(.dateTime.weekday(.abbreviated))
            : due.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// Open reminders from the macOS Reminders app (every list, every account),
/// with check-off and quick add.
final class RemindersModel: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published var access: Access = .unknown
    @Published var items: [ReminderItem] = []

    /// Smoke tests show sample rows instead of your real reminders.
    var usesSampleData = false

    private let store = EKEventStore()
    private var timer: Timer?

    func start(requestIfNeeded: Bool) {
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .EKEventStoreChanged, object: store)
        let timer = Timer(timeInterval: 60, target: self, selector: #selector(reload), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            access = .granted
            reload()
        case .notDetermined:
            if requestIfNeeded { requestAccess() }
        default:
            access = .denied
        }
    }

    func requestAccess() {
        store.requestFullAccessToReminders { [weak self] granted, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.access = granted ? .granted : .denied
                if granted { self.reload() }
            }
        }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func reload() {
        guard access == .granted, !usesSampleData else { return }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        _ = store.fetchReminders(matching: predicate) { [weak self] found in
            var loaded: [ReminderItem] = []
            for reminder in found ?? [] {
                let title: String = reminder.title ?? ""
                guard !title.isEmpty else { continue }
                let components = reminder.dueDateComponents
                let color: NSColor = reminder.calendar?.color ?? NSColor.systemOrange
                loaded.append(ReminderItem(
                    id: reminder.calendarItemIdentifier,
                    title: title,
                    due: components.flatMap { Calendar.current.date(from: $0) },
                    hasTime: components?.hour != nil,
                    list: reminder.calendar?.title ?? "",
                    color: color
                ))
            }
            let sorted = RemindersModel.sorted(loaded)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.items != sorted { self.items = sorted }
            }
        }
    }

    /// Dated reminders first (soonest at the top), then the undated ones.
    static func sorted(_ items: [ReminderItem]) -> [ReminderItem] {
        items.sorted { lhs, rhs in
            switch (lhs.due, rhs.due) {
            case let (left?, right?): return left < right
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }
    }

    func complete(_ item: ReminderItem) {
        items.removeAll { $0.id == item.id }
        guard !usesSampleData, let reminder = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
        } catch {
            NSLog("TopShelf: couldn't complete reminder: %@", error.localizedDescription)
            reload()
        }
    }

    /// Adds to your default Reminders list. A date or time in the text
    /// ("call the vet tomorrow at 3pm") becomes the due date.
    @discardableResult
    func add(_ text: String) -> Bool {
        let parsed = RemindersModel.parse(text)
        guard !parsed.title.isEmpty else { return false }
        if usesSampleData {
            items = RemindersModel.sorted(items + [ReminderItem(id: UUID().uuidString, title: parsed.title, due: parsed.due, hasTime: parsed.hasTime, list: "", color: .systemOrange)])
            return true
        }
        guard access == .granted, let list = store.defaultCalendarForNewReminders() else { return false }
        let reminder = EKReminder(eventStore: store)
        reminder.title = parsed.title
        reminder.calendar = list
        if let due = parsed.due {
            let units: Set<Calendar.Component> = parsed.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
            reminder.dueDateComponents = Calendar.current.dateComponents(units, from: due)
            // An alarm is what makes Reminders notify you at the time.
            if parsed.hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due)) }
        }
        do {
            try store.save(reminder, commit: true)
            reload()
            return true
        } catch {
            NSLog("TopShelf: couldn't add reminder: %@", error.localizedDescription)
            return false
        }
    }

    /// Splits "pay rent friday 9am" into a title and a due date.
    static func parse(_ text: String) -> (title: String, due: Date?, hasTime: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.matches(in: trimmed, options: [], range: NSRange(trimmed.startIndex..., in: trimmed)).last,
              let date = match.date,
              let range = Range(match.range, in: trimmed) else {
            return (trimmed, nil, false)
        }
        let phrase = trimmed[range].lowercased()
        // The detector reports noon for a bare date; only keep a time the text actually gave.
        let mentionsTime = phrase.contains(":") || phrase.contains("am") || phrase.contains("pm")
            || phrase.contains("noon") || phrase.contains("tonight") || phrase.contains("morning")
            || phrase.contains("evening") || phrase.contains(" at ")
        var title = trimmed
        title.removeSubrange(range)
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop a dangling "on" / "at" / "by" left where the date was.
        for filler in [" on", " at", " by", " due"] where title.lowercased().hasSuffix(filler) {
            title = String(title.dropLast(filler.count)).trimmingCharacters(in: .whitespaces)
        }
        if title.isEmpty { title = trimmed }
        return (title, date, mentionsTime)
    }
}
