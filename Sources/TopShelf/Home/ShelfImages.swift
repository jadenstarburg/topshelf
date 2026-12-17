import AppKit
import ImageIO
import UniformTypeIdentifiers

/// The two image helpers the Shelf needs: a thumbnail for its grid, and a file
/// for raw image data dragged out of a browser.
enum ImageProcessor {
    static func thumbnail(for url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 120,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// Saves pasted or dragged image data so it can go through the normal file pipeline.
    static func writeTemporary(_ data: Data) -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String? else { return nil }
        let fileExtension = UTType(identifier)?.preferredFilenameExtension ?? "png"
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TopShelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Image \(formatter.string(from: Date())) \(Int.random(in: 100...999))")
            .appendingPathExtension(fileExtension)
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}
