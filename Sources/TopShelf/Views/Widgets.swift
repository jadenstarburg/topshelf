import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Widgets that only exist on the Home tab. Each takes the models it needs plus
// the `WidgetSize` it was given, and decides for itself how much to show.

// MARK: - Agents

struct AgentsWidget: View {
    @ObservedObject var state: NotchState
    @ObservedObject var agents: AgentStore
    let size: WidgetSize

    var body: some View {
        if agents.sessions.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "terminal")
                    .font(.system(size: TextSize.title, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text("No agents running")
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(agents.sessions) { session in
                        Button {
                            state.tab = .agents
                        } label: {
                            HStack(spacing: 7) {
                                StatusDot(status: session.status, unseen: session.unseen)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(session.title)
                                        .font(.system(size: TextSize.body, weight: .semibold))
                                        .lineLimit(1)
                                    Text(session.status.needsAttention ? session.status.label : session.activity.firstLine)
                                        .font(.system(size: TextSize.caption))
                                        .foregroundStyle(session.status.needsAttention ? Theme.attention : Theme.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandButtonStyle(outset: 3))
                    }
                }
            }
        }
    }
}

// MARK: - Timer

struct TimerRing: View {
    let progress: Double
    var lineWidth: CGFloat = 6
    var tint: Color = Theme.accent

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, 1 - progress))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// The timer: a big orange readout, a ruler of minutes you drag sideways to set
/// the length (each tick a minute, a label every five), and a Start pill. While
/// it runs the ruler slides back toward zero under the centre marker. The gear
/// swaps the ruler for quick presets.
struct TimerWidget: View {
    @ObservedObject var timer: TimerModel
    let size: WidgetSize
    @Environment(\.widgetHeight) private var height
    @Environment(\.widgetWidth) private var width
    @State private var showPresets = false

    static let orange = Color(nsColor: .systemOrange)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let remaining = timer.remaining(at: context.date)
            let done = timer.phase == .finished
            let readout = Text(done ? "Done" : TimerModel.clock(timer.phase == .idle ? timer.duration : remaining))
                .monospacedDigit()
                .foregroundStyle(done ? Theme.success : TimerWidget.orange)
                .contentTransition(.numericText(countsDown: true))
                // Shrinks rather than wrapping in a narrow widget.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if size == .short || height < 110, width < 130 {
                // Half height and narrow (a stacked Small): side by side the time
                // and its button both get cut off, so the time sits on top.
                VStack(spacing: 4) {
                    readout.font(.system(size: TextSize.title, weight: .semibold))
                    buttons
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if size == .short || height < 110 {
                HStack(spacing: 10) {
                    readout.font(.system(size: TextSize.display, weight: .semibold))
                    Spacer(minLength: 0)
                    buttons
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    readout
                        .font(.system(size: size == .medium ? 30 : 38, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if showPresets && timer.phase == .idle {
                        presets.frame(height: 40)
                    } else {
                        MinuteRuler(
                            minutes: timer.phase == .idle ? timer.duration / 60 : remaining / 60,
                            editable: timer.phase == .idle,
                            onChange: { timer.setMinutes($0) }
                        )
                        .frame(height: 40)
                    }
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
    }

    private var presets: some View {
        HStack(spacing: 4) {
            ForEach(TimerModel.presets, id: \.self) { minutes in
                let selected = Int(timer.duration) == minutes * 60
                PillButton(title: "\(minutes)m", tint: selected ? TimerWidget.orange.opacity(0.85) : Theme.cardStrong) {
                    timer.setMinutes(minutes)
                    showPresets = false
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 6) {
            switch timer.phase {
            case .idle:
                startPill("Start Timer", action: timer.start)
            case .running:
                startPill("Pause", action: timer.pause)
                IconButton(symbol: "arrow.counterclockwise", size: 12, tint: Theme.secondary, help: "Reset", action: timer.reset)
            case .paused:
                startPill("Resume", action: timer.resume)
                IconButton(symbol: "arrow.counterclockwise", size: 12, tint: Theme.secondary, help: "Reset", action: timer.reset)
            case .finished:
                startPill("Again", action: timer.reset)
            }
            if timer.phase == .idle, size != .short, height >= 110 {
                IconButton(symbol: "gearshape.fill", size: 13, tint: showPresets ? TimerWidget.orange : Theme.secondary, help: "Presets") {
                    showPresets.toggle()
                }
            }
        }
    }

    private func startPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: TextSize.body, weight: .semibold))
                .foregroundStyle(.white)
                // A half-height Small timer leaves the pill little room; shrink, don't wrap.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(TimerWidget.orange, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle(hover: .capsule))
    }
}

/// A horizontal ruler of minutes. The value under the orange centre line is the
/// timer's length; drag left for more, right for less, a tick per minute.
struct MinuteRuler: View {
    let minutes: Double
    let editable: Bool
    let onChange: (Int) -> Void
    @State private var dragStart: Double?

    private let spacing: CGFloat = 7

    var body: some View {
        Canvas { context, size in
            let centre = size.width / 2
            let first = Int((minutes - Double(centre / spacing)).rounded(.down)) - 1
            let last = Int((minutes + Double(centre / spacing)).rounded(.up)) + 1
            for minute in max(0, first)...max(0, last) {
                let x = centre + CGFloat(Double(minute) - minutes) * spacing
                let major = minute % 5 == 0
                let tick = Path(CGRect(x: x - 0.5, y: size.height - (major ? 16 : 9), width: 1, height: major ? 16 : 9))
                context.fill(tick, with: .color(.white.opacity(major ? 0.7 : 0.3)))
                if major {
                    context.draw(
                        Text("\(minute)").font(.system(size: TextSize.caption, weight: .medium).monospacedDigit()).foregroundColor(Theme.tertiary),
                        at: CGPoint(x: x, y: 6)
                    )
                }
            }
            let marker = Path(roundedRect: CGRect(x: centre - 1, y: 12, width: 2, height: size.height - 12), cornerRadius: 1)
            context.fill(marker, with: .color(TimerWidget.orange))
        }
        // Fade the ends so the ruler reads as a dial turning under the marker.
        .mask(LinearGradient(stops: [
            .init(color: .clear, location: 0), .init(color: .black, location: 0.2),
            .init(color: .black, location: 0.8), .init(color: .clear, location: 1),
        ], startPoint: .leading, endPoint: .trailing))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    guard editable else { return }
                    let start = dragStart ?? minutes
                    if dragStart == nil { dragStart = start }
                    let picked = Int((start - Double(value.translation.width / spacing)).rounded())
                    if picked != Int(minutes.rounded()), picked >= 1 {
                        onChange(picked)
                        // A light tick on the trackpad for each minute.
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
                .onEnded { _ in dragStart = nil }
        )
        .help(editable ? "Drag to set the length" : "")
    }
}

// MARK: - Weather

struct WeatherWidget: View {
    @ObservedObject var weather: WeatherModel
    @ObservedObject var prefs: Prefs
    let size: WidgetSize
    @Environment(\.widgetHeight) private var height

    /// Large and Wide show the full set and a row of hours (Wide shows more of them).
    private var isBig: Bool { size == .large || size == .wide }

    private func degrees(_ value: Double) -> String {
        "\(Int(value.rounded()))°"
    }

    var body: some View {
        if let now = weather.snapshot {
            VStack(alignment: .leading, spacing: size == .short ? 3 : 7) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: WeatherModel.symbol(code: now.code, isDay: now.isDay))
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: size == .short ? 22 : 28))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(degrees(now.temperature))
                            .font(.system(size: size == .short ? 22 : 28, weight: .semibold))
                        Text(WeatherModel.summary(code: now.code))
                            .font(.system(size: TextSize.label, weight: .medium))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                // The city is the first thing to go when a small widget is short on height.
                if size != .short || height >= 62 {
                    Text(prefs.weatherCity)
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let high = now.high, let low = now.low {
                        Label("\(degrees(high)) / \(degrees(low))", systemImage: "thermometer.medium")
                    }
                    if let chance = now.precipitation {
                        Label("\(chance)%", systemImage: "drop.fill")
                    }
                    if isBig {
                        Label("Feels \(degrees(now.feelsLike))", systemImage: "figure.run")
                        Label("\(Int(now.wind.rounded())) \(prefs.weatherCelsius ? "km/h" : "mph")", systemImage: "wind")
                    }
                }
                .font(.system(size: TextSize.caption, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)

                if (size == .medium || size == .narrow) {
                    HStack(spacing: 8) {
                        Label("Feels \(degrees(now.feelsLike))", systemImage: "figure.run")
                        Label("\(Int(now.wind.rounded())) \(prefs.weatherCelsius ? "km/h" : "mph")", systemImage: "wind")
                    }
                    .font(.system(size: TextSize.caption, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                }
                // The forecast shows only as far as the height allows.
                if isBig, height >= 150 {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                    hourly(now, rows: 0)
                } else if (size == .medium || size == .narrow), height >= 128 {
                    Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
                    hourly(now, rows: max(1, Int((height - 106) / 18)))
                }
                Spacer(minLength: 0)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cloud.sun")
                    .font(.system(size: TextSize.title, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                Text(prefs.weatherCity.isEmpty ? "Type your city in Settings > Weather" : (weather.error ?? "Loading weather…"))
                    .font(.system(size: TextSize.label))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if weather.error != nil, !prefs.weatherCity.isEmpty {
                    PillButton(title: "Retry", action: weather.refresh)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The next few hours: a column when narrow, a row when the widget is large.
    @ViewBuilder
    private func hourly(_ now: WeatherSnapshot, rows: Int) -> some View {
        if isBig {
            HStack(spacing: 0) {
                ForEach(now.hours.prefix(size == .wide ? 10 : 6)) { hour in
                    VStack(spacing: 3) {
                        Text(hour.date.formatted(.dateTime.hour()))
                            .foregroundStyle(Theme.tertiary)
                        Image(systemName: WeatherModel.symbol(code: hour.code, isDay: true))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: TextSize.headline))
                            .frame(height: 16)
                        Text(degrees(hour.temperature))
                        Text("\(hour.precipitation)%")
                            .foregroundStyle(hour.precipitation >= 30 ? Theme.accent : Theme.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .font(.system(size: TextSize.caption, weight: .medium))
        } else {
            VStack(spacing: 4) {
                ForEach(now.hours.prefix(rows)) { hour in
                    HStack(spacing: 6) {
                        Text(hour.date.formatted(.dateTime.hour()))
                            .foregroundStyle(Theme.tertiary)
                            .frame(width: 38, alignment: .leading)
                        Image(systemName: WeatherModel.symbol(code: hour.code, isDay: true))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: TextSize.label))
                            .frame(width: 16)
                        Text(degrees(hour.temperature))
                        Spacer(minLength: 0)
                        Text("\(hour.precipitation)%")
                            .foregroundStyle(hour.precipitation >= 30 ? Theme.accent : Theme.tertiary)
                    }
                }
            }
            .font(.system(size: TextSize.caption, weight: .medium))
        }
    }
}

// MARK: - Shelf

struct ShelfWidget: View {
    @ObservedObject var shelf: ShelfModel
    let size: WidgetSize

    @State private var targeted = false

    var body: some View {
        Group {
            if shelf.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: TextSize.title, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                    Text("Drop files here to hold them")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 4) {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], spacing: 6) {
                            ForEach(shelf.items) { item in
                                ShelfCell(
                                    item: item,
                                    shelf: shelf,
                                    working: shelf.working.contains(item.id),
                                    failure: shelf.failures[item.id]
                                )
                            }
                        }
                    }
                    if size != .short {
                        // Hint and labelled buttons when there's room, icons when narrow.
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text("Drag out to use · right-click for more")
                                    .font(.system(size: TextSize.caption))
                                    .foregroundStyle(Theme.tertiary)
                                    .lineLimit(1)
                                    .fixedSize()
                                Spacer(minLength: 2)
                                airDropButton
                                PillButton(title: "Clear", action: shelf.clear)
                            }
                            HStack {
                                Spacer(minLength: 0)
                                airDropButton
                                PillButton(title: "Clear", action: shelf.clear)
                            }
                            HStack(spacing: 2) {
                                Spacer(minLength: 0)
                                IconButton(symbol: "dot.radiowaves.up.forward", size: 11, help: "AirDrop everything on the shelf") { shelf.airDrop(shelf.items) }
                                IconButton(symbol: "trash", size: 11, help: "Clear the shelf", action: shelf.clear)
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
        .contentShape(Rectangle())
        .onDrop(of: [UTType.fileURL, UTType.image], isTargeted: $targeted) { providers in
            shelf.add(providers: providers)
            return true
        }
    }

    private var airDropButton: some View {
        PillButton(title: "AirDrop", symbol: "dot.radiowaves.up.forward") { shelf.airDrop(shelf.items) }
            .help("Send everything on the shelf with AirDrop")
    }
}

private struct ShelfCell: View {
    let item: ShelfItem
    let shelf: ShelfModel
    /// Passed in rather than read from `shelf`, so the cell redraws when they change.
    let working: Bool
    let failure: String?

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .opacity(working ? 0.35 : 1)
                .overlay {
                    if working {
                        ProgressView().controlSize(.small)
                    }
                }
            // A failed Convert or Remove background briefly takes the name's place.
            Text(failure ?? item.name)
                .font(.system(size: TextSize.caption))
                .foregroundStyle(failure == nil ? Theme.secondary : Theme.danger)
                .lineLimit(1)
                .truncationMode(failure == nil ? .middle : .tail)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .help(failure ?? ShelfCell.tooltip(item))
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { shelf.open(item) }
        // The island stays open while any menu is up (NotchController watches menu tracking).
        .contextMenu {
            Button("Open") { shelf.open(item) }
            Button("Show in Finder") { shelf.reveal(item) }
            Button("AirDrop…") { shelf.airDrop([item]) }
            if item.isImage {
                Divider()
                Menu("Convert to") {
                    ForEach(ShelfCell.targets(for: item)) { format in
                        Button(format.label) { shelf.convert(item, to: format) }
                    }
                }
                .disabled(working)
                Button("Remove background") { shelf.removeBackground(item) }
                    .disabled(working)
            }
            Divider()
            Button("Remove from shelf") { shelf.remove(item) }
        }
    }

    /// Every format this Mac can write, minus the one the image already is.
    static func targets(for item: ShelfItem) -> [ImageFormat] {
        let own = ImageFormat.of(item.url)
        return ImageFormat.available.filter { $0 != own }
    }

    /// The name, and when it leaves the shelf.
    static func tooltip(_ item: ShelfItem) -> String {
        let hours = Prefs.shared.shelfExpiryHours
        guard hours > 0 else { return item.name }
        let leaves = item.added.addingTimeInterval(TimeInterval(hours) * 3600)
        let left = leaves.timeIntervalSinceNow
        let when = left < 3600 ? "within the hour" : "in \(Int(left / 3600)) h"
        return "\(item.name)\nLeaves the shelf \(when)"
    }
}

// MARK: - Drop targets

/// Replaces the island's content while a file is being dragged onto it.
/// The whole island takes the drop (see NotchRootView); this just says where it goes.
struct ShelfDropTarget: View {
    @ObservedObject var state: NotchState

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let active = state.isDropTargeted
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(active ? Theme.accent : Theme.secondary)
                .symbolEffect(.bounce, value: active)
            Text("Drop to add to Shelf")
                .font(.system(size: 15, weight: .semibold))
            Text("Drag it back out whenever you need it")
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(active ? Theme.cardStrong : Theme.widget, in: shape)
        .overlay(shape.strokeBorder(active ? Theme.accent : Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        .animation(.snappy(duration: 0.18), value: active)
    }
}

// MARK: - Reminders

struct RemindersWidget: View {
    @ObservedObject var state: NotchState
    @ObservedObject var reminders: RemindersModel
    let size: WidgetSize
    /// The lists this widget shows (calendar identifiers); nil means all.
    let lists: [String]?
    /// Saves a new choice of lists for this widget.
    let setLists: ([String]?) -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            switch reminders.access {
            case .granted:
                list
            case .unknown:
                prompt("Show your reminders here", button: "Allow access", action: reminders.requestAccess)
            case .denied:
                prompt("Reminders access is off", button: "Open Privacy Settings", action: reminders.openPrivacySettings)
            }
        }
        // Right-click anywhere: the only way to choose lists on a half-height
        // widget, which has no room for the header.
        .contextMenu { listMenu }
    }

    /// The chosen lists that still exist. Lists deleted since the choice was
    /// made are ignored, and if none are left the widget shows everything
    /// rather than an empty box.
    private var chosenLists: [ReminderList] {
        guard let lists else { return [] }
        return reminders.lists.filter { lists.contains($0.id) }
    }

    private var visibleItems: [ReminderItem] {
        let chosen = Set(chosenLists.map(\.id))
        return chosen.isEmpty ? reminders.items : reminders.items.filter { chosen.contains($0.listID) }
    }

    /// Picking a list adds it to the choice, or takes it out if it is already
    /// there; taking out the last one goes back to all lists.
    private func toggle(_ list: ReminderList) {
        var ids = chosenLists.map(\.id)
        if let at = ids.firstIndex(of: list.id) { ids.remove(at: at) } else { ids.append(list.id) }
        setLists(ids.isEmpty ? nil : ids)
    }

    @ViewBuilder private var listMenu: some View {
        Button {
            setLists(nil)
        } label: {
            if chosenLists.isEmpty {
                Label("All lists", systemImage: "checkmark")
            } else {
                Text("All lists")
            }
        }
        Divider()
        ForEach(reminders.lists) { item in
            Button {
                toggle(item)
            } label: {
                if chosenLists.contains(item) {
                    Label(item.title, systemImage: "checkmark")
                } else {
                    Text(item.title)
                }
            }
        }
    }

    /// One compact line naming what is shown; it is also the list picker.
    private var header: some View {
        let chosen = chosenLists
        let title = chosen.count == 1 ? chosen[0].title : chosen.count > 1 ? "\(chosen.count) lists" : "Reminders"
        let tint = chosen.count == 1 ? Color(nsColor: chosen[0].color) : Theme.secondary
        return HStack(spacing: 0) {
            Menu {
                listMenu
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: TextSize.label, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: TextSize.caption, weight: .semibold))
                }
                .foregroundStyle(tint)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Choose which lists to show")
            Spacer(minLength: 0)
        }
    }

    private func prompt(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "checklist")
                .font(.system(size: TextSize.title, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text(text)
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            PillButton(title: button, action: action)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(spacing: 5) {
            if size != .short { header }
            if visibleItems.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: TextSize.title, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                    Text("All done")
                        .font(.system(size: TextSize.label))
                        .foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(visibleItems) { item in
                                row(item, now: context.date)
                            }
                        }
                        // Room for the fade, so the last row isn't cut in half.
                        .padding(.bottom, EdgeFade.height)
                    }
                    .fadesAtBottom()
                }
            }
            if size != .short {
                TextField("Add: \"call vet tomorrow 3pm\"", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: TextSize.label))
                    .focused($focused)
                    .onSubmit(add)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        // Keep the island open while a reminder is half-typed.
        .onChange(of: draft) { _, _ in updateLock() }
        .onChange(of: focused) { _, _ in updateLock() }
        .onDisappear { state.setLock("reminder", false) }
    }

    private func row(_ item: ReminderItem, now: Date) -> some View {
        let overdue = item.isOverdue(at: now)
        return HStack(spacing: 7) {
            Button {
                reminders.complete(item)
            } label: {
                Circle()
                    .strokeBorder(Color(nsColor: item.color), lineWidth: 1.5)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle(hover: .circle, outset: 3))
            .help("Mark as done")
            if size == .large {
                // Room to spare: the due date sits beside the title.
                Text(item.title)
                    .font(.system(size: TextSize.body))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let label = item.dueLabel(at: now) {
                    Text(label)
                        .font(.system(size: TextSize.caption, weight: .medium))
                        .foregroundStyle(overdue ? Theme.danger : Theme.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            } else {
                // Narrow column: give the title the full width, date underneath.
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title)
                        .font(.system(size: TextSize.body))
                        .lineLimit(1)
                    if let label = item.dueLabel(at: now) {
                        Text(label)
                            .font(.system(size: TextSize.caption, weight: .medium))
                            .foregroundStyle(overdue ? Theme.danger : Theme.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func updateLock() {
        state.setLock("reminder", focused && !draft.isEmpty)
    }

    private func add() {
        guard draft.nonEmpty != nil else { return }
        // A widget showing exactly one list adds to that list.
        let target = chosenLists.count == 1 ? chosenLists[0].id : nil
        if reminders.add(draft, listID: target) { draft = "" }
        updateLock()
    }
}

// MARK: - Clipboard

/// The last things you copied. Click one to put it back on the clipboard.
struct ClipboardWidget: View {
    @ObservedObject var clipboard: ClipboardModel
    @ObservedObject var prefs: Prefs
    let size: WidgetSize

    var body: some View {
        if !prefs.clipboardHistory {
            message("doc.on.clipboard", "Clipboard history is off in Settings")
        } else if clipboard.access == .needsPermission {
            VStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: TextSize.title, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
                if size != .short {
                    Text("Set TopShelf to Always Allow under Paste from Other Apps")
                        .font(.system(size: TextSize.caption))
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                }
                PillButton(title: "Allow…", tint: Theme.accent, action: clipboard.requestAccess)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if clipboard.access == .denied {
            VStack(spacing: 6) {
                message("hand.raised", "Clipboard access is set to Deny")
                PillButton(title: "Privacy Settings…", action: clipboard.openPrivacySettings)
            }
        } else if clipboard.items.isEmpty {
            message("doc.on.clipboard", "Copy something and it shows up here")
        } else {
            VStack(spacing: 4) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(clipboard.items) { item in
                            ClipRow(item: item, copied: clipboard.justCopied == item.id)
                                .onTapGesture { clipboard.copy(item) }
                                .contextMenu {
                                    Button("Copy") { clipboard.copy(item) }
                                    Button("Remove") { clipboard.remove(item) }
                                }
                        }
                    }
                }
                if size != .short {
                    HStack {
                        Text("Click to copy · memory only")
                            .font(.system(size: TextSize.caption))
                            .foregroundStyle(Theme.tertiary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        PillButton(title: "Clear", action: clipboard.clear)
                    }
                }
            }
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: TextSize.title, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            Text(text)
                .font(.system(size: TextSize.label))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ClipRow: View {
    let item: ClipItem
    let copied: Bool

    var body: some View {
        HStack(spacing: 7) {
            leading
                .frame(width: 22, height: 22)
            Text(item.preview)
                .font(.system(size: TextSize.label))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if copied {
                Image(systemName: "checkmark")
                    .font(.system(size: TextSize.caption, weight: .bold))
                    .foregroundStyle(Theme.success)
            } else {
                Text(InboxRow.shortTime(item.date))
                    .font(.system(size: TextSize.caption))
                    .foregroundStyle(Theme.tertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(copied ? Theme.cardStrong : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .help(ClipRow.tooltip(item))
    }

    @ViewBuilder private var leading: some View {
        switch item.content {
        case .image(let image):
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        case .files(let urls):
            Image(nsImage: NSWorkspace.shared.icon(forFile: urls[0].path))
                .resizable()
                .aspectRatio(contentMode: .fit)
        case .text(let text):
            Image(systemName: URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))?.scheme?.hasPrefix("http") == true ? "link" : "text.alignleft")
                .font(.system(size: TextSize.label, weight: .medium))
                .foregroundStyle(Theme.secondary)
        }
    }

    /// The first few lines, so a long snippet can be checked before copying.
    static func tooltip(_ item: ClipItem) -> String {
        switch item.content {
        case .text(let text): return String(text.prefix(400))
        case .files(let urls): return urls.map { $0.path }.joined(separator: "\n")
        case .image: return item.preview
        }
    }
}
