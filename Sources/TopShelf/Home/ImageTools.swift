import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

/// The formats the Shelf's "Convert to" menu offers.
enum ImageFormat: String, CaseIterable, Identifiable {
    case png, jpeg, heic, webp, tiff

    var id: String { rawValue }

    var label: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        case .tiff: return "TIFF"
        }
    }

    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .webp: return .webP
        case .tiff: return .tiff
        }
    }

    var fileExtension: String { self == .jpeg ? "jpg" : (type.preferredFilenameExtension ?? rawValue) }

    /// JPEG has no transparency, so see-through pixels are put on white first.
    var keepsTransparency: Bool { self != .jpeg }

    /// Formats this Mac can write. WebP writing depends on the macOS version,
    /// so it only shows up where ImageIO can actually do it.
    static let available: [ImageFormat] = {
        let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        return allCases.filter { writable.contains($0.type.identifier) }
    }()

    /// The format a file already is, judged by its extension (jpg and jpeg both count).
    static func of(_ url: URL) -> ImageFormat? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        return allCases.first { type.conforms(to: $0.type) }
    }
}

struct ImageToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Convert and Remove background for images on the Shelf. Each call reads the
/// source, writes a brand-new file into `folder`, and returns it; the source is
/// never touched. Both are slow on big photos, so call them off the main thread.
enum ImageTools {
    static func convert(_ source: URL, to format: ImageFormat, in folder: URL) throws -> URL {
        var image = try load(source)
        if !format.keepsTransparency, let flat = flatten(image) { image = flat }
        let destination = freeName(for: source, suffix: "", fileExtension: format.fileExtension, in: folder)
        try write(image, as: format, to: destination)
        return destination
    }

    /// Lifts the subject off its background with Vision's on-device subject
    /// lifting (the same feature as Photos' "Copy Subject", macOS 14+) and
    /// saves it as a PNG so the transparency survives.
    static func removeBackground(_ source: URL, in folder: URL) throws -> URL {
        let image = try load(source)
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw ImageToolError("Background removal isn't available")
        }
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw ImageToolError("No clear subject found")
        }
        let buffer = try observation.generateMaskedImage(
            ofInstances: observation.allInstances,
            from: handler,
            croppedToInstancesExtent: false
        )
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let output = CIContext().createCGImage(masked, from: masked.extent) else {
            throw ImageToolError("Background removal failed")
        }
        let destination = freeName(for: source, suffix: "-no-bg", fileExtension: "png", in: folder)
        try write(output, as: .png, to: destination)
        return destination
    }

    /// Full-size decode with the camera's rotation applied, so a portrait photo
    /// stays upright once its orientation tag is gone.
    private static func load(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw ImageToolError("Can't read this image")
        }
        // A GIF animation or a multi-page TIFF would lose every frame but the first.
        if CGImageSourceGetCount(source) > 1 {
            throw ImageToolError("Multi-page images aren't supported")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageToolError("Can't read this image")
        }
        return image
    }

    private static func write(_ image: CGImage, as format: ImageFormat, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw ImageToolError("Can't save as \(format.label)")
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.9]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw ImageToolError("Can't save as \(format.label)")
        }
    }

    /// Draws the image on white, for formats that can't store transparency.
    private static func flatten(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// `photo.jpg`, or `photo-2.jpg` if that name is taken, so nothing is overwritten.
    private static func freeName(for source: URL, suffix: String, fileExtension: String, in folder: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent + suffix
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(fileExtension)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base)-\(counter)").appendingPathExtension(fileExtension)
            counter += 1
        }
        return candidate
    }
}
