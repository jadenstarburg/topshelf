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
    /// The tint with System Settings > Accessibility > Display > Increase contrast on.
    static let glassTintStrong = Color.black.opacity(0.55)
    /// What replaces the glass with Reduce transparency on: a plain dark panel.
    static let solidPanel = Color(white: 0.11)
    /// Text one step and two steps quieter than white. These sit on glass over
    /// whatever wallpaper is behind, so they are kept brighter than the system's
    /// own greys; lower them for a softer look.
    static let secondary = Color.white.opacity(0.68)
    static let tertiary = Color.white.opacity(0.5)
    static let accent = Color(red: 0.36, green: 0.62, blue: 1.0)
    static let attention = Color.orange
    static let success = Color(red: 0.3, green: 0.85, blue: 0.5)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.4)
}

/// Text sizes. Use these names rather than bare numbers, so the whole island's
/// text can be tuned from here. A few one-off big readouts (the weather
/// temperature, artwork placeholders) and tiny icons still set their own size.
enum TextSize {
    /// Timestamps, badges, weekday letters. The smallest text anywhere: macOS
    /// itself doesn't go below 10, and smaller is hard to read on glass.
    static let caption: CGFloat = 10
    /// Most text in the island.
    static let label: CGFloat = 11
    static let body: CGFloat = 12
    static let headline: CGFloat = 13
    static let title: CGFloat = 20
    /// Large numbers: the timer, empty-state icons.
    static let display: CGFloat = 24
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
        .buttonStyle(IslandButtonStyle(hover: .circle))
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
            PillButtonLabel(title: title, symbol: symbol, tint: tint, foreground: foreground, trailing: false)
        }
        .buttonStyle(IslandButtonStyle(hover: .capsule))
    }
}

/// PillButton's look, for a Menu's label.
struct PillButtonLabel: View {
    let title: String
    var symbol: String?
    var tint: Color = Theme.cardStrong
    var foreground: Color = .white
    /// Symbol after the title (a dropdown's chevrons) rather than before.
    var trailing = true

    var body: some View {
        HStack(spacing: 4) {
            if let symbol, !trailing {
                Image(systemName: symbol).font(.system(size: TextSize.caption, weight: .semibold))
            }
            Text(title).font(.system(size: TextSize.label, weight: .medium)).lineLimit(1)
            if let symbol, trailing {
                Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint, in: Capsule())
        .contentShape(Capsule())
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

/// How the island moves. Opening is a touch springy, so the island overshoots and
/// settles like something soft; closing is quicker and doesn't bounce. With
/// Reduce Motion on (System Settings > Accessibility) everything uses `calm`.
enum IslandMotion {
    static let open = Animation.spring(response: 0.42, dampingFraction: 0.74)
    static let close = Animation.spring(response: 0.3, dampingFraction: 0.92)
    static let calm = Animation.spring(response: 0.34, dampingFraction: 1)
}

/// Squash and stretch, applied to the whole island (scaled from the top edge so it
/// stays attached to the notch). Only a scale: the island's layout frame never
/// changes, so nothing inside it can be pushed around.
struct IslandStretch {
    var x: CGFloat = 1
    var y: CGFloat = 1
}

/// Everything drawn in the panel: the island in its collapsed or open form.
struct NotchRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var agents: AgentStore
    @ObservedObject var timer: TimerModel
    @ObservedObject var inbox: InboxModel
    let model: AppModel

    @ObservedObject var calendar: CalendarModel
    @ObservedObject var camera: CameraModel
    @ObservedObject var prefs = Prefs.shared

    private var meeting: MeetingCountdown? { prefs.meetingPeeks ? calendar.nextMeeting : nil }

    private var showsEars: Bool {
        nowPlaying.track?.isPlaying == true || (prefs.agentAlerts && !agents.sessions.isEmpty)
            || timer.isActive
            || meeting != nil || inbox.activeCall != nil || camera.inUse || camera.micInUse
    }

    /// The left ear is a meeting's Join button: both ears are wider.
    private var joinLive: Bool { meeting?.joinLive == true }

    private var closedSize: CGSize {
        CGSize(
            width: NotchMetrics.collapsedWidth(notch: state.notchSize, ears: showsEars, join: joinLive),
            height: state.notchSize.height
        )
    }

    var body: some View {
        let open = state.isOpen
        let toast = open ? nil : state.toast
        let size = open ? state.openSize : (toast.map { NotchMetrics.toastSize(notch: state.notchSize, style: $0.style) } ?? closedSize)
        let shape = NotchShape(
            topRadius: open ? NotchMetrics.openTopRadius : NotchMetrics.closedTopRadius,
            bottomRadius: open ? NotchMetrics.openBottomRadius : (toast == nil ? 10 : (toast?.style == .peek ? 14 : 18)),
            // The collapsed island keeps tight corners so it covers the real notch.
            smoothing: toast == nil && !open ? 0 : 1,
            pill: !state.hasNotch && !open && toast == nil
        )
        // On a display without a notch there is nothing to hide behind, so the
        // idle island disappears entirely.
        let visible = open || showsEars || state.hasNotch || toast != nil

        return ZStack(alignment: .top) {
            Color.clear
            ZStack(alignment: .top) {
                IslandBackground(shape: shape, open: open, capHeight: max(state.notchSize.height, 30))
                if open {
                    // Contents arrive once the shape has mostly landed, and leave at once.
                    ExpandedView(state: state, agents: agents, layout: model.layout, inbox: inbox, model: model)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: -4)).animation(.easeOut(duration: 0.2).delay(0.14)),
                            removal: .opacity.animation(.easeIn(duration: 0.08))
                        ))
                } else if let toast {
                    Group {
                        if toast.style == .peek {
                            PeekStripView(toast: toast, notchHeight: state.notchSize.height)
                        } else {
                            ToastView(toast: toast, notchHeight: state.notchSize.height)
                        }
                    }
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.1)),
                        removal: .opacity.animation(.easeIn(duration: 0.08))
                    ))
                } else {
                    CollapsedView(state: state, nowPlaying: nowPlaying, agents: agents, timer: model.timer, inbox: inbox, meeting: meeting, showAgents: prefs.agentAlerts, cameraInUse: camera.inUse, micInUse: camera.micInUse, join: { model.joinFromEars($0) })
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.12)),
                            removal: .opacity.animation(.easeIn(duration: 0.06))
                        ))
                }
            }
            // Pinned to the top so nothing oversized can ever shift the contents.
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
            .overlay {
                if state.isDropTargeted, !state.fileDrag {
                    shape.stroke(Theme.accent, lineWidth: 2)
                }
            }
            .keyframeAnimator(initialValue: IslandStretch(), trigger: open) { island, stretch in
                island.scaleEffect(x: stretch.x, y: stretch.y, anchor: .top)
            } keyframes: { _ in
                // Opening: drop down a little long and narrow, then settle.
                // Closing: hold, then a quick squash as it tucks up into the notch.
                let amount: CGFloat = reduceMotion ? 0 : 1
                let first = open ? IslandStretch(x: 0.985, y: 1.04) : IslandStretch(x: 1, y: 1)
                let second = open ? IslandStretch(x: 1.004, y: 0.993) : IslandStretch(x: 1.05, y: 0.9)
                KeyframeTrack(\.x) {
                    CubicKeyframe(1 + (first.x - 1) * amount, duration: open ? 0.16 : 0.14)
                    CubicKeyframe(1 + (second.x - 1) * amount, duration: open ? 0.14 : 0.08)
                    CubicKeyframe(1, duration: 0.18)
                }
                KeyframeTrack(\.y) {
                    CubicKeyframe(1 + (first.y - 1) * amount, duration: open ? 0.16 : 0.14)
                    CubicKeyframe(1 + (second.y - 1) * amount, duration: open ? 0.14 : 0.08)
                    CubicKeyframe(1, duration: 0.18)
                }
            }
            .opacity(visible ? 1 : 0)
            // Anything dropped anywhere on the island goes on the Shelf.
            .onDrop(of: [UTType.fileURL, UTType.image], isTargeted: $state.isDropTargeted) { providers in
                model.shelf.add(providers: providers)
                model.showShelf()
                state.fileDrag = false
                return true
            }
            .onChange(of: state.isDropTargeted) { _, targeted in
                if targeted, state.isOpen { state.fileDrag = true }
            }

            // The tabs float in their own glass pill under the open island.
            if open, !state.fileDrag {
                FloatingTabBar(state: state, agents: agents, inbox: inbox, prefs: Prefs.shared, closeIsland: { model.controller?.close() })
                    .padding(.top, state.openSize.height + NotchMetrics.tabBarGap)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -8)).animation(.easeOut(duration: 0.22).delay(0.16)),
                        removal: .opacity.animation(.easeIn(duration: 0.06))
                    ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? IslandMotion.calm : (open ? IslandMotion.open : IslandMotion.close), value: open)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: showsEars)
        // The ears widening for a Join button (and narrowing after): a gentle
        // ease, no bounce. With Reduce Motion the width just changes; the ears'
        // contents still crossfade (see CollapsedView).
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: joinLive)
        .animation(reduceMotion ? IslandMotion.calm : (state.toast == nil ? IslandMotion.close : IslandMotion.open), value: state.toast)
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
            // The cap: black where the island meets the menu bar, melting slowly
            // into the glass below so there's no visible line between them.
            // Only present while open: it is taller than the collapsed island,
            // and a child that doesn't fit would drag the whole layout upward.
            if open {
                VStack(spacing: 0) {
                    Theme.island.frame(height: capHeight)
                    LinearGradient(
                        stops: [
                            .init(color: Theme.island, location: 0),
                            .init(color: Theme.island.opacity(0.75), location: 0.3),
                            .init(color: Theme.island.opacity(0.3), location: 0.7),
                            .init(color: Theme.island.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 44)
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }
        }
    }
}

/// Liquid Glass on macOS 26 and later; a blurred, tinted panel on older systems.
///
/// Follows two Accessibility > Display settings: Reduce transparency swaps the
/// glass for a plain dark panel, and Increase contrast darkens the tint so text
/// stands out more.
struct GlassLayer<S: Shape>: View {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var tint: Color {
        contrast == .increased ? Theme.glassTintStrong : Theme.glassTint
    }

    var body: some View {
        if reduceTransparency {
            shape.fill(Theme.solidPanel)
        } else if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.tint(tint), in: shape)
        } else {
            BehindWindowBlur()
                .overlay(tint)
                .clipShape(shape)
        }
    }
}

/// The tabs, in a glass pill floating under the open island. Which tabs appear
/// is chosen in Settings > Tab bar.
struct FloatingTabBar: View {
    @ObservedObject var state: NotchState
    @ObservedObject var agents: AgentStore
    @ObservedObject var inbox: InboxModel
    @ObservedObject var prefs: Prefs
    var closeIsland: () -> Void = {}

    private var tabs: [NotchTab] {
        let chosen = Set(prefs.tabBarTabs)
        return NotchTab.allCases.filter { chosen.contains($0.rawValue) || $0 == .settings }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                Button {
                    state.tab = tab
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: TextSize.headline, weight: .semibold))
                        .foregroundStyle(state.tab == tab ? Color.white : Theme.secondary)
                        .frame(width: 38, height: NotchMetrics.tabBarHeight - 8)
                        .background(state.tab == tab ? Color.white.opacity(0.16) : Color.clear, in: Capsule())
                        .overlay(alignment: .topTrailing) { dot(for: tab) }
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle(hover: .capsule))
                .help(tab.label)
            }
            // With Stay open on, the island only closes when you say so.
            if prefs.stayOpen {
                Button {
                    closeIsland()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: TextSize.body, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 34, height: NotchMetrics.tabBarHeight - 8)
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle(hover: .capsule))
                .help("Close")
            }
        }
        .padding(4)
        .frame(height: NotchMetrics.tabBarHeight)
        // Classic blur, not a second Liquid Glass layer: two glass effects side by
        // side (island and bar) made macOS 26 drop the island's contents.
        .background(BehindWindowBlur().overlay(Color.black.opacity(0.4)).clipShape(Capsule()))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .animation(.snappy(duration: 0.2), value: state.tab)
    }

    @ViewBuilder private func dot(for tab: NotchTab) -> some View {
        if tab == .agents, prefs.agentAlerts, agents.attentionCount > 0 {
            Circle().fill(Theme.attention).frame(width: 6, height: 6).offset(x: -7, y: 4)
        } else if tab == .inbox, inbox.unreadTotal > 0 {
            Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -7, y: 4)
        } else if tab == .notifications, inbox.unreadNotifications > 0 {
            Circle().fill(Theme.accent).frame(width: 6, height: 6).offset(x: -7, y: 4)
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
    /// A video meeting starting within 15 minutes: it takes both ears, since being
    /// late for it matters more than the song.
    var meeting: MeetingCountdown?
    /// Settings > Agents > "Agent alerts in the notch". Off: agents never take an ear.
    var showAgents = false
    /// Another app has the camera on (the menu bar's green dot).
    var cameraInUse = false
    var micInUse = false
    /// The Join button in the left ear was clicked.
    var join: (CalEvent) -> Void = { _ in }

    /// Ear contents swap with a short crossfade (also with Reduce Motion: a
    /// fade isn't motion).
    private static let swap = AnyTransition.opacity.animation(.easeOut(duration: 0.2))

    var body: some View {
        let earWidth = NotchMetrics.earWidth(join: meeting?.joinLive == true)
        HStack(spacing: 0) {
            leftEar.frame(width: earWidth)
            Spacer(minLength: 0)
            rightEar.frame(width: earWidth)
        }
        .padding(.horizontal, NotchMetrics.closedTopRadius)
        .frame(height: state.notchSize.height)
    }

    @ViewBuilder private var leftEar: some View {
        if let meeting, meeting.joinLive {
            JoinEarButton(height: state.notchSize.height) { join(meeting.event) }
                .help("Join \(meeting.event.title)")
                .accessibilityLabel(Text("Join \(meeting.event.title)"))
                .transition(CollapsedView.swap)
        } else if let meeting {
            // Orange while it's coming up, green once you're in it.
            Image(systemName: "video.fill")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(meeting.inProgress ? Theme.success : Theme.attention)
                .transition(CollapsedView.swap)
        } else if let call = inbox.activeCall {
            // A call you could take here (FaceTime hand-over, iPhone calls):
            // a quiet green icon instead of the alert popping again and again.
            let text = [call.title, call.subtitle, call.body].compactMap { $0 }.joined(separator: " ").lowercased()
            Image(systemName: text.contains("video") || text.contains("facetime") && !text.contains("audio") ? "video.fill" : "phone.fill")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(Theme.success)
        } else if cameraInUse {
            Image(systemName: "video.fill")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(Theme.success)
        } else if micInUse {
            // Orange, like the menu bar's microphone dot.
            Image(systemName: "mic.fill")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(Theme.attention)
        } else if let track = nowPlaying.track, track.isPlaying {
            ArtworkView(image: nowPlaying.artwork, size: max(16, state.notchSize.height - 12), corner: 5)
        } else if showAgents, !agents.sessions.isEmpty {
            Image(systemName: "terminal.fill")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        } else if timer.isActive {
            Image(systemName: "timer")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(Theme.secondary)
        }
    }

    @ViewBuilder private var rightEar: some View {
        if showAgents, agents.attentionCount > 0 {
            AgentBadge(agents: agents)
        } else if let meeting, meeting.joinLive, meeting.inProgress {
            // Started and you haven't joined: no countdown, just a nudge.
            Text("Now")
                .font(.system(size: TextSize.label, weight: .semibold))
                .foregroundStyle(Theme.attention)
                .lineLimit(1)
                .fixedSize()
                .transition(CollapsedView.swap)
        } else if let meeting {
            // Orange to the start; green to the end once you've joined.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(CollapsedView.countdown(to: meeting.target, now: context.date, ending: meeting.inProgress))
                    .font(.system(size: TextSize.label, weight: .semibold).monospacedDigit())
                    .foregroundStyle(meeting.inProgress ? Theme.success : Theme.attention)
                    .lineLimit(1)
                    .fixedSize()
            }
            .transition(CollapsedView.swap)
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
        } else if showAgents, !agents.sessions.isEmpty {
            AgentBadge(agents: agents)
        } else if nowPlaying.track?.isPlaying == true {
            // Bars in the album's color, beside the artwork in the other ear.
            EqualizerBars(playing: true, color: nowPlaying.artworkColor.map { Color(nsColor: $0) } ?? Theme.secondary)
                .frame(height: 12)
        }
    }
}

/// The Join button that takes the left ear from two minutes before a video
/// meeting until you've joined: an orange capsule, so it reads as the thing to
/// press. The panel lets clicks through to it only while the pointer is over
/// this ear (see NotchController.joinRect).
struct JoinEarButton: View {
    /// The notch's height; the capsule sits inside it with a little margin.
    let height: CGFloat
    let action: () -> Void

    /// Extra clickable room around the capsule, so a near miss still joins.
    private static let slop: CGFloat = 3

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "video.fill")
                    .font(.system(size: TextSize.caption, weight: .bold))
                Text("Join")
                    .font(.system(size: TextSize.label, weight: .bold))
            }
            .foregroundStyle(Theme.island)
            .padding(.horizontal, 8)
            .frame(height: max(16, min(22, height - 10)))
            .background(Theme.attention, in: Capsule())
            .fixedSize()
            .padding(JoinEarButton.slop)
            .contentShape(Rectangle())
        }
        // The negative outset pulls the highlight back in to the capsule.
        .buttonStyle(IslandButtonStyle(hover: .capsule, outset: -JoinEarButton.slop))
    }
}

extension CollapsedView {
    /// Fits an ear: "1h20" for long meetings, "14m" down to a minute, then "0:45".
    static func countdown(to target: Date, now: Date, ending: Bool = false) -> String {
        let left = Int(target.timeIntervalSince(now).rounded(.up))
        if left <= 0 { return ending ? "0:00" : "now" }
        if left < 60 { return String(format: "0:%02d", left) }
        let minutes = (left + 59) / 60
        if minutes > 60 { return String(format: "%dh%02d", minutes / 60, minutes % 60) }
        return "\(minutes)m"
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
        .font(.system(size: TextSize.label, weight: .bold))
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
        .padding(.horizontal, NotchMetrics.openTopRadius + 12)
        .padding(.bottom, 14)
        .foregroundStyle(.white)
    }

    /// The strip inside the black cap, either side of the notch: the date on the
    /// left, and Home's pages (or the tab's name) on the right. The tabs
    /// themselves live in the floating bar under the island.
    private var header: some View {
        HStack(spacing: 2) {
            DateBadge()
                .fixedSize()
            // Leave the middle free: on a notched Mac that's where the camera housing is.
            Spacer(minLength: state.notchSize.width + 12)
            if state.tab == .home, !state.fileDrag {
                HomePager(layout: layout)
            } else {
                Text(state.tab.label)
                    .font(.system(size: TextSize.body, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if state.fileDrag {
            ShelfDropTarget(state: state)
        } else {
            tabContent
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch state.tab {
        case .home:
            HomeView(state: state, layout: layout, agents: agents, model: model)
        case .inbox:
            InboxView(state: state, inbox: inbox, section: .inbox)
        case .notifications:
            InboxView(state: state, inbox: inbox, section: .notifications)
        case .agents:
            AgentsView(state: state, store: agents, cloud: model.cloud)
        case .settings:
            SettingsView(prefs: Prefs.shared, calendar: model.calendar, nowPlaying: model.nowPlaying, weather: model.weather, layout: layout, inbox: inbox, state: state)
        }
    }
}

/// "WED 16  W51": weekday in red, day, then the week number, like a desk calendar.
struct DateBadge: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            let date = context.date
            HStack(spacing: 5) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .foregroundStyle(Theme.danger)
                Text(date.formatted(.dateTime.day()))
                    .foregroundStyle(.white)
                Text("W\(Calendar.current.component(.weekOfYear, from: date))")
                    .foregroundStyle(Theme.danger.opacity(0.7))
            }
            .font(.system(size: TextSize.headline, weight: .bold))
            .lineLimit(1)
        }
    }
}
