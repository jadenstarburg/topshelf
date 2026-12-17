import AppKit
import SwiftUI

/// The Calendar widget at Wide: the same month grid and divider as Calendar &
/// Reminders (`MonthSplit`), and on the right the picked day and the six after
/// it. Events only, no reminders; meetings keep their Join button.
///
/// Only Wide gets the grid. Large is about 225 pt wide inside, and the grid
/// (178 pt) plus the divider (36 pt) would leave the list almost nothing.
struct CalendarMonthView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var model: CalendarModel

    @State private var month = Calendar.current.startOfMonth(for: Date())
    @State private var selected = Calendar.current.startOfDay(for: Date())
    /// The grid's weeks plus the week after the picked day. The model's own
    /// `events` only covers today and tomorrow, so this widget fetches its own.
    @State private var events: [CalEvent] = []

    private let cal = Calendar.current

    var body: some View {
        MonthSplit(state: state, month: $month, selected: $selected, busyDays: busyDays, lockKey: "calendar-split") { listWidth in
            // Ticks every 30 seconds so "In 5 min" and the Join button stay current.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                list(now: context.date, width: listWidth)
            }
        }
        .onAppear(perform: load)
        .onChange(of: month) { _, _ in load() }
        .onChange(of: selected) { _, _ in load() }
        // The calendar model refreshes every minute and on every change; follow it.
        .onChange(of: model.events) { _, _ in load() }
    }

    // MARK: The list

    private struct DayEntry {
        let day: Date
        let allDay: [CalEvent]
        let timed: [CalEvent]
    }

    /// The picked day and the six after it, leaving out empty days, the same
    /// stretch Calendar & Reminders shows.
    private var days: [DayEntry] {
        (0..<7).compactMap { offset -> DayEntry? in
            guard let day = cal.date(byAdding: .day, value: offset, to: selected) else { return nil }
            let on = events.filter { AgendaWidget.event($0, isOn: day) }
            guard !on.isEmpty else { return nil }
            return DayEntry(
                day: day,
                allDay: on.filter(\.isAllDay),
                timed: on.filter { !$0.isAllDay }.sorted { $0.start < $1.start }
            )
        }
    }

    @ViewBuilder
    private func list(now: Date, width: CGFloat) -> some View {
        let days = self.days
        // Today's next meeting gets the big row with Join, as in the smaller sizes.
        let next = days.first { cal.isDateInToday($0.day) }?.timed.first { $0.end > now }
        if days.isEmpty {
            Text("Nothing in the next week")
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(days, id: \.day) { entry in
                        // The day's own title ("TODAY", or the weekday and date
                        // once another day is picked) says which day this is.
                        Text(AgendaWidget.dayTitle(entry.day))
                            .font(.system(size: TextSize.caption, weight: .semibold))
                            .foregroundStyle(Theme.tertiary)
                            .padding(.top, entry.day == days.first?.day ? 0 : 4)
                        if !entry.allDay.isEmpty {
                            Text(entry.allDay.map(\.title).joined(separator: ", "))
                                .font(.system(size: TextSize.caption))
                                .foregroundStyle(Theme.secondary)
                                .lineLimit(1)
                                .help(entry.allDay.map(\.title).joined(separator: "\n"))
                        }
                        ForEach(entry.timed) { event in
                            row(event, now: now, prominent: event.id == next?.id, width: width)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, EdgeFade.height)
            }
            .fadesAtBottom()
            // EventRow sizes itself from the widget's width; here it only has
            // the list's share of it.
            .environment(\.widgetWidth, width)
        }
    }

    private func row(_ event: CalEvent, now: Date, prominent: Bool, width: CGFloat) -> some View {
        let ended = event.end <= now
        // EventRow counts down to the event or says "Now" once it has started.
        // For one already over (earlier today, or a past day picked in the
        // grid) that would read wrong, so it is measured from the distant past
        // instead: it then shows its plain start time and no Join button.
        return EventRow(event: event, now: ended ? .distantPast : now, prominent: prominent, compact: width < 220)
            .opacity(ended ? 0.5 : 1)
    }

    /// Days in the shown month with an event, for the grid's dots.
    private var busyDays: Set<Date> {
        Set(events.map { cal.startOfDay(for: $0.start) })
    }

    private func load() {
        let (start, end) = MonthGrid.loadRange(month: month, selected: selected)
        model.loadRange(from: start, to: end) { found in
            if found != events { events = found }
        }
    }
}
