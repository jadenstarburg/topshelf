// Draws the layers of TopShelf's app icon as 1024x1024 PNGs.
//
//   swift scripts/make-icon.swift <folder>
//
// scripts/make-icon.sh puts them in an Icon Composer bundle (Resources/AppIcon.icon)
// and compiles that with Xcode's actool, so macOS draws the icon in its own shape
// with the Liquid Glass look. Edit the colours and shapes here, run make-icon.sh,
// then rebuild the app.
//
// The picture: the black island hanging from the top edge (the notch), lit from
// below in TopShelf's accent blue, over a glass panel holding three widget tiles
// in the app's own colours (music, reminders, the agent/activity bars). The
// background colour is set in make-icon.sh (icon.json's "fill").
import AppKit

let size: CGFloat = 1024
let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// TopShelf's Theme colours (Views/NotchRootView.swift).
let accent = rgb(0.36, 0.62, 1.0)
let attention = rgb(1.0, 0.62, 0.2)
let success = rgb(0.3, 0.85, 0.5)

/// Draws one layer on a transparent canvas and saves it as <folder>/<name>.png.
/// Shapes are laid out on an 824-point grid (100...924), the area a classic macOS
/// icon occupies, then scaled up to fill the whole canvas: Icon Composer artwork
/// is full-bleed and macOS cuts it to its rounded-square shape.
func layer(_ name: String, _ draw: (CGContext) -> Void) {
    guard let ctx = CGContext(
        data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("no context") }
    let scale = size / 824
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -100, y: -100)
    draw(ctx)
    guard let image = ctx.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        fatalError("could not encode \(name)")
    }
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
    try! data.write(to: url)
    print("wrote \(url.path)")
}

let panel = CGRect(x: 192, y: 290, width: 640, height: 400)

// Light spilling down from the island onto the background.
layer("glow") { ctx in
    let glow = CGGradient(colorsSpace: nil, colors: [rgb(0.36, 0.62, 1.0, 0.6), rgb(0.36, 0.62, 1.0, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 800), startRadius: 0, endCenter: CGPoint(x: 512, y: 760), endRadius: 460, options: [])
}

// The glass panel the island opens into.
layer("panel") { ctx in
    let path = CGPath(roundedRect: panel, cornerWidth: 64, cornerHeight: 64, transform: nil)
    ctx.addPath(path)
    ctx.setFillColor(rgb(1, 1, 1, 0.22))
    ctx.fillPath()
}

// Three widget tiles on the panel, each with a white glyph.
layer("tiles") { ctx in
    let tile: CGFloat = 168
    let gap: CGFloat = 30
    let tilesWidth = 3 * tile + 2 * gap
    let tileY = panel.midY - tile / 2
    for (index, color) in [accent, attention, success].enumerated() {
        let rect = CGRect(x: panel.midX - tilesWidth / 2 + CGFloat(index) * (tile + gap), y: tileY, width: tile, height: tile)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 44, cornerHeight: 44, transform: nil))
        ctx.setFillColor(color)
        ctx.fillPath()

        ctx.setFillColor(rgb(1, 1, 1))
        ctx.setStrokeColor(rgb(1, 1, 1))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let c = CGPoint(x: rect.midX, y: rect.midY)
        switch index {
        case 0: // Play
            let play = CGMutablePath()
            play.move(to: CGPoint(x: c.x - 26, y: c.y + 40))
            play.addLine(to: CGPoint(x: c.x + 44, y: c.y))
            play.addLine(to: CGPoint(x: c.x - 26, y: c.y - 40))
            play.closeSubpath()
            ctx.addPath(play)
            ctx.setLineWidth(14)
            ctx.drawPath(using: .fillStroke)
        case 1: // A reminder's checkbox circle, ticked
            ctx.setLineWidth(14)
            ctx.strokeEllipse(in: CGRect(x: c.x - 46, y: c.y - 46, width: 92, height: 92))
            ctx.setLineWidth(13)
            ctx.move(to: CGPoint(x: c.x - 20, y: c.y + 1))
            ctx.addLine(to: CGPoint(x: c.x - 4, y: c.y - 16))
            ctx.addLine(to: CGPoint(x: c.x + 22, y: c.y + 18))
            ctx.strokePath()
        default: // Activity bars
            for (i, h) in [54.0, 92.0, 70.0].enumerated() {
                let bar = CGRect(x: c.x - 44 + CGFloat(i) * 32, y: c.y - CGFloat(h) / 2, width: 24, height: CGFloat(h))
                ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 12, cornerHeight: 12, transform: nil))
                ctx.fillPath()
            }
        }
    }
}

// The island: black, running off the top edge, with the little inward curves
// ("ears") where it meets the top, like the real notch.
layer("island") { ctx in
    let islandWidth: CGFloat = 380
    let islandBottom: CGFloat = 760
    let top: CGFloat = 924
    let left = 512 - islandWidth / 2, right = 512 + islandWidth / 2
    let ear: CGFloat = 34
    let radius: CGFloat = 70
    let island = CGMutablePath()
    island.move(to: CGPoint(x: left - ear, y: top + 100))
    island.addLine(to: CGPoint(x: left - ear, y: top))
    island.addQuadCurve(to: CGPoint(x: left, y: top - ear), control: CGPoint(x: left, y: top))
    island.addLine(to: CGPoint(x: left, y: islandBottom + radius))
    island.addArc(tangent1End: CGPoint(x: left, y: islandBottom), tangent2End: CGPoint(x: left + radius, y: islandBottom), radius: radius)
    island.addLine(to: CGPoint(x: right - radius, y: islandBottom))
    island.addArc(tangent1End: CGPoint(x: right, y: islandBottom), tangent2End: CGPoint(x: right, y: islandBottom + radius), radius: radius)
    island.addLine(to: CGPoint(x: right, y: top - ear))
    island.addQuadCurve(to: CGPoint(x: right + ear, y: top), control: CGPoint(x: right, y: top))
    island.addLine(to: CGPoint(x: right + ear, y: top + 100))
    island.closeSubpath()
    ctx.addPath(island)
    ctx.setFillColor(rgb(0, 0, 0))
    ctx.fillPath()
}
