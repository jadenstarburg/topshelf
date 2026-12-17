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
    /// EventKit identifier of the list this reminder is in, so a widget can
    /// show only the lists it was told to.
    let listID: String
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

/// One list in the Reminders app, for the widget's list picker.
struct ReminderList: Identifiable, Equatable {
    let id: String
    let title: String
    let color: NSColor
}

/// Open reminders from the macOS Reminders app (every list, every account),
/// with check-off and quick add.
final class RemindersModel: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published var access: Access = .unknown
    @Published var items: [ReminderItem] = []
    /// Every Reminders list, sorted by name.
    @Published var lists: [ReminderList] = []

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
        reloadLists()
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
                    listID: reminder.calendar?.calendarIdentifier ?? "",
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

    /// Reads the list of Reminders lists. Runs on the main thread like the
    /// rest of the store's non-fetch calls; it is a quick in-memory read.
    private func reloadLists() {
        let found = store.calendars(for: .reminder)
            .map { ReminderList(id: $0.calendarIdentifier, title: $0.title, color: $0.color ?? NSColor.systemOrange) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.lists != found { self.lists = found }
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

    /// Adds to your default Reminders list, or to `listID` when given and
    /// still there. A date or time in the text
    /// ("call the vet tomorrow at 3pm") becomes the due date.
    @discardableResult
    func add(_ text: String, listID: String? = nil) -> Bool {
        let parsed = RemindersModel.parse(text)
        guard !parsed.title.isEmpty else { return false }
        if usesSampleData {
            items = RemindersModel.sorted(items + [ReminderItem(id: UUID().uuidString, title: parsed.title, due: parsed.due, hasTime: parsed.hasTime, list: lists.first { $0.id == listID }?.title ?? "", listID: listID ?? "", color: lists.first { $0.id == listID }?.color ?? .systemOrange)])
            return true
        }
        let chosen = listID.flatMap { store.calendar(withIdentifier: $0) }
        guard access == .granted, let list = chosen ?? store.defaultCalendarForNewReminders() else { return false }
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
