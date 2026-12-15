import AppKit
import Combine
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

enum OutputFormat: String, CaseIterable, Identifiable {
    case same, png, jpeg, heic, webp, tiff

    var id: String { rawValue }

    var label: String {
        switch self {
        case .same: return "Keep format"
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        case .tiff: return "TIFF"
        }
    }

    var type: UTType? {
        switch self {
        case .same: return nil
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .webp: return .webP
        case .tiff: return .tiff
        }
    }

    /// Formats this Mac can actually write (WebP encoding depends on the macOS version).
    static let available: [OutputFormat] = {
        let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        return allCases.filter { format in
            guard let type = format.type else { return true }
            return writable.contains(type.identifier)
        }
    }()
}

struct ImageOptions: Equatable {
    var format: OutputFormat = .same
    /// Longest edge in pixels; 0 keeps the original dimensions.
    var maxDimension = 0
    /// Target file size in kilobytes; 0 means no limit.
    var targetKB = 0
    /// Quality for lossy formats (JPEG, HEIC, WebP).
    var quality = 0.85
    var removeBackground = false

    static let dimensionChoices = [0, 4000, 2560, 1920, 1280, 1024, 512, 256]
    static let sizeChoices = [0, 5000, 2000, 1000, 500, 200, 100, 50]
}

struct ImageJob: Identifiable {
    enum State {
        case working
        case done(URL, Int)
        case failed(String)
    }

    let id = UUID()
    let source: URL
    let sourceBytes: Int
    var thumbnail: NSImage?
    var state: State = .working

    var outputURL: URL? {
        if case .done(let url, _) = state { return url }
        return nil
    }
}

/// Drop images on the notch and they are converted with the current options.
final class ImageToolsModel: ObservableObject {
    @Published var options = ImageOptions()
    @Published var jobs: [ImageJob] = []

    /// Asks the notch to pop open (used after the file picker closes).
    var requestPeek: (() -> Void)?

    private let queue = DispatchQueue(label: "topshelf.images", qos: .userInitiated)

    // MARK: - Adding images

    func add(urls: [URL]) {
        let images = urls.filter { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return type.conforms(to: .image)
        }
        for url in images {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            var job = ImageJob(source: url, sourceBytes: size)
            job.thumbnail = ImageProcessor.thumbnail(for: url)
            jobs.insert(job, at: 0)
            process(jobID: job.id)
        }
    }

    /// Handles a drag-and-drop onto the notch: files from Finder or raw images from a browser.
    func add(providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { [weak self] in self?.add(urls: [url]) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                    guard let data, let url = ImageProcessor.writeTemporary(data) else { return }
                    DispatchQueue.main.async { [weak self] in self?.add(urls: [url]) }
                }
            }
        }
    }

    func pasteFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(urls: urls)
            return
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let url = ImageProcessor.writeTemporary(data) {
                add(urls: [url])
                return
            }
        }
        NSSound.beep()
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose images to convert"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            self?.add(urls: panel.urls)
            self?.requestPeek?()
        }
    }

    /// Re-applies the current options to every image in the list.
    func rerunAll() {
        for index in jobs.indices {
            jobs[index].state = .working
            process(jobID: jobs[index].id)
        }
    }

    func clear() {
        jobs.removeAll()
    }

    func reveal(_ job: ImageJob) {
        guard let url = job.outputURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copy(_ job: ImageJob) {
        guard let url = job.outputURL else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    // MARK: - Processing

    private func process(jobID: UUID) {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        let source = job.source
        let options = self.options
        let nextToOriginal = Prefs.shared.saveNextToOriginal
        queue.async { [weak self] in
            let state: ImageJob.State
            do {
                let output = try ImageProcessor.process(source: source, options: options, saveNextToOriginal: nextToOriginal)
                let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
                state = .done(output, size)
            } catch {
                state = .failed(error.localizedDescription)
            }
            DispatchQueue.main.async {
                guard let self, let index = self.jobs.firstIndex(where: { $0.id == jobID }) else { return }
                self.jobs[index].state = state
            }
        }
    }
}

struct ImageError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Pure image pipeline: load (+resize) -> optional background removal -> encode.
enum ImageProcessor {
    static let lossyTypes: Set<String> = [
        UTType.jpeg.identifier, UTType.heic.identifier, UTType.webP.identifier, "public.avif",
    ]
    static let alphaTypes: Set<String> = [
        UTType.png.identifier, UTType.heic.identifier, UTType.webP.identifier, UTType.tiff.identifier,
    ]

    static func process(source: URL, options: ImageOptions, saveNextToOriginal: Bool) throws -> URL {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil) else {
            throw ImageError("Can't read this file")
        }
        let sourceType = (CGImageSourceGetType(imageSource) as String?).flatMap { UTType($0) }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]
        let pixelWidth = (properties?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let pixelHeight = (properties?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let longestEdge = max(pixelWidth, pixelHeight)

        var maxDimension = longestEdge > 0 ? longestEdge : 8192
        let resized = options.maxDimension > 0 && options.maxDimension < maxDimension
        if resized { maxDimension = options.maxDimension }

        // ImageIO decodes, applies EXIF rotation and downsamples in one pass.
        let loadOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, loadOptions as CFDictionary) else {
            throw ImageError("Can't decode this image")
        }

        if options.removeBackground {
            image = try removeBackground(from: image)
        }

        // Pick the output type.
        let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        var type = options.format.type ?? sourceType ?? .png
        if !writable.contains(type.identifier) { type = .png }
        if options.removeBackground, !alphaTypes.contains(type.identifier) {
            if options.format == .same {
                // Keep the transparency rather than the original format.
                type = .png
            } else if let flattened = flatten(image) {
                // The user explicitly asked for a format without transparency.
                image = flattened
            }
        }

        let isLossy = lossyTypes.contains(type.identifier)
        guard var data = encode(image, type: type, quality: options.quality) else {
            throw ImageError("Can't encode as \(type.preferredFilenameExtension ?? "image")")
        }

        // Squeeze under the target size: lower quality first, then shrink dimensions.
        let targetBytes = options.targetKB * 1000
        if targetBytes > 0, data.count > targetBytes {
            if isLossy {
                var low = 0.05
                var high = options.quality
                var best: Data?
                for _ in 0..<7 {
                    let middle = (low + high) / 2
                    guard let attempt = encode(image, type: type, quality: middle) else { break }
                    if attempt.count <= targetBytes {
                        best = attempt
                        low = middle
                    } else {
                        high = middle
                    }
                }
                data = best ?? encode(image, type: type, quality: 0.05) ?? data
            }
            var current = image
            var attempts = 0
            while data.count > targetBytes, attempts < 8 {
                let ratio = (Double(targetBytes) / Double(data.count)).squareRoot() * 0.95
                let factor = CGFloat(min(0.9, max(0.3, ratio)))
                guard let smaller = scaled(current, by: factor) else { break }
                current = smaller
                let quality = isLossy ? min(options.quality, 0.7) : 1
                guard let attempt = encode(current, type: type, quality: quality) else { break }
                data = attempt
                attempts += 1
            }
        }

        let destination = outputURL(
            for: source,
            type: type,
            sourceType: sourceType,
            suffix: (options.removeBackground ? "-nobg" : "") + (resized ? "-\(maxDimension)px" : ""),
            saveNextToOriginal: saveNextToOriginal
        )
        try data.write(to: destination, options: .atomic)
        return destination
    }

    /// Lifts the subject off its background using Vision (macOS 14+), on-device.
    static func removeBackground(from image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw ImageError("No clear subject found")
        }
        let buffer = try observation.generateMaskedImage(
            ofInstances: observation.allInstances,
            from: handler,
            croppedToInstancesExtent: false
        )
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let output = CIContext().createCGImage(ciImage, from: ciImage.extent) else {
            throw ImageError("Background removal failed")
        }
        return output
    }

    static func encode(_ image: CGImage, type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func redraw(_ image: CGImage, width: Int, height: Int, opaque: Bool) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: alpha.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if opaque {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(rect)
        }
        context.draw(image, in: rect)
        return context.makeImage()
    }

    static func scaled(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        let width = max(1, Int(CGFloat(image.width) * factor))
        let height = max(1, Int(CGFloat(image.height) * factor))
        return redraw(image, width: width, height: height, opaque: false)
    }

    /// Composites onto white for formats that can't store transparency.
    static func flatten(_ image: CGImage) -> CGImage? {
        redraw(image, width: image.width, height: image.height, opaque: true)
    }

    private static func outputURL(for source: URL, type: UTType, sourceType: UTType?, suffix: String, saveNextToOriginal: Bool) -> URL {
        let fileManager = FileManager.default
        var directory = source.deletingLastPathComponent()
        let temporary = fileManager.temporaryDirectory.standardizedFileURL.path
        let usable = saveNextToOriginal
            && fileManager.isWritableFile(atPath: directory.path)
            && !directory.standardizedFileURL.path.hasPrefix(temporary)
        if !usable { directory = Paths.downloads }

        let fileExtension = type == .jpeg ? "jpg" : (type.preferredFilenameExtension ?? "png")
        let base = source.deletingPathExtension().lastPathComponent
        var name = base + suffix
        // Same folder, same name, same type would overwrite the original.
        if suffix.isEmpty, type == sourceType { name += "-small" }

        var candidate = directory.appendingPathComponent(name).appendingPathExtension(fileExtension)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(name)-\(counter)").appendingPathExtension(fileExtension)
            counter += 1
        }
        return candidate
    }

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
