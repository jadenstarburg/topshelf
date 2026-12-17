import AppKit
import Combine
import EventKit

/// A meeting the notch is counting down to: its start, or its end once it's on.
struct MeetingCountdown: Equatable {
    let event: CalEvent
    let inProgress: Bool
    /// The left ear is a Join button: from `meetingLead` before the start until
    /// you join, swipe it away, or the meeting ends. Joining late keeps it there
    /// (with "Now" in the other ear) rather than letting it slip away.
    var joinLive = false
    var target: Date { inProgress ? event.end : event.start }
}

struct CalEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: NSColor
    let location: String?
    /// Zoom / Meet / Teams / Webex link found on the event, if any.
    let joinURL: URL?
    let calendarID: String
}

struct CalSource: Identifiable, Equatable {
    let id: String
    let title: String
    let color: NSColor
}

/// Reads the calendars configured in the macOS Calendar app (iCloud, Google,
/// Exchange, ...) through EventKit.
final class CalendarModel: NSObject, ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published var access: Access = .unknown
    @Published var events: [CalEvent] = []
    @Published var calendars: [CalSource] = []

    private let store = EKEventStore()
    private let queue = DispatchQueue(label: "topshelf.calendar", qos: .utility)
    private var timer: Timer?
    private var cancellable: AnyCancellable?

    /// How long before a meeting with a video link the ear turns into a Join button.
    static let meetingLead: TimeInterval = 2 * 60
    /// How long before an event the collapsed notch starts counting down to it.
    static let countdownLead: TimeInterval = 15 * 60

    /// What the collapsed notch (or pill) counts down to: the end of the video
    /// meeting you're in, or else the start of one within `countdownLead`, and
    /// whether its Join button is up. Kept current by `refreshNextMeeting`.
    @Published private(set) var nextMeeting: MeetingCountdown?

    /// Meetings (by `announcementKey`) whose Join button is done with: you
    /// joined, or swiped it away. Only kept while TopShelf runs.
    private(set) var settledMeetings = Set<String>()

    func refreshNextMeeting(now: Date = Date()) {
        let next = CalendarModel.meetingEars(in: events, at: now, settled: settledMeetings)
        if next != nextMeeting { nextMeeting = next }
    }

    /// You joined this meeting (or dismissed its Join button): the ears go back
    /// to counting down.
    func settle(_ event: CalEvent) {
        settle(key: CalendarModel.announcementKey(event))
    }

    func settle(key: String) {
        guard !settledMeetings.contains(key) else { return }
        settledMeetings.insert(key)
        refreshNextMeeting()
    }

    /// Posted when a Join button anywhere in TopShelf is clicked; the object is
    /// the meeting's `announcementKey`. AppModel listens and settles it, so the
    /// notch's own Join button goes away.
    static let joinedNotification = Notification.Name("TopShelfMeetingJoined")

    /// What every Join button does: open the meeting link and tell the notch
    /// you've joined, so its Join button stands down.
    static func join(_ event: CalEvent, url: URL) {
        NSWorkspace.shared.open(url)
        NotificationCenter.default.post(name: joinedNotification, object: announcementKey(event))
    }

    /// What the ears show, worked out from the calendar alone so it can be
    /// tested without the UI. `settled` holds the `announcementKey`s of
    /// meetings already joined or dismissed.
    ///
    /// A meeting whose Join is live (from `meetingLead` before its start to its
    /// end, not settled) wins over everything, even the end countdown of a
    /// meeting you're already in: the one you haven't joined yet is the one
    /// you could miss. With several live, the latest to start (the one you're
    /// most likely heading into). Otherwise the plain countdown (`nextMeeting`).
    static func meetingEars(in events: [CalEvent], at now: Date, settled: Set<String>) -> MeetingCountdown? {
        let live = events.filter { event in
            !event.isAllDay && event.joinURL != nil
                && now >= event.start.addingTimeInterval(-meetingLead)
                && now < event.end
                && !settled.contains(announcementKey(event))
        }
        if let event = live.max(by: { $0.start < $1.start }) {
            return MeetingCountdown(event: event, inProgress: event.start <= now, joinLive: true)
        }
        return nextMeeting(in: events, at: now)
    }

    /// Only meetings with a video link count (the owner asked: a run or a
    /// dentist visit doesn't need a countdown). Declined and cancelled meetings
    /// never do (they're filtered on load). A meeting in progress wins over the
    /// next one; with two overlapping, the one ending first.
    static func nextMeeting(in events: [CalEvent], at now: Date) -> MeetingCountdown? {
        let video = events.filter { !$0.isAllDay && $0.joinURL != nil }
        if let current = video.filter({ $0.start <= now && $0.end > now }).min(by: { $0.end < $1.end }) {
            return MeetingCountdown(event: current, inProgress: true)
        }
        return video
            .filter { $0.start > now && $0.start <= now.addingTimeInterval(countdownLead) }
            .min { $0.start < $1.start }
            .map { MeetingCountdown(event: $0, inProgress: false) }
    }

    /// Keyed on id and start, so a meeting that moves gets its Join button back.
    static func announcementKey(_ event: CalEvent) -> String {
        "\(event.id)@\(Int(event.start.timeIntervalSince1970))"
    }

    /// "Zoom", "Meet", ... from a join link's address.
    static func serviceName(for url: URL) -> String? {
        let host = url.host?.lowercased() ?? ""
        let services = [("zoom.us", "Zoom"), ("meet.google.com", "Meet"), ("teams.microsoft.com", "Teams"),
                        ("teams.live.com", "Teams"), ("webex.com", "Webex"), ("whereby.com", "Whereby"), ("around.co", "Around")]
        return services.first { host == $0.0 || host.hasSuffix("." + $0.0) }?.1
    }

    /// Smoke tests show sample events instead of your real calendar.
    var usesSampleData = false

    /// How far ahead to look. Today plus tomorrow keeps the list relevant.
    private let daysAhead = 2

    func start(requestIfNeeded: Bool) {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(storeChanged),
            name: .EKEventStoreChanged,
            object: store
        )
        let timer = Timer(timeInterval: 60, target: self, selector: #selector(storeChanged), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Re-filter when the user hides or shows a calendar in Settings.
        cancellable = Prefs.shared.$hiddenCalendarIDs.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.reload() }
        }

        switch EKEventStore.authorizationStatus(for: .event) {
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
        store.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.access = granted ? .granted : .denied
                if granted { self.reload() }
            }
        }
    }

    /// Opens System Settings at the Calendars privacy pane.
    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func storeChanged() {
        reload()
    }

    func reload() {
        guard access == .granted else { return }
        let hidden = Set(Prefs.shared.hiddenCalendarIDs)
        let store = self.store
        let daysAhead = self.daysAhead
        queue.async { [weak self] in
            let allCalendars = store.calendars(for: .event)
            let sources = allCalendars
                .map { calendar -> CalSource in
                    let color: NSColor = calendar.color ?? NSColor.systemBlue
                    return CalSource(id: calendar.calendarIdentifier, title: calendar.title, color: color)
                }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

            let visible = allCalendars.filter { !hidden.contains($0.calendarIdentifier) }
            let startOfDay = Calendar.current.startOfDay(for: Date())
            let end = Calendar.current.date(byAdding: .day, value: daysAhead, to: startOfDay) ?? startOfDay.addingTimeInterval(172_800)
            let events = CalendarModel.fetch(store: store, calendars: visible, from: startOfDay, to: end)
            let loaded = events
            DispatchQueue.main.async {
                guard let self else { return }
                if self.calendars != sources { self.calendars = sources }
                if self.events != loaded { self.events = loaded }
            }
        }
    }

    /// Events between two dates in the calendars you haven't hidden, for the
    /// month view. Answers on the main queue.
    func loadRange(from start: Date, to end: Date, completion: @escaping ([CalEvent]) -> Void) {
        guard access == .granted, !usesSampleData else {
            completion(events.filter { $0.end > start && $0.start < end })
            return
        }
        let hidden = Set(Prefs.shared.hiddenCalendarIDs)
        let store = self.store
        queue.async {
            let visible = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
            let found = CalendarModel.fetch(store: store, calendars: visible, from: start, to: end)
            DispatchQueue.main.async { completion(found) }
        }
    }

    /// Reads events from EventKit, skipping cancelled ones and meetings you declined.
    private static func fetch(store: EKEventStore, calendars: [EKCalendar], from start: Date, to end: Date) -> [CalEvent] {
        guard !calendars.isEmpty else { return [] }
        var events: [CalEvent] = []
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        for event in store.events(matching: predicate) {
            let me = event.attendees?.first(where: { $0.isCurrentUser })
            if me?.participantStatus == .declined || event.status == .canceled { continue }
            guard let start: Date = event.startDate, let finish: Date = event.endDate else { continue }
            let identifier: String = event.eventIdentifier ?? UUID().uuidString
            let title: String = event.title ?? ""
            let color: NSColor = event.calendar?.color ?? NSColor.systemBlue
            let calendarID: String = event.calendar?.calendarIdentifier ?? ""
            events.append(CalEvent(
                id: "\(identifier)@\(start.timeIntervalSince1970)",
                title: title.nonEmpty ?? "(No title)",
                start: start,
                end: finish,
                isAllDay: event.isAllDay,
                color: color,
                location: event.location?.nonEmpty,
                joinURL: CalendarModel.joinURL(for: event),
                calendarID: calendarID
            ))
        }
        return events.sorted { $0.start < $1.start }
    }

    private static let meetingPattern = try? NSRegularExpression(
        pattern: #"https?://[^\s<>"']*(zoom\.us/(j|my|w)/|meet\.google\.com/|teams\.microsoft\.com/|teams\.live\.com/meet|webex\.com/|whereby\.com/|around\.co/)[^\s<>"']*"#,
        options: [.caseInsensitive]
    )

    private static func joinURL(for event: EKEvent) -> URL? {
        let haystacks = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }
        for text in haystacks {
            let range = NSRange(text.startIndex..., in: text)
            for match in meetingPattern?.matches(in: text, options: [], range: range) ?? [] {
                if let found = Range(match.range, in: text),
                   let url = URL(string: String(text[found])),
                   isMeetingLink(url) {
                    return url
                }
            }
        }
        return nil
    }

    /// The link's real address must be the meeting service itself. Anyone can
    /// send you an invite, and "https://bad.example/zoom.us/j/1" contains
    /// "zoom.us/j/" too; without this it would get a genuine-looking Join button.
    static func isMeetingLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        let services = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "around.co"]
        return services.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}
