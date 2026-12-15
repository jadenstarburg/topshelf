import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Colours and small shared pieces. Change the look of the whole island here.
enum Theme {
    static let island = Color.black
    static let card = Color.white.opacity(0.07)
    static let cardStrong = Color.white.opacity(0.13)
    /// Background of each Home widget.
    static let widget = Color.white.opacity(0.07)
    /// Darkens the glass so white text stays readable over a bright wallpaper.
    /// Lower the opacity for a clearer, more see-through panel.
    static let glassTint = Color.black.opacity(0.32)
    static let secondary = Color.white.opacity(0.6)
    static let tertiary = Color.white.opacity(0.38)
    static let accent = Color(red: 0.36, green: 0.62, blue: 1.0)
    static let attention = Color.orange
    static let success = Color(red: 0.3, green: 0.85, blue: 0.5)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.4)
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 13
    var tint: Color = .white
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size + 14, height: size + 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Small rounded text button used throughout the island.
struct PillButton: View {
    let title: String
    var symbol: String?
    var tint: Color = Theme.cardStrong
    var foreground: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                }
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// On/off switch drawn by hand. The system switch turns grey whenever its window
/// isn't focused, which for a notch panel is nearly always.
struct IslandToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Capsule()
                .fill(configuration.isOn ? Theme.accent : Color.white.opacity(0.18))
                .frame(width: 28, height: 16)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).padding(2)
                }
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        .animation(.easeOut(duration: 0.12), value: configuration.isOn)
    }
}

/// Lets tests switch the notch safe-area handling on and off.
protocol SafeAreaControlling: AnyObject {
    func setScreenSafeAreaIgnored(_ ignored: Bool)
}

/// The view that hosts the island.
///
/// On a screen with a notch, macOS reports the notch strip as a "safe area".
/// The island lives in exactly that strip, so the safe area is switched off
/// here as a precaution (the root view also ignores it).
/// It also lets the first click land on a control instead of being swallowed
/// to focus the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content>, SafeAreaControlling {
    private var ignoresScreenSafeArea = true

    override var safeAreaInsets: NSEdgeInsets {
        ignoresScreenSafeArea ? NSEdgeInsets() : super.safeAreaInsets
    }

    func setScreenSafeAreaIgnored(_ ignored: Bool) {
        ignoresScreenSafeArea = ignored
        safeAreaRegions = ignored ? [] : .all
        needsLayout = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Everything drawn in the panel: the island in its collapsed or open form.
struct NotchRootView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var agents: AgentStore
    @ObservedObject var timer: TimerModel
    @ObservedObject var inbox: InboxModel
    let model: AppModel

    private var showsEars: Bool {
        nowPlaying.track?.isPlaying == true || !agents.sessions.isEmpty || timer.isActive || inbox.unreadTotal > 0
    }

    private var closedSize: CGSize {
        let ears = showsEars ? 2 * NotchMetrics.earWidth : 0
        return CGSize(
            width: state.notchSize.width + ears + 2 * NotchMetrics.closedTopRadius,
            height: state.notchSize.height
        )
    }

    var body: some View {
        let open = state.isOpen
        let toast = open ? nil : state.toast
        let size = open ? state.openSize : (toast == nil ? closedSize : NotchMetrics.toastSize(notch: state.notchSize))
        let shape = NotchShape(
            topRadius: open ? NotchMetrics.openTopRadius : NotchMetrics.closedTopRadius,
            bottomRadius: open ? 24 : (toast == nil ? 10 : 18)
        )
        // On a display without a notch there is nothing to hide behind, so the
        // idle island disappears entirely.
        let visible = open || showsEars || state.hasNotch || toast != nil

        return ZStack(alignment: .top) {
            Color.clear
            ZStack(alignment: .top) {
                IslandBackground(shape: shape, open: open, capHeight: max(state.notchSize.height, 30))
                if open {
                    ExpandedView(state: state, agents: agents, layout: model.layout, inbox: inbox, model: model)
                        .transition(.opacity.animation(.easeOut(duration: 0.18).delay(0.1)))
                } else if let toast {
                    ToastView(toast: toast, notchHeight: state.notchSize.height)
                        .transition(.opacity.animation(.easeOut(duration: 0.15).delay(0.08)))
                } else {
                    CollapsedView(state: state, nowPlaying: nowPlaying, agents: agents, timer: model.timer, inbox: inbox)
                        .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
            }
            // Pinned to the top so nothing oversized can ever shift the contents.
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .overlay {
                if state.isDropTargeted, !state.dragChooser {
                    shape.stroke(Theme.accent, lineWidth: 2)
                }
            }
            .opacity(visible ? 1 : 0)
            // Fallback target; while a drag is in progress the DropChooser's zones sit on top.
            .onDrop(of: [UTType.fileURL, UTType.image], isTargeted: $state.isDropTargeted) { providers in
                model.images.add(providers: providers)
                state.tab = .images
                state.dragChooser = false
                return true
            }
            .onChange(of: state.isDropTargeted) { _, targeted in
                if targeted, state.isOpen { state.dragChooser = true }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: open)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: showsEars)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: state.toast)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

/// What the island is made of. Collapsed: solid black, so it reads as part of the
/// notch. Open: a glass panel hanging from a black cap that continues the notch.
struct IslandBackground: View {
    let shape: NotchShape
    let open: Bool
    let capHeight: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            if open {
                GlassLayer(shape: shape)
                    .transition(.opacity)
            }
            shape.fill(Theme.island)
                .opacity(open ? 0 : 1)
            // The cap: black behind the tab strip, fading into the glass below.
            // Only present while open: it is taller than the collapsed island,
            // and a child that doesn't fit would drag the whole layout upward.
            if open {
                VStack(spacing: 0) {
                    Theme.island.frame(height: capHeight + 4)
                    LinearGradient(
                        colors: [Theme.island, Theme.island.opacity(0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 18)
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }
        }
    }
}

/// Liquid Glass on macOS 26 and later; a blurred, tinted panel on older systems.
struct GlassLayer: View {
    let shape: NotchShape

    var body: some View {
        if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.tint(Theme.glassTint), in: shape)
        } else {
            BehindWindowBlur()
                .overlay(Theme.glassTint)
        }
    }
}

/// Classic vibrancy: blurs whatever is behind the window.
struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// The resting state: the notch itself, plus small "ears" for music and agents.
struct CollapsedView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var agents: AgentStore
    @ObservedObject var timer: TimerModel
    @ObservedObject var inbox: InboxModel

    var body: some View {
        HStack(spacing: 0) {
            leftEar.frame(width: NotchMetrics.earWidth)
            Spacer(minLength: 0)
            rightEar.frame(width: NotchMetrics.earWidth)
        }
        .padding(.horizontal, NotchMetrics.closedTopRadius)
        .frame(height: state.notchSize.height)
    }

    @ViewBuilder private var leftEar: some View {
        if let track = nowPlaying.track, track.isPlaying {
            ArtworkView(image: nowPlaying.artwork, size: max(16, state.notchSize.height - 12), corner: 5)
        } else if !agents.sessions.isEmpty {
            Image(systemName: "terminal.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        } else if timer.isActive {
            Image(systemName: "timer")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        } else if inbox.unreadTotal > 0 {
            Image(systemName: "bell.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        }
    }

    @ViewBuilder private var rightEar: some View {
        if agents.attentionCount > 0 {
            AgentBadge(agents: agents)
        } else if timer.isActive {
            // A running timer drains like a tiny clock face.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                TimerRing(
                    progress: timer.progress(at: context.date),
                    lineWidth: 2.5,
                    tint: timer.isRunning ? Theme.accent : Theme.secondary
                )
                .frame(width: 14, height: 14)
            }
        } else if inbox.unreadTotal > 0 {
            // Unread notifications or texts.
            Text("\(inbox.unreadTotal)")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(minWidth: 16, minHeight: 16)
                .background(Theme.accent, in: Capsule())
        } else if !agents.sessions.isEmpty {
            AgentBadge(agents: agents)
        } else if nowPlaying.track?.isPlaying == true {
            Image(systemName: "waveform")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .symbolEffect(.variableColor.iterative, options: .repeating)
        }
    }
}

/// Tiny status glyph for the collapsed island: who needs you, who is busy.
struct AgentBadge: View {
    @ObservedObject var agents: AgentStore

    var body: some View {
        let attention = agents.attentionCount
        let working = agents.workingCount
        let unseen = agents.sessions.contains { $0.unseen }
        HStack(spacing: 3) {
            if attention > 0 {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(Theme.attention)
                    .symbolEffect(.pulse, options: .repeating)
                if attention > 1 { Text("\(attention)").foregroundStyle(Theme.attention) }
            } else if working > 0 {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.variableColor.iterative, options: .repeating)
                if working > 1 { Text("\(working)").foregroundStyle(Theme.accent) }
            } else if unseen {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
            } else {
                Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(Theme.tertiary)
            }
        }
        .font(.system(size: 11, weight: .bold))
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    var corner: CGFloat = 10

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Theme.cardStrong
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// One click to Claude Duet. Not a tab: Duet offers no way to chat from another
/// app, so this brings the Duet app forward (or opens it on the web).
struct DuetButton: View {
    @ObservedObject var inbox: InboxModel

    var body: some View {
        Button(action: inbox.openDuet) {
            Group {
                if let icon = DuetApp.icon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                } else {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            .frame(width: 30, height: 24)
            .overlay(alignment: .topTrailing) {
                if inbox.unseenDuetCount > 0 {
                    Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -3, y: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(DuetApp.isInstalled ? "Open Claude Duet" : "Open Claude Duet on the web")
    }
}

/// The open island: a tab strip tucked beside the notch, and the selected tab below.
struct ExpandedView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var agents: AgentStore
    @ObservedObject var layout: HomeLayout
    @ObservedObject var inbox: InboxModel
    let model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            header.frame(height: max(state.notchSize.height, 30))
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, NotchMetrics.openTopRadius + 16)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 2) {
            ForEach(NotchTab.allCases, id: \.self) { tab in
                Button {
                    state.tab = tab
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state.tab == tab ? Color.white : Theme.tertiary)
                        .frame(width: 30, height: 24)
                        .background(state.tab == tab ? Theme.cardStrong : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            if tab == .agents, agents.attentionCount > 0 {
                                Circle().fill(Theme.attention).frame(width: 6, height: 6).offset(x: -3, y: 3)
                            } else if tab == .inbox, inbox.unreadTotal > 0 {
                                Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -3, y: 3)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.label)
            }
            DuetButton(inbox: inbox)
                .padding(.leading, 4)
            // Leave the middle free: on a notched Mac that's where the camera housing is.
            Spacer(minLength: state.notchSize.width + 12)
            if state.tab == .home, !state.dragChooser {
                HomePager(layout: layout)
            } else {
                Text(Date.now, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if state.dragChooser {
            DropChooser(state: state, model: model)
        } else {
            tabContent
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch state.tab {
        case .home:
            HomeView(state: state, layout: layout, agents: agents, model: model)
        case .inbox:
            InboxView(state: state, inbox: inbox)
        case .agents:
            AgentsView(state: state, store: agents, cloud: model.cloud)
        case .images:
            ImagesView(model: model.images)
        case .settings:
            SettingsView(prefs: Prefs.shared, calendar: model.calendar, nowPlaying: model.nowPlaying, weather: model.weather, layout: layout, inbox: inbox)
        }
    }
}
