import SwiftUI

/// The slim strip that slides out under the notch for a few seconds when something
/// small happens (a new song, a timer finishing), then tucks away. One line: an
/// icon, the title in bold, then the detail. Reaching for it opens the island on
/// what it was about (see `ToastTarget`). A peek with a button (Join) is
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
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(toast.tint.map { Color(nsColor: $0) } ?? Theme.accent)
                    }
                }
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                // The title wins the space; the detail truncates first.
                Text(toast.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                if !toast.body.isEmpty {
                    Text(toast.body)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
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
