import AppKit
import SwiftUI

/// Calendar & Reminders: a month grid on the left (when the widget is Wide) and,
/// on the right, the next seven days from the picked day with events and
/// reminders together. The + adds a reminder in plain words ("call the vet
/// tomorrow at 3pm"), the same way the Reminders widget does.
struct AgendaWidget: View {
    @ObservedObject var state: NotchState
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var reminders: RemindersModel
    let size: WidgetSize

    @State private var month = Calendar.current.startOfMonth(for: Date())
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var events: [CalEvent] = []
    @State private var adding = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private let cal = Calendar.current

    /// Short (half height) has no room for the month's name above the list.
    private var compact: Bool { size == .short }

    var body: some View {
        Group {
            if calendar.access == .denied && reminders.access == .denied {
                VStack(spacing: 6) {
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(.system(size: TextSize.title, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                    Text("Allow Calendars and Reminders in Privacy settings")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                    PillButton(title: "Privacy Settings…", action: calendar.openPrivacySettings)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if size == .wide {
                MonthSplit(state: state, month: $month, selected: $selected, busyDays: busyDays, onAdd: startAdding) { _ in
                    agendaColumn
                }
            } else {
                agendaColumn
            }
        }
        .onAppear(perform: load)
        .onChange(of: month) { _, _ in load() }
        .onChange(of: selected) { _, _ in load() }
        // The calendar model refreshes every minute and on every change; follow it.
        .onChange(of: calendar.events) { _, _ in load() }
        .onChange(of: draft) { _, _ in updateLock() }
        .onChange(of: focused) { _, _ in updateLock() }
        .onDisappear { state.setLock("agenda", false) }
    }

    // MARK: The list

    private var agendaColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            if size != .wide || adding {
                if size != .wide, !compact {
                    HStack {
                        Text(selected.formatted(.dateTime.month(.wide)).uppercased())
                            .font(.system(size: TextSize.label, weight: .bold))
                            .foregroundStyle(Theme.danger)
                        Spacer()
                        IconButton(symbol: "plus", size: 11, help: "Add a reminder", action: startAdding)
                    }
                }
                if adding {
                    TextField("Add a reminder: \"call vet tomorrow 3pm\"", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: TextSize.label))
                        .focused($focused)
                        .onSubmit(add)
                        .onExitCommand { adding = false; draft = "" }
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            let days = agendaDays
            if days.isEmpty {
                Text("Nothing in the next week")
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(days, id: \.day) { entry in
                            Text(Self.dayTitle(entry.day))
                                .font(.system(size: TextSize.caption, weight: .semibold))
                                .foregroundStyle(Theme.tertiary)
                                .padding(.top, entry.day == days.first?.day ? 0 : 4)
                            ForEach(entry.rows) { row in
                                switch row {
                                case .event(let event): eventRow(event)
                                case .reminder(let item): reminderRow(item)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, EdgeFade.height)
                }
                .fadesAtBottom()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            // In Short the add button shares the first line ("TODAY") instead
            // of taking a line of its own, so a whole row fits underneath.
            if compact, !adding {
                IconButton(symbol: "plus", size: 11, help: "Add a reminder", action: startAdding)
                    .offset(y: -6)
            }
        }
    }

    private func eventRow(_ event: CalEvent) -> some View {
        let color = Color(nsColor: event.color)
        return HStack(spacing: 7) {
            Capsule().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: TextSize.label, weight: .semibold))
                    .lineLimit(1)
                Text(event.isAllDay ? "All day" : "\(event.start.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(color.opacity(0.9))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .help(event.location.map { "\(event.title)\n\($0)" } ?? event.title)
    }

    private func reminderRow(_ item: ReminderItem) -> some View {
        HStack(spacing: 7) {
            Button {
                reminders.complete(item)
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: TextSize.body))
                    .foregroundStyle(Color(nsColor: item.color))
            }
            .buttonStyle(IslandButtonStyle(hover: .circle, outset: 3))
            .help("Mark as done")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: TextSize.label, weight: .medium))
                    .lineLimit(1)
                if let due = item.due, item.hasTime {
                    Text(due.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(item.isOverdue(at: Date()) ? Theme.danger : Theme.tertiary)
                } else if item.isOverdue(at: Date()) {
                    Text("Overdue")
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.danger)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
    }

    // MARK: What goes where

    enum Row: Identifiable {
        case event(CalEvent)
        case reminder(ReminderItem)

        var id: String {
            switch self {
            case .event(let event): return "e:" + event.id
            case .reminder(let item): return "r:" + item.id
            }
        }
    }

    struct DayEntry {
        let day: Date
        /// Events and reminders together, in time order: all-day events and
        /// reminders without a time first.
        let rows: [Row]
    }

    /// The picked day and the six after it, leaving out empty days. Overdue
    /// reminders count as today's when today is the picked day.
    private var agendaDays: [DayEntry] {
        let today = cal.startOfDay(for: Date())
        return (0..<7).compactMap { offset -> DayEntry? in
            guard let day = cal.date(byAdding: .day, value: offset, to: selected) else { return nil }
            let dayEvents = events.filter { Self.event($0, isOn: day) }
            let dayReminders = reminders.items.filter { item in
                guard let due = item.due else { return false }
                if cal.isDate(due, inSameDayAs: day) { return true }
                return day == today && due < today
            }
            guard !dayEvents.isEmpty || !dayReminders.isEmpty else { return nil }
            let timed: [(Date, Row)] = dayEvents.map { ($0.isAllDay ? .distantPast : $0.start, .event($0)) }
                + dayReminders.map { item in
                    let due = item.due ?? day
                    // Overdue and untimed reminders lead the day.
                    return (item.hasTime && due >= day ? due : .distantPast, .reminder(item))
                }
            let rows = timed.enumerated()
                .sorted { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }
                .map { $0.element.1 }
            return DayEntry(day: day, rows: rows)
        }
    }

    /// All-day events cover every day they span; timed ones belong to the day
    /// they start.
    static func event(_ event: CalEvent, isOn day: Date) -> Bool {
        event.isAllDay
            ? event.start <= day && event.end > day
            : Calendar.current.isDate(event.start, inSameDayAs: day)
    }

    /// Days in the shown month with an event or a reminder, for the grid's dots.
    private var busyDays: Set<Date> {
        var days = Set(events.map { cal.startOfDay(for: $0.start) })
        for item in reminders.items { if let due = item.due { days.insert(cal.startOfDay(for: due)) } }
        return days
    }

    /// Also titles the Calendar widget's days at Wide, so both read the same.
    static func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        let week = cal.component(.weekOfYear, from: day)
        if cal.isDateInToday(day) { return "TODAY (WK. \(week))" }
        if cal.isDateInTomorrow(day) { return "TOMORROW (WK. \(week))" }
        return "\(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)).uppercased()) (WK. \(week))"
    }

    // MARK: Loading and adding

    /// Fetches the whole grid's six weeks plus the week after the picked day.
    private func load() {
        let (start, end) = MonthGrid.loadRange(month: month, selected: selected)
        calendar.loadRange(from: start, to: end) { found in
            if found != events { events = found }
        }
    }

    private func startAdding() {
        adding = true
        DispatchQueue.main.async { focused = true }
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            adding = false
            return
        }
        if reminders.add(text) {
            draft = ""
            adding = false
        } else {
            NSSound.beep()
        }
    }

    /// Keep the island open while a reminder is half-typed.
    private func updateLock() {
        state.setLock("agenda", focused || !draft.isEmpty)
    }
}

/// The month grid, the draggable divider and, to the right, whatever list the
/// widget shows for the picked day. Calendar & Reminders and the Calendar
/// widget both use it at Wide, so they share one saved grid width
/// (`Prefs.agendaGridWidth`) and line up exactly when they sit on one page.
struct MonthSplit<Content: View>: View {
    @ObservedObject var state: NotchState
    @Binding var month: Date
    @Binding var selected: Date
    let busyDays: Set<Date>
    /// The grid's + button; nil hides it (the Calendar widget can't add events).
    var onAdd: (() -> Void)? = nil
    /// Keeps the island open mid-drag. Each widget passes its own, so one
    /// widget going away never releases the other's lock.
    var lockKey = "agenda-split"
    /// The list beside the grid. It gets the width left over for it, for rows
    /// that change their layout when space is tight.
    @ViewBuilder let content: (CGFloat) -> Content

    @Environment(\.widgetWidth) private var widgetWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Watched so a width saved by dragging in one widget moves the other too.
    @ObservedObject private var prefs = Prefs.shared
    /// Width of the grid while a drag or spring-back is in progress. nil means
    /// "use the saved width". It can sit past the limits (the rubber band).
    @State private var liveGridWidth: CGFloat?
    /// Width when the drag was grabbed, so the grid follows the pointer 1:1.
    @State private var dragStartWidth: CGFloat?
    @State private var inDetent = false

    var body: some View {
        // The width is the owner's choice (drag the handle), not the island's
        // height: a taller island makes the month taller, and the list keeps
        // the rest.
        let gridWidth = liveGridWidth ?? limited(CGFloat(prefs.agendaGridWidth))
        HStack(alignment: .top, spacing: 12) {
            MonthGrid(month: $month, selected: $selected, busyDays: busyDays, onAdd: onAdd)
                .frame(width: gridWidth)
            SplitHandle(
                onDrag: dragChanged,
                onEnd: dragEnded,
                onReset: resetWidth
            )
            content(max(0, widgetWidth - Self.splitChrome - gridWidth))
        }
        .onDisappear { state.setLock(lockKey, false) }
    }

    // MARK: Dragging the split

    private static var minGrid: CGFloat { 154 }
    private static var maxGrid: CGFloat { 300 }
    private static var minList: CGFloat { 150 }
    /// The handle's 12 pt hit area plus the HStack's two 12 pt gaps.
    private static var splitChrome: CGFloat { 12 + 12 * 2 }
    private static var detentRange: CGFloat { 5 }

    /// The widest grid this widget can hold while the list keeps its minimum.
    /// A narrow island can push this below the 154 minimum; then the minimum
    /// wins, since the grid cannot get smaller than its seven columns.
    private var upperLimit: CGFloat {
        let room = widgetWidth - Self.splitChrome - Self.minList
        return max(Self.minGrid, min(Self.maxGrid, room))
    }

    /// A width forced into what fits right now. The saved value is left alone,
    /// so a narrow island does not permanently shrink the owner's choice.
    private func limited(_ width: CGFloat) -> CGFloat {
        min(upperLimit, max(Self.minGrid, width))
    }

    /// Past a limit the grid gives a little, with more resistance the further
    /// it is pulled, instead of stopping dead.
    private func rubberBanded(_ width: CGFloat) -> CGFloat {
        let low = Self.minGrid, high = upperLimit
        let dimension: CGFloat = 60
        func give(_ over: CGFloat) -> CGFloat { over * dimension * 0.55 / (dimension + 0.55 * abs(over)) }
        if width < low { return low + give(width - low) }
        if width > high { return high + give(width - high) }
        return width
    }

    private var settle: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 1)
    }

    private func dragChanged(_ translation: CGFloat) {
        if dragStartWidth == nil {
            dragStartWidth = liveGridWidth ?? limited(CGFloat(prefs.agendaGridWidth))
            state.setLock(lockKey, true)
        }
        var width = (dragStartWidth ?? MonthGrid.width) + translation
        // Snap to the default when close, with one tick on arriving.
        let near = abs(width - MonthGrid.width) <= Self.detentRange
            && MonthGrid.width >= Self.minGrid && MonthGrid.width <= upperLimit
        if near {
            width = MonthGrid.width
            if !inDetent, Prefs.shared.hapticOnOpen {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        inDetent = near
        // No animation while dragging: the grid stays under the pointer.
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { liveGridWidth = rubberBanded(width) }
        // The saved width is written once, when the drag ends. Saving on every
        // movement would redraw everything that watches the preferences.
    }

    private func dragEnded() {
        let final = limited(liveGridWidth ?? CGFloat(prefs.agendaGridWidth))
        prefs.agendaGridWidth = Double(final)
        withAnimation(settle) { liveGridWidth = final }
        finishDrag()
        // Hand control back to the saved width once the spring has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if dragStartWidth == nil { liveGridWidth = nil }
        }
    }

    private func resetWidth() {
        prefs.agendaGridWidth = Double(MonthGrid.width)
        withAnimation(settle) { liveGridWidth = limited(MonthGrid.width) }
        finishDrag()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if dragStartWidth == nil { liveGridWidth = nil }
        }
    }

    private func finishDrag() {
        dragStartWidth = nil
        inDetent = false
        state.setLock(lockKey, false)
    }
}

/// The month grid: weekday letters, six weeks of days, today in a red circle,
/// the picked day highlighted, a dot under days with something on.
struct MonthGrid: View {
    @Binding var month: Date
    @Binding var selected: Date
    let busyDays: Set<Date>
    /// nil leaves the + out of the header.
    var onAdd: (() -> Void)? = nil

    @Environment(\.widgetHeight) private var height

    private let cal = Calendar.current

    /// Height for the header and weekday letters above the weeks.
    private static let chrome: CGFloat = 18 + 11 + 2 * 3

    /// The grid is always this wide. A taller island (Settings > Max height)
    /// makes the month taller, never wider.
    static let width: CGFloat = 178

    /// The circle behind today and the picked day. The numbers and this circle
    /// stay one size whatever the island's height.
    private static let dayCircle: CGFloat = 20

    /// Each week's row takes its share of the widget's height, so a taller
    /// island puts more air between the weeks rather than bigger numbers.
    private func rowHeight(weeks: Int) -> CGFloat {
        let rows = max(1, CGFloat(weeks))
        return max(18, ((height - MonthGrid.chrome - (rows - 1)) / rows).rounded(.down))
    }

    /// Only shrinks, and only when the rows are tighter than the circle.
    private func diameter(weeks: Int) -> CGFloat { min(rowHeight(weeks: weeks), MonthGrid.dayCircle) }

    var body: some View {
        let weeks = weeksShown
        let row = rowHeight(weeks: weeks)
        let circle = diameter(weeks: weeks)
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(month.formatted(.dateTime.month(.wide)).uppercased())
                    .font(.system(size: TextSize.label, weight: .bold))
                    .foregroundStyle(Theme.danger)
                    .lineLimit(1)
                if let onAdd {
                    IconButton(symbol: "plus.circle.fill", size: 12, help: "Add a reminder", action: onAdd)
                }
                Spacer(minLength: 0)
                IconButton(symbol: "chevron.left", size: 10, help: "Previous month") { shift(-1) }
                IconButton(symbol: "chevron.right", size: 10, help: "Next month") { shift(1) }
            }
            .frame(height: 18)
            HStack(spacing: 0) {
                ForEach(Array(weekdayLetters.enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .font(.system(size: TextSize.caption, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            let start = MonthGrid.gridStart(for: month)
            // Changing month: the old weeks fade out as the new ones fade in, on
            // top of each other, so the numbers don't just snap.
            ZStack(alignment: .top) {
                VStack(spacing: 1) {
                    ForEach(0..<weeks, id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { weekday in
                                if let day = cal.date(byAdding: .day, value: week * 7 + weekday, to: start) {
                                    dayCell(day, circle: circle)
                                }
                            }
                        }
                        .frame(height: row)
                    }
                }
                .id(month)
                .transition(.opacity)
            }
            .animation(.easeOut(duration: 0.15), value: month)
        }
        .contentShape(Rectangle())
        // A two-finger swipe could page months, but horizontal swipes already
        // page Home, so months move with the arrows only.
    }

    private func dayCell(_ day: Date, circle: CGFloat) -> some View {
        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = cal.isDateInToday(day)
        let isSelected = cal.isDate(day, inSameDayAs: selected)
        return Button {
            selected = cal.startOfDay(for: day)
            if !inMonth { month = cal.startOfMonth(for: day) }
        } label: {
            ZStack {
                if isToday {
                    Circle().fill(Theme.danger)
                } else if isSelected {
                    Circle().fill(Color.white.opacity(0.16))
                }
                Text("\(cal.component(.day, from: day))")
                    .font(.system(size: TextSize.label, weight: isToday || isSelected ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(isToday ? Color.white : (inMonth ? Color.white.opacity(0.85) : Theme.tertiary.opacity(0.7)))
            }
            .frame(width: circle, height: circle)
            .overlay(alignment: .bottom) {
                if busyDays.contains(cal.startOfDay(for: day)), !isToday {
                    Circle().fill(Theme.secondary).frame(width: 2.5, height: 2.5).offset(y: 2)
                }
            }
            // The whole cell takes the click, however far apart the weeks are;
            // only the day's own circle lights up under the pointer.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle(hover: .disc(circle)))
    }

    /// Only the weeks this month touches (four to six), so the grid stays short.
    private var weeksShown: Int {
        let start = MonthGrid.gridStart(for: month)
        let first = cal.startOfMonth(for: month)
        let lead = cal.dateComponents([.day], from: start, to: first).day ?? 0
        let length = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        return Int((Double(lead + length) / 7).rounded(.up))
    }

    private func shift(_ months: Int) {
        if let next = cal.date(byAdding: .month, value: months, to: month) { month = next }
    }

    /// M T W T F S S, starting on your first day of the week.
    private var weekdayLetters: [String] {
        let letters = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(letters[first...] + letters[..<first])
    }

    /// What a widget with a grid needs fetched: the grid's six weeks plus the
    /// week after the picked day (which can fall past the grid).
    static func loadRange(month: Date, selected: Date) -> (Date, Date) {
        let cal = Calendar.current
        let gridStart = gridStart(for: month)
        let gridEnd = cal.date(byAdding: .day, value: 42, to: gridStart) ?? gridStart
        let agendaEnd = cal.date(byAdding: .day, value: 7, to: selected) ?? selected
        return (min(gridStart, selected), max(gridEnd, agendaEnd))
    }

    /// The first day shown: the start of the week holding the 1st of the month.
    static func gridStart(for month: Date) -> Date {
        let cal = Calendar.current
        let first = cal.startOfMonth(for: month)
        let weekday = cal.component(.weekday, from: first)
        let back = (weekday - cal.firstWeekday + 7) % 7
        return cal.date(byAdding: .day, value: -back, to: first) ?? first
    }
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? startOfDay(for: date)
    }
}


/// The draggable line between the month and the list. It draws a thin line but
/// takes a wider strip of pointer, so it is easy to grab.
struct SplitHandle: View {
    /// Horizontal distance from where the drag began.
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void
    let onReset: () -> Void

    @State private var hovering = false
    @State private var dragging = false
    /// Whether this handle currently has the resize cursor pushed.
    @State private var cursorPushed = false

    private var bright: Bool { hovering || dragging }

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(bright ? 0.3 : 0.08))
            .frame(width: bright ? 2 : 1)
            .animation(.easeOut(duration: 0.12), value: bright)
            .frame(width: 12)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // The panel is rarely the key window, so also set the cursor
            // ourselves rather than relying on cursor rects.
            .onHover { inside in
                hovering = inside
                setCursor(inside || dragging)
            }
            .gesture(
                // Measured against the screen, not this handle: the handle moves
                // with the drag, and distances measured from a moving view
                // jitter and fall behind the pointer.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        dragging = true
                        setCursor(true)
                        onDrag(value.translation.width)
                    }
                    .onEnded { _ in
                        dragging = false
                        setCursor(hovering)
                        onEnd()
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { onReset() })
            // If the widget goes away mid-hover, never leave the arrows behind.
            .onDisappear { setCursor(false) }
    }

    private func setCursor(_ on: Bool) {
        if on, !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !on, cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}
