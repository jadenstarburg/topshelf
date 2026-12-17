import SwiftUI

/// The slim strip that slides out under the notch for a few seconds when something
/// small happens (a new song, a timer finishing), then tucks away. One line: an
/// icon, the title in bold, then the detail. Reaching for it opens the island on
/// what it was about (see `ToastTarget`). A level peek (volume, brightness)
/// shows a bar and a percentage instead of text. A peek with a button (Join) is
/// clickable instead: the button does its thing, anywhere else opens the island.
struct PeekStripView: View {
    let toast: NotchToast
    let notchHeight: CGFloat
    var openIsland: () -> Void = {}
    var press: (URL) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 8) {
                Group {
                    if let icon = toast.icon {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: toast.symbol ?? "sparkles")
                            .font(.system(size: TextSize.body, weight: .semibold))
                            .foregroundStyle(toast.tint.map { Color(nsColor: $0) } ?? Theme.accent)
                    }
                }
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                if let level = toast.level {
                    LevelBar(level: level)
                    Text("\(Int((level * 100).rounded()))%")
                        .font(.system(size: TextSize.label, weight: .medium).monospacedDigit())
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 34, alignment: .trailing)
                } else {
                    // The title wins the space; the detail truncates first.
                    Text(toast.title)
                        .font(.system(size: TextSize.body, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let start = toast.countdown {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(PeekStripView.countdown(to: start, now: context.date))
                                .font(.system(size: TextSize.body, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Theme.attention)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    if !toast.body.isEmpty {
                        Text(toast.body)
                            .font(.system(size: TextSize.body))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if let button = toast.button {
                    PillButton(title: button.title, symbol: button.symbol, tint: Theme.accent) {
                        press(button.url)
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 14 + NotchMetrics.closedTopRadius)
            .frame(maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture {
            if toast.button != nil { openIsland() }
        }
    }
}

extension PeekStripView {
    /// "in 1:45", then "now" once it has started.
    static func countdown(to start: Date, now: Date) -> String {
        let left = Int(start.timeIntervalSince(now).rounded(.up))
        return left > 0 ? String(format: "in %d:%02d", left / 60, left % 60) : "now"
    }
}

/// The bar in a volume or brightness peek. Glides to each new level.
struct LevelBar: View {
    let level: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(0, min(1, level)) * proxy.size.width)
            }
        }
        .frame(height: 5)
        .animation(.snappy(duration: 0.18), value: level)
    }
}
