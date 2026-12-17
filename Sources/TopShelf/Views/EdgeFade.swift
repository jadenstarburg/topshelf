import SwiftUI

/// A scrolling list rarely ends exactly on a row. Rather than slicing the last
/// visible row in half, the list melts away over its last few points, which
/// also hints that there's more below.
enum EdgeFade {
    static let height: CGFloat = 14
}

extension View {
    /// Fades out the bottom edge. Put `.padding(.bottom, EdgeFade.height)` on
    /// the content inside the scroll view too, so the last row can scroll up
    /// clear of the fade.
    func fadesAtBottom(_ height: CGFloat = EdgeFade.height) -> some View {
        mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}
