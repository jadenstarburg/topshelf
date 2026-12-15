import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Colours and small shared pieces. Change the look of the whole island here.
enum Theme {
    static let island = Color.black
    static let card = Color.white.opacity(0.07)
    static let cardStrong = Color.white.opacity(0.13)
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

/// Lets the first click on the panel land on a control instead of being
/// swallowed to focus the window.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Everything drawn in the panel: the island in its collapsed or open form.
struct NotchRootView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var agents: AgentStore
    let model: AppModel

    private var showsEars: Bool {
        nowPlaying.track?.isPlaying == true || !agents.sessions.isEmpty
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
        let size = open ? NotchMetrics.openSize : closedSize
        let shape = NotchShape(
            topRadius: open ? NotchMetrics.openTopRadius : NotchMetrics.closedTopRadius,
            bottomRadius: open ? 24 : 10
        )
        // On a display without a notch there is nothing to hide behind, so the
        // idle island disappears entirely.
        let visible = open || showsEars || state.hasNotch

        return ZStack(alignment: .top) {
            Color.clear
            ZStack(alignment: .top) {
                shape.fill(Theme.island)
                if open {
                    ExpandedView(state: state, agents: agents, model: model)
                        .transition(.opacity.animation(.easeOut(duration: 0.18).delay(0.1)))
                } else {
                    CollapsedView(state: state, nowPlaying: nowPlaying, agents: agents)
                        .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay {
                if state.isDropTargeted {
                    shape.stroke(Theme.accent, lineWidth: 2)
                }
            }
            .shadow(color: .black.opacity(open ? 0.4 : 0), radius: 14, y: 8)
            .opacity(visible ? 1 : 0)
            .onDrop(of: [UTType.fileURL, UTType.image], isTargeted: $state.isDropTargeted) { providers in
                model.images.add(providers: providers)
                state.tab = .images
                return true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: open)
        .animation(.spring(response: 0.36, dampingFraction: 0.82), value: showsEars)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }
}

/// The resting state: the notch itself, plus small "ears" for music and agents.
struct CollapsedView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var nowPlaying: NowPlayingModel
    @ObservedObject var agents: AgentStore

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
        }
    }

    @ViewBuilder private var rightEar: some View {
        if !agents.sessions.isEmpty {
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

/// The open island: a tab strip tucked beside the notch, and the selected tab below.
struct ExpandedView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var agents: AgentStore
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
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.label)
            }
            // Leave the middle free: on a notched Mac that's where the camera housing is.
            Spacer(minLength: state.notchSize.width + 12)
            Text(Date.now, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder private var content: some View {
        switch state.tab {
        case .home:
            HomeView(state: state, nowPlaying: model.nowPlaying, calendar: model.calendar, agents: agents)
        case .agents:
            AgentsView(state: state, store: agents, cloud: model.cloud)
        case .images:
            ImagesView(model: model.images)
        case .settings:
            SettingsView(prefs: Prefs.shared, calendar: model.calendar, nowPlaying: model.nowPlaying)
        }
    }
}
