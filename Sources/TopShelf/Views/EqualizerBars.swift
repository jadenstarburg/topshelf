import SwiftUI

/// Little bouncing bars that say "playing". They're simulated: macOS gives
/// apps no access to another app's audio levels without recording the screen
/// or audio, so each bar follows its own mix of slow waves. Paused, they settle
/// low and still; with Reduce Motion on they stay still while playing too.
struct EqualizerBars: View {
    var playing: Bool
    var color: Color = Theme.accent
    var barCount = 4
    var barWidth: CGFloat = 2.5
    var spacing: CGFloat = 1.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if playing && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                bars(at: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            bars(at: nil)
        }
    }

    private func bars(at time: TimeInterval?) -> some View {
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(color)
                        .frame(width: barWidth, height: max(barWidth, proxy.size.height * EqualizerBars.level(bar: index, at: time, playing: playing)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing)
    }

    /// 0.15...1. Each bar has its own speeds so they never move in step.
    static func level(bar: Int, at time: TimeInterval?, playing: Bool) -> CGFloat {
        guard let time else { return playing ? [0.55, 0.85, 0.4, 0.7][bar % 4] : 0.2 }
        let seed = Double(bar) * 1.7
        let wave = sin(time * (5.1 + seed) + seed) * 0.5
            + sin(time * (8.3 + seed * 0.6) + seed * 2) * 0.3
            + sin(time * (2.2 + seed * 0.3)) * 0.2
        return CGFloat(0.15 + 0.85 * (wave + 1) / 2)
    }
}
