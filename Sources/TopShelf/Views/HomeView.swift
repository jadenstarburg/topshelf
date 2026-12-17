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
        guard Prefs.shared.agentAlerts, let page = layout.currentPage, !page.slots.contains(where: { $0.kind == .agents }) else { return false }
        return agents.sessions.contains { $0.status.needsAttention || $0.unseen }
    }

    private func row(for page: HomePage, width: CGFloat) -> some View {
        let columns = layout.columns(for: page)
        let units = max(columns.reduce(0) { $0 + $1.units }, 1)
        let unit = max(0, width - spacing * CGFloat(max(columns.count - 1, 0))) / units
        // A page of only half-height widgets already gets a half-height island (see
        // AppModel.pageFit), so they fill it rather than keeping half of it.
        let islandHalved = Prefs.shared.fitIslandToPage && !layout.editing && !Prefs.shared.agentAlerts
            && columns.allSatisfy { $0.slots.count == 1 && $0.slots[0].isStacked }
        return HStack(alignment: .top, spacing: spacing) {
            ForEach(columns) { column in
                VStack(spacing: spacing) {
                    ForEach(column.slots) { slot in
                        WidgetHost(slot: slot, state: state, layout: layout, model: model)
                    }
                    // A lone short widget keeps its half height.
                    if column.slots.count == 1, column.slots[0].isStacked, !islandHalved {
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
                .font(.system(size: TextSize.display, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text("This page is empty")
                .font(.system(size: TextSize.body, weight: .medium))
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

/// The same for width: a Small widget is about 120 pt wide inside, a Wide one 450.
private struct WidgetWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 170
}

extension EnvironmentValues {
    var widgetHeight: CGFloat {
        get { self[WidgetHeightKey.self] }
        set { self[WidgetHeightKey.self] = newValue }
    }
    var widgetWidth: CGFloat {
        get { self[WidgetWidthKey.self] }
        set { self[WidgetWidthKey.self] = newValue }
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
                .environment(\.widgetWidth, max(0, proxy.size.width - 20))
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
            NowPlayingView(model: model.nowPlaying, outputs: model.audioOutputs, size: slot.size)
        case .calendar:
            CalendarView(state: state, model: model.calendar, size: slot.size)
        case .agents:
            AgentsWidget(state: state, agents: model.agents, size: slot.size)
        case .inbox:
            InboxWidget(state: state, inbox: model.inbox)
        case .duet:
            DuetWidget(inbox: model.inbox, size: slot.size)
        case .reminders:
            RemindersWidget(state: state, reminders: model.reminders, size: slot.size, lists: slot.lists) { layout.setLists(slot.id, $0) }
        case .timer:
            TimerWidget(timer: model.timer, size: slot.size)
        case .weather:
            WeatherWidget(weather: model.weather, prefs: Prefs.shared, size: slot.size)
        case .agenda:
            AgendaWidget(state: state, calendar: model.calendar, reminders: model.reminders, size: slot.size)
        case .clipboard:
            ClipboardWidget(clipboard: model.clipboard, prefs: Prefs.shared, size: slot.size)
        case .shelf:
            ShelfWidget(shelf: model.shelf, size: slot.size)
        }
    }

    private var editOverlay: some View {
        VStack(spacing: 6) {
            Label(slot.kind.title, systemImage: slot.kind.symbol)
                .font(.system(size: TextSize.label, weight: .semibold))
                .lineLimit(1)
            HStack(spacing: 2) {
                IconButton(symbol: "chevron.left", size: 11, help: "Move left") { layout.move(slot.id, by: -1) }
                Menu {
                    // Width and half height are separate choices, so any width
                    // can be halved and stack with a partner of the same width.
                    ForEach(WidgetSize.allCases.filter { $0 != .short }, id: \.self) { size in
                        Button {
                            layout.setSize(slot.id, to: size)
                        } label: {
                            if size == slot.width {
                                Label("\(size.label) – \(size.detail)", systemImage: "checkmark")
                            } else {
                                Text("\(size.label) – \(size.detail)")
                            }
                        }
                        .disabled(size != slot.width && !layout.fits(slot.id, as: size))
                    }
                    Divider()
                    Button {
                        layout.setStacked(slot.id, !slot.isStacked)
                    } label: {
                        if slot.isStacked {
                            Label("Half height (stacks with another)", systemImage: "checkmark")
                        } else {
                            Text("Half height (stacks with another)")
                        }
                    }
                    .disabled(!layout.fitsStacked(slot.id, !slot.isStacked))
                } label: {
                    PillButtonLabel(title: slot.width.label + (slot.isStacked ? " · Half" : ""), symbol: "chevron.up.chevron.down")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Change size")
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
                    .font(.system(size: TextSize.label, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 14)

            TextField("Page name", text: Binding(
                get: { layout.currentPage?.name ?? "" },
                set: { layout.renameCurrentPage($0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: TextSize.label))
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
            // Many pages scroll sideways instead of pushing the header (and with
            // it the whole island) wider than its frame.
            ViewThatFits(in: .horizontal) {
                pageRow
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        // Inset by the width of the fade, so the first and last
                        // names sit clear of it when scrolled all the way.
                        pageRow.padding(.horizontal, Self.pageFade)
                    }
                    // Names that don't fit fade out at the edges instead of
                    // being cut mid-letter.
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.pageFade)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.pageFade)
                        }
                    }
                    .defaultScrollAnchor(.trailing)
                    .onChange(of: layout.pageIndex) { _, index in
                        guard layout.pages.indices.contains(index) else { return }
                        withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(layout.pages[index].id) }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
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

    /// Width of the fade at each end of the page names when they scroll.
    private static let pageFade: CGFloat = 12

    private var pageRow: some View {
        HStack(spacing: 2) {
            ForEach(Array(layout.pages.enumerated()), id: \.element.id) { index, page in
                pageButton(page, index: index).id(page.id)
            }
        }
    }

    private func pageButton(_ page: HomePage, index: Int) -> some View {
        let selected = index == layout.pageIndex
        return Button {
            layout.select(index)
        } label: {
            Text(page.name.isEmpty ? "Page \(index + 1)" : page.name)
                .font(.system(size: TextSize.caption, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(selected ? Color.white : Theme.tertiary)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .frame(maxWidth: 76)
                .fixedSize(horizontal: true, vertical: false)
                .background(selected ? Theme.cardStrong : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle(hover: .capsule))
    }
}

// MARK: - Now playing

/// Now Playing, laid out like a phone's lock-screen player: artwork, title and
/// artist with bars in the album's color; a progress bar with elapsed and
/// remaining time either side; then the controls, with the sound output on the
/// right. Clicking the output swaps the controls for a list of outputs.
struct NowPlayingView: View {
    @ObservedObject var model: NowPlayingModel
    @ObservedObject var outputs: AudioOutputModel
    var size: WidgetSize = .large
    @Environment(\.widgetHeight) private var height
    @Environment(\.widgetWidth) private var width
    @State private var choosingOutput = false

    /// Narrow and medium widgets (say, beside the wide calendar) stack instead:
    /// the artwork across the top, the title under it, then a slim bar and the
    /// controls. Short ones keep the side-by-side layout, which needs less height.
    private var stacked: Bool { width < 300 && size != .short && height >= 120 }

    var body: some View {
        if let track = model.track {
            if choosingOutput {
                outputList
            } else if stacked {
                stackedLayout(track)
            } else {
                sideBySide(track)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text("Nothing playing")
                    .font(.system(size: TextSize.body, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Text("Start music or a video in any app")
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.tertiary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func stackedLayout(_ track: Track) -> some View {
        let tint = model.artworkColor.map { Color(nsColor: $0) }
        // Everything under the artwork takes about 92 pt; the artwork gets the rest.
        let artHeight = max(36, height - 92)
        return VStack(alignment: .leading, spacing: 6) {
            Button(action: model.openPlayer) {
                ZStack(alignment: .bottomTrailing) {
                    if let image = model.artwork {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: width, height: artHeight)
                            .clipped()
                    } else {
                        (tint ?? Theme.cardStrong)
                            .overlay(Image(systemName: "music.note").font(.system(size: 22, weight: .medium)).foregroundStyle(Theme.secondary))
                    }
                    EqualizerBars(playing: track.isPlaying, color: .white)
                        .frame(height: 12)
                        .padding(6)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                }
                .frame(width: width, height: artHeight)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle(hover: .none))
            .help("Open the player")
            .shadow(color: (tint ?? .clear).opacity(track.isPlaying ? 0.5 : 0.2), radius: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(track.title)
                    .font(.system(size: TextSize.headline, weight: .bold))
                    .lineLimit(1)
                Text(track.artist.isEmpty ? " " : track.artist)
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
            PlaybackBar(model: model, track: track, showsTimes: width >= 200)
            // Four equal slots, so the row never outgrows a narrow widget.
            HStack(spacing: 0) {
                slot("backward.fill", 13, "Previous", model.previous)
                slot(track.isPlaying ? "pause.fill" : "play.fill", 19, "Play / Pause", model.togglePlayPause)
                slot("forward.fill", 13, "Next", model.next)
                slot(outputs.current?.symbol ?? "speaker.wave.2", 12, "Sound output: \(outputs.current?.name ?? "unknown")") {
                    outputs.refresh()
                    choosingOutput = true
                }
            }
        }
    }

    private func slot(_ symbol: String, _ size: CGFloat, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle())
        .help(help)
    }

    private func outputButton(size: CGFloat) -> some View {
        IconButton(symbol: outputs.current?.symbol ?? "speaker.wave.2", size: size, help: "Sound output: \(outputs.current?.name ?? "unknown")") {
            outputs.refresh()
            choosingOutput = true
        }
    }

    private func sideBySide(_ track: Track) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                heading(track)
                Spacer(minLength: 0)
                PlaybackBar(model: model, track: track, showsTimes: width >= 220)
                controls(track)
            }
    }

    private var artworkSide: CGFloat { size == .large && height >= 150 ? 58 : 46 }

    private func heading(_ track: Track) -> some View {
        HStack(alignment: .top, spacing: 12) {
            artworkButton(artworkSide)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.system(size: size == .large ? 16 : 14, weight: .bold))
                    .lineLimit(1)
                if !track.artist.isEmpty {
                    Text(track.artist)
                        .font(.system(size: size == .large ? 14 : 12))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
            Spacer(minLength: 4)
            EqualizerBars(playing: track.isPlaying, color: model.artworkColor.map { Color(nsColor: $0) } ?? Theme.secondary)
                .frame(height: 14)
                .padding(.top, 6)
        }
    }

    /// The artwork with a soft glow in its own color, brighter while playing.
    private func artworkButton(_ side: CGFloat) -> some View {
        let playing = model.track?.isPlaying == true
        let tint = model.artworkColor.map { Color(nsColor: $0) }
        return Button(action: model.openPlayer) {
            ArtworkView(image: model.artwork, size: side, corner: 12)
        }
        .buttonStyle(IslandButtonStyle(hover: .none))
        .help("Open the player")
        .shadow(color: (tint ?? .clear).opacity(playing ? 0.7 : 0.3), radius: max(8, side * 0.22))
        .animation(.easeInOut(duration: 0.6), value: playing)
        .animation(.easeInOut(duration: 0.6), value: model.artworkColor)
    }

    @ViewBuilder
    private func controls(_ track: Track) -> some View {
        if width < 130 {
            // A half-height Small widget is too narrow for the full row of
            // buttons (it would push past its column), so it gets the same
            // equal slots the stacked layout uses, minus the player list.
            HStack(spacing: 0) {
                slot("backward.fill", 13, "Previous", model.previous)
                slot(track.isPlaying ? "pause.fill" : "play.fill", 19, "Play / Pause", model.togglePlayPause)
                slot("forward.fill", 13, "Next", model.next)
            }
        } else {
            fullControls(track)
        }
    }

    private func fullControls(_ track: Track) -> some View {
        HStack(spacing: 0) {
            IconButton(symbol: "list.bullet", size: 14, help: "Open the player", action: model.openPlayer)
            Spacer(minLength: 4)
            IconButton(symbol: "backward.fill", size: 18, help: "Previous", action: model.previous)
            Spacer(minLength: 4)
            IconButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 24, help: "Play / Pause", action: model.togglePlayPause)
            Spacer(minLength: 4)
            IconButton(symbol: "forward.fill", size: 18, help: "Next", action: model.next)
            Spacer(minLength: 4)
            outputButton(size: 14)
        }
    }

    /// Every sound output; the current one is ticked. Picking one switches
    /// and goes back to the controls.
    private var outputList: some View {
        VStack(spacing: 4) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 3) {
                    ForEach(outputs.outputs) { output in
                        let selected = output.id == outputs.currentID
                        Button {
                            outputs.select(output)
                            choosingOutput = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: output.symbol)
                                    .font(.system(size: TextSize.body, weight: .medium))
                                    .frame(width: 18)
                                Text(output.name)
                                    .font(.system(size: TextSize.body, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: TextSize.headline))
                                    .foregroundStyle(selected ? Color.white : Theme.tertiary)
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                            .background(selected ? Theme.cardStrong : Theme.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandButtonStyle(hover: .rounded(9)))
                    }
                }
            }
            Button {
                choosingOutput = false
            } label: {
                Text("Done")
                    .font(.system(size: TextSize.label, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle())
        }
        .transition(.opacity)
    }
}

/// Elapsed time, a thick bar you can drag to seek, and time remaining.
struct PlaybackBar: View {
    @ObservedObject var model: NowPlayingModel
    let track: Track
    /// Elapsed and remaining either side; off in a narrow widget.
    var showsTimes = true
    @State private var dragFraction: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = track.duration ?? 0
            let position = track.position(at: context.date) ?? 0
            let live = duration > 0 ? min(1, max(0, position / duration)) : 0
            let fraction = dragFraction ?? live

            HStack(spacing: 10) {
                if showsTimes {
                    Text(Self.clock(fraction * duration))
                        .frame(minWidth: 30, alignment: .leading)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.15))
                        Capsule().fill(Color.white.opacity(dragFraction == nil ? 0.75 : 0.95))
                            .frame(width: max(0, proxy.size.width * fraction))
                    }
                    .frame(height: dragFraction == nil ? 7 : 9)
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
                    .animation(.snappy(duration: 0.15), value: dragFraction == nil)
                }
                .frame(height: 14)
                if showsTimes {
                    Text(duration > 0 ? "−" + Self.clock(duration - fraction * duration) : "–:––")
                        .frame(minWidth: 34, alignment: .trailing)
                }
            }
            .font(.system(size: TextSize.label, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.secondary)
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
    @ObservedObject var state: NotchState
    @ObservedObject var model: CalendarModel
    var size: WidgetSize = .large
    @Environment(\.widgetHeight) private var height

    var body: some View {
        switch model.access {
        case .granted:
            if size == .wide {
                // Wide has room for the month beside the list (CalendarMonthView.swift).
                CalendarMonthView(state: state, model: model)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    agenda(now: context.date)
                }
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
                .font(.system(size: TextSize.display, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text(text)
                .font(.system(size: TextSize.body))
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
                    .font(.system(size: TextSize.label, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                if let first = allDay.first {
                    Text(allDay.count > 1 ? "\(first.title) +\(allDay.count - 1)" : first.title)
                        .font(.system(size: TextSize.caption))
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
                        .font(.system(size: TextSize.body))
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
    @Environment(\.widgetWidth) private var width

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
        // In a Small (narrow) widget the Join button moves onto the timing line,
        // so the title keeps the full width.
        let narrow = width < 160
        let join = (soon || prominent) ? event.joinURL : nil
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
                    if prominent, !compact, !narrow {
                        Text("· \(event.start.formatted(date: .omitted, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(Theme.tertiary)
                    }
                    if narrow, let url = join {
                        Spacer(minLength: 2)
                        Button { CalendarModel.join(event, url: url) } label: {
                            Image(systemName: "video.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 14)
                                .background(Theme.accent, in: Capsule())
                        }
                        .buttonStyle(IslandButtonStyle(hover: .capsule))
                        .help("Join")
                    }
                }
                .font(.system(size: TextSize.caption, weight: .medium))
                .lineLimit(1)
            }
            Spacer(minLength: narrow ? 0 : 4)
            if !narrow, let url = join {
                PillButton(title: compact ? "" : "Join", symbol: "video.fill", tint: Theme.accent) {
                    CalendarModel.join(event, url: url)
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
                                .font(.system(size: TextSize.label, weight: .semibold))
                                .lineLimit(1)
                            Text(session.status.needsAttention ? session.status.label : session.activity.firstLine)
                                .font(.system(size: TextSize.label))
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
                    .buttonStyle(IslandButtonStyle(hover: .capsule))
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
