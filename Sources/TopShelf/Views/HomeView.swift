import AppKit
import SwiftUI

/// Home tab: pages of widgets. The layout lives in `HomeLayout`; this file draws it.
struct HomeView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var layout: HomeLayout
    @ObservedObject var agents: AgentStore
    let model: AppModel

    private let spacing: CGFloat = 8

    var body: some View {
        VStack(spacing: spacing) {
            if let page = layout.currentPage {
                if page.slots.isEmpty {
                    emptyPage
                } else {
                    GeometryReader { proxy in
                        row(for: page, width: proxy.size.width)
                    }
                    .id(page.id)
                    .transition(.opacity)
                }
            }
            if layout.editing {
                EditBar(layout: layout)
            } else if showsAgentStrip {
                AgentStrip(state: state, agents: agents)
            }
        }
        .animation(.easeOut(duration: 0.18), value: layout.pageIndex)
        .animation(.easeOut(duration: 0.18), value: layout.pages)
    }

    /// On pages without the Agents widget, a strip appears only when a session
    /// needs you or has just finished, so it doesn't cost height the rest of the time.
    private var showsAgentStrip: Bool {
        guard let page = layout.currentPage, !page.slots.contains(where: { $0.kind == .agents }) else { return false }
        return agents.sessions.contains { $0.status.needsAttention || $0.unseen }
    }

    private func row(for page: HomePage, width: CGFloat) -> some View {
        let columns = layout.columns(for: page)
        let units = max(columns.reduce(0) { $0 + $1.units }, 1)
        let unit = max(0, width - spacing * CGFloat(max(columns.count - 1, 0))) / units
        return HStack(alignment: .top, spacing: spacing) {
            ForEach(columns) { column in
                VStack(spacing: spacing) {
                    ForEach(column.slots) { slot in
                        WidgetHost(slot: slot, state: state, layout: layout, model: model)
                    }
                    // A lone small widget keeps its half height.
                    if column.slots.count == 1, column.slots[0].size == .small {
                        Color.clear
                    }
                }
                .frame(width: unit * column.units)
            }
        }
    }

    private var emptyPage: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text("This page is empty")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondary)
            if !layout.editing {
                PillButton(title: "Add widgets", symbol: "plus") { layout.editing = true }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Height available inside a widget's padding. Widgets read it to decide how
/// much they can show, so they adapt when the island's max height changes.
private struct WidgetHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 160
}

extension EnvironmentValues {
    var widgetHeight: CGFloat {
        get { self[WidgetHeightKey.self] }
        set { self[WidgetHeightKey.self] = newValue }
    }
}

/// Frames one widget and, in edit mode, lays the move / resize / remove controls over it.
struct WidgetHost: View {
    let slot: WidgetSlot
    @ObservedObject var state: NotchState
    @ObservedObject var layout: HomeLayout
    let model: AppModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        GeometryReader { proxy in
            content
                .environment(\.widgetHeight, max(0, proxy.size.height - 20))
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
            .background(Theme.widget, in: shape)
            .overlay {
                if layout.editing { editOverlay.background(Color.black.opacity(0.6), in: shape) }
            }
            .clipShape(shape)
    }

    /// The one place that maps a widget kind to its view.
    @ViewBuilder private var content: some View {
        switch slot.kind {
        case .music:
            NowPlayingView(model: model.nowPlaying, size: slot.size)
        case .calendar:
            CalendarView(model: model.calendar, size: slot.size)
        case .agents:
            AgentsWidget(state: state, agents: model.agents, size: slot.size)
        case .inbox:
            InboxWidget(state: state, inbox: model.inbox)
        case .duet:
            DuetWidget(inbox: model.inbox, size: slot.size)
        case .reminders:
            RemindersWidget(state: state, reminders: model.reminders, size: slot.size)
        case .timer:
            TimerWidget(timer: model.timer, size: slot.size)
        case .weather:
            WeatherWidget(weather: model.weather, prefs: Prefs.shared, size: slot.size)
        case .clipboard:
            ClipboardWidget(clipboard: model.clipboard, prefs: Prefs.shared, size: slot.size)
        case .shelf:
            ShelfWidget(shelf: model.shelf, size: slot.size) { item in
                model.images.add(urls: [item.url])
                state.tab = .images
            }
        }
    }

    private var editOverlay: some View {
        VStack(spacing: 6) {
            Label(slot.kind.title, systemImage: slot.kind.symbol)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
            HStack(spacing: 2) {
                IconButton(symbol: "chevron.left", size: 11, help: "Move left") { layout.move(slot.id, by: -1) }
                if slot.kind.sizes.count > 1 {
                    PillButton(title: slot.size.label) { layout.cycleSize(slot.id) }
                        .help("Change size")
                }
                IconButton(symbol: "chevron.right", size: 11, help: "Move right") { layout.move(slot.id, by: 1) }
                IconButton(symbol: "trash", size: 11, tint: Theme.danger, help: "Remove") { layout.remove(slot.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown under the widgets while editing: add widgets and manage pages.
struct EditBar: View {
    @ObservedObject var layout: HomeLayout

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(WidgetKind.allCases) { kind in
                    Button {
                        layout.add(kind)
                    } label: {
                        Label(kind.title, systemImage: kind.symbol)
                    }
                    .disabled(!layout.canAdd(kind))
                }
            } label: {
                Label("Add widget", systemImage: "plus")
                    .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 14)

            TextField("Page name", text: Binding(
                get: { layout.currentPage?.name ?? "" },
                set: { layout.renameCurrentPage($0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 11))
            .padding(.horizontal, 8)
            .frame(width: 110, height: 22)
            .background(Theme.card, in: Capsule())

            PillButton(title: "New page", symbol: "plus.rectangle.on.rectangle", action: layout.addPage)
            if layout.pages.count > 1 {
                PillButton(title: "Delete page", symbol: "trash", action: layout.deleteCurrentPage)
            }
            Spacer(minLength: 4)
            PillButton(title: "Done", symbol: "checkmark", tint: Theme.accent) { layout.editing = false }
        }
        .frame(height: 26)
    }
}

/// Page names in the header, plus the button that toggles edit mode.
struct HomePager: View {
    @ObservedObject var layout: HomeLayout

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(layout.pages.enumerated()), id: \.element.id) { index, page in
                let selected = index == layout.pageIndex
                Button {
                    layout.select(index)
                } label: {
                    Text(page.name.isEmpty ? "Page \(index + 1)" : page.name)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(selected ? Color.white : Theme.tertiary)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .frame(maxWidth: 76)
                        .fixedSize(horizontal: true, vertical: false)
                        .background(selected ? Theme.cardStrong : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            IconButton(
                symbol: layout.editing ? "checkmark.circle.fill" : "slider.horizontal.3",
                size: 11,
                tint: layout.editing ? Theme.accent : Theme.secondary,
                help: layout.editing ? "Done editing" : "Edit widgets and pages"
            ) {
                layout.editing.toggle()
            }
        }
    }
}

// MARK: - Now playing

struct NowPlayingView: View {
    @ObservedObject var model: NowPlayingModel
    var size: WidgetSize = .large
    @Environment(\.widgetHeight) private var height

    var body: some View {
        if let track = model.track {
            if size == .large {
                wide(track)
            } else {
                narrow(track)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text("Nothing playing")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Text("Start music or a video in any app")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The artwork with a soft glow in its own color, brighter while playing,
    /// and bars on its corner once it's big enough for them not to look cramped.
    private func artworkButton(_ side: CGFloat) -> some View {
        let playing = model.track?.isPlaying == true
        let tint = model.artworkColor.map { Color(nsColor: $0) }
        return Button(action: model.openPlayer) {
            ArtworkView(image: model.artwork, size: side, corner: 12)
                .overlay(alignment: .bottomTrailing) {
                    if side >= 56 {
                        EqualizerBars(playing: playing, color: .white)
                            .frame(height: 10)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(5)
                            .opacity(playing ? 1 : 0)
                    }
                }
        }
        .buttonStyle(.plain)
        .help("Open the player")
        .shadow(color: (tint ?? .clear).opacity(playing ? 0.7 : 0.3), radius: max(8, side * 0.22))
        .animation(.easeInOut(duration: 0.6), value: playing)
        .animation(.easeInOut(duration: 0.6), value: model.artworkColor)
    }

    private func titles(_ track: Track, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(track.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(height < 150 ? 1 : 2)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
            if !track.artist.isEmpty {
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            if !track.album.isEmpty, alignment != .center {
                Text(track.album)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
            }
        }
    }

    private func controls(_ track: Track) -> some View {
        HStack(spacing: 12) {
            IconButton(symbol: "backward.fill", size: 14, help: "Previous", action: model.previous)
            IconButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 21, help: "Play / Pause", action: model.togglePlayPause)
            IconButton(symbol: "forward.fill", size: 14, help: "Next", action: model.next)
        }
    }

    /// Artwork beside the text: used when the widget is large.
    private func wide(_ track: Track) -> some View {
        // Leave room for the progress bar under the artwork.
        let side = min(100, max(56, height - 42))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                artworkButton(side)
                VStack(alignment: .leading, spacing: 4) {
                    titles(track, alignment: .leading)
                    Spacer(minLength: 0)
                    controls(track)
                }
                .frame(height: side, alignment: .topLeading)
            }
            PlaybackBar(model: model, track: track)
            Spacer(minLength: 0)
        }
    }

    /// Used when the widget is medium: stacked and centred if there's height
    /// for it, otherwise a small cover beside the title.
    @ViewBuilder
    private func narrow(_ track: Track) -> some View {
        if height >= 215 {
            VStack(spacing: 7) {
                artworkButton(84)
                titles(track, alignment: .center)
                controls(track)
                PlaybackBar(model: model, track: track)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    artworkButton(46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                controls(track)
                PlaybackBar(model: model, track: track)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Progress bar you can click or drag to seek.
struct PlaybackBar: View {
    @ObservedObject var model: NowPlayingModel
    let track: Track
    @State private var dragFraction: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = track.duration ?? 0
            let position = track.position(at: context.date) ?? 0
            let live = duration > 0 ? min(1, max(0, position / duration)) : 0
            let fraction = dragFraction ?? live

            VStack(spacing: 4) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule().fill(Color.white.opacity(0.9))
                            .frame(width: max(0, proxy.size.width * fraction))
                    }
                    .frame(height: 5)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard duration > 0, proxy.size.width > 0 else { return }
                                dragFraction = min(1, max(0, value.location.x / proxy.size.width))
                            }
                            .onEnded { _ in
                                if let picked = dragFraction, duration > 0 {
                                    model.seek(to: picked * duration)
                                }
                                dragFraction = nil
                            }
                    )
                }
                .frame(height: 12)

                HStack {
                    Text(Self.clock(fraction * duration))
                    Spacer()
                    Text(duration > 0 ? Self.clock(duration) : "–:––")
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.tertiary)
            }
        }
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - Calendar

struct CalendarView: View {
    @ObservedObject var model: CalendarModel
    var size: WidgetSize = .large
    @Environment(\.widgetHeight) private var height

    var body: some View {
        switch model.access {
        case .granted:
            TimelineView(.periodic(from: .now, by: 30)) { context in
                agenda(now: context.date)
            }
        case .unknown:
            prompt(
                text: "See your next meetings here",
                button: "Allow calendar access",
                action: model.requestAccess
            )
        case .denied:
            prompt(
                text: "Calendar access is off for TopShelf",
                button: "Open Privacy Settings",
                action: model.openPrivacySettings
            )
        }
    }

    private func prompt(text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            PillButton(title: button, action: action)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func agenda(now: Date) -> some View {
        let calendar = Calendar.current
        let upcoming = model.events.filter { !$0.isAllDay && $0.end > now }
        let today = upcoming.filter { calendar.isDate($0.start, inSameDayAs: now) || $0.start <= now }
        let later = upcoming.filter { !calendar.isDate($0.start, inSameDayAs: now) && $0.start > now }
        let allDay = model.events.filter { $0.isAllDay && $0.start <= now && $0.end > now }
        // Header 20, first (prominent) row 46, each further row 42.
        let fits = max(1, 1 + Int((height - 66) / 42))
        let rows = Array((today.isEmpty ? later : today).prefix(fits))

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(today.isEmpty && !later.isEmpty ? "Tomorrow" : "Today")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                if let first = allDay.first {
                    Text(allDay.count > 1 ? "\(first.title) +\(allDay.count - 1)" : first.title)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }
            }
            if rows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                    Text("Nothing else on the calendar")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, event in
                    EventRow(event: event, now: now, prominent: index == 0 && !today.isEmpty, compact: size != .large)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct EventRow: View {
    let event: CalEvent
    let now: Date
    let prominent: Bool
    var compact = false

    private var timing: String {
        if event.start <= now {
            let minutes = max(1, Int(event.end.timeIntervalSince(now) / 60))
            return "Now · \(Self.span(minutes)) left"
        }
        let minutes = Int(event.start.timeIntervalSince(now) / 60)
        if minutes < 60 { return "In \(max(1, minutes)) min" }
        return event.start.formatted(date: .omitted, time: .shortened)
    }

    private static func span(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }

    var body: some View {
        let soon = event.start.timeIntervalSince(now) < 10 * 60
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(nsColor: event.color))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: prominent ? 13 : 12, weight: prominent ? .semibold : .medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(timing)
                        .foregroundStyle(soon ? Theme.attention : Theme.secondary)
                    if prominent, !compact {
                        Text("· \(event.start.formatted(date: .omitted, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(Theme.tertiary)
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let url = event.joinURL, soon || prominent {
                PillButton(title: compact ? "" : "Join", symbol: "video.fill", tint: Theme.accent) {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(.vertical, prominent ? 7 : 4)
        .padding(.horizontal, 8)
        .frame(height: prominent ? 46 : 36)
        .background(prominent ? Theme.card : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Agents at a glance

/// One pill per session; click to jump to the Agents tab.
struct AgentStrip: View {
    @ObservedObject var state: NotchState
    @ObservedObject var agents: AgentStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(agents.sessions) { session in
                    Button {
                        state.tab = .agents
                    } label: {
                        HStack(spacing: 5) {
                            StatusDot(status: session.status, unseen: session.unseen)
                            Text(session.title)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Text(session.status.needsAttention ? session.status.label : session.activity.firstLine)
                                .font(.system(size: 11))
                                .foregroundStyle(session.status.needsAttention ? Theme.attention : Theme.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 170, alignment: .leading)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Theme.card, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 26)
    }
}

struct StatusDot: View {
    let status: AgentStatus
    var unseen = false

    var color: Color {
        switch status {
        case .needsPermission, .needsInput: return Theme.attention
        case .working: return Theme.accent
        case .done: return unseen ? Theme.success : Theme.tertiary
        case .idle: return Theme.tertiary
        }
    }

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }
}
