import AppKit
import SwiftUI

/// Home tab: music on the left, calendar on the right, agents along the bottom.
struct HomeView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var calendar: CalendarModel
    @ObservedObject var agents: AgentStore

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                NowPlayingView(model: nowPlaying)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: 1)
                CalendarView(model: calendar)
                    .frame(width: 270)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            if !agents.sessions.isEmpty {
                AgentStrip(state: state, agents: agents)
            }
        }
    }
}

// MARK: - Now playing

struct NowPlayingView: View {
    @ObservedObject var model: NowPlayingModel

    var body: some View {
        if let track = model.track {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Button(action: model.openPlayer) {
                        ArtworkView(image: model.artwork, size: 104, corner: 14)
                    }
                    .buttonStyle(.plain)
                    .help("Open the player")

                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(2)
                        if !track.artist.isEmpty {
                            Text(track.artist)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                                .lineLimit(1)
                        }
                        if !track.album.isEmpty {
                            Text(track.album)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.tertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 14) {
                            IconButton(symbol: "backward.fill", size: 15, help: "Previous", action: model.previous)
                            IconButton(symbol: track.isPlaying ? "pause.fill" : "play.fill", size: 22, help: "Play / Pause", action: model.togglePlayPause)
                            IconButton(symbol: "forward.fill", size: 15, help: "Next", action: model.next)
                        }
                    }
                    .frame(height: 104, alignment: .topLeading)
                }
                PlaybackBar(model: model, track: track)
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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        let rows = Array((today.isEmpty ? later : today).prefix(4))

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
                    EventRow(event: event, now: now, prominent: index == 0 && !today.isEmpty)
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
                    if prominent {
                        Text("· \(event.start.formatted(date: .omitted, time: .shortened))–\(event.end.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(Theme.tertiary)
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let url = event.joinURL, soon || prominent {
                PillButton(title: "Join", symbol: "video.fill", tint: Theme.accent) {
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
