import AppKit

/// Picks one color from album art for the glow and the equalizer bars.
///
/// A plain average of a colorful cover is usually mud (brown or grey), so each
/// pixel counts more the more saturated it is, and near-black and near-white
/// pixels barely count. The result is then nudged bright and saturated enough
/// to read on the dark island; a black-and-white cover gives a soft grey.
enum ArtworkColor {
    static func accent(of image: NSImage) -> NSColor? {
        let side = 24
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32
        ), let data = rep.bitmapData else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for index in 0..<(side * side) {
            let r = Double(data[index * 4]) / 255
            let g = Double(data[index * 4 + 1]) / 255
            let b = Double(data[index * 4 + 2]) / 255
            let alpha = Double(data[index * 4 + 3]) / 255
            let high = max(r, g, b), low = min(r, g, b)
            let saturation = high == 0 ? 0 : (high - low) / high
            // Mid-brightness, colorful pixels win.
            let lightness = 1 - abs(high - 0.6) / 0.6
            let weight = alpha * (0.05 + saturation * saturation) * max(0.1, lightness)
            red += r * weight
            green += g * weight
            blue += b * weight
            total += weight
        }
        guard total > 0 else { return nil }
        return readable(NSColor(deviceRed: red / total, green: green / total, blue: blue / total, alpha: 1))
    }

    /// Bright and saturated enough to glow on near-black, never neon.
    static func readable(_ color: NSColor) -> NSColor {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        (color.usingColorSpace(.deviceRGB) ?? color).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let grey = saturation < 0.12
        return NSColor(
            deviceHue: hue,
            saturation: grey ? 0 : min(0.85, max(0.45, saturation * 1.25)),
            brightness: grey ? 0.75 : min(1, max(0.8, brightness * 1.3)),
            alpha: 1
        )
    }
}
