import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let icon: NSImage
    let isImage: Bool

    var name: String { url.lastPathComponent }

    static func == (lhs: ShelfItem, rhs: ShelfItem) -> Bool { lhs.id == rhs.id }
}

/// A holding area: drop files in, drag them back out later. Files stay where
/// they are on disk; the shelf only remembers them.
final class ShelfModel: ObservableObject {
    @Published var items: [ShelfItem] = []

    /// Smoke tests turn this off so sample items never touch your real shelf.
    var persists = true
    private let key = "shelfPaths"

    init() {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        items = paths
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map(ShelfModel.makeItem)
    }

    private func save() {
        guard persists else { return }
        UserDefaults.standard.set(items.map { $0.url.path }, forKey: key)
    }

    private static func makeItem(_ url: URL) -> ShelfItem {
        let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
        let icon = (isImage ? ImageProcessor.thumbnail(for: url) : nil) ?? NSWorkspace.shared.icon(forFile: url.path)
        return ShelfItem(url: url, icon: icon, isImage: isImage)
    }

    func add(urls: [URL]) {
        for url in urls where !items.contains(where: { $0.url == url }) {
            items.append(ShelfModel.makeItem(url))
        }
        save()
    }

    /// Files from Finder, or raw images dragged out of a browser (saved to ~/.topshelf/shelf).
    func add(providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { [weak self] in self?.add(urls: [url]) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let temporary = ImageProcessor.writeTemporary(data) else { return }
                    let folder = Paths.supportDir.appendingPathComponent("shelf", isDirectory: true)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let kept = folder.appendingPathComponent(temporary.lastPathComponent)
                    let url = (try? FileManager.default.moveItem(at: temporary, to: kept)) != nil ? kept : temporary
                    DispatchQueue.main.async { [weak self] in self?.add(urls: [url]) }
                }
            }
        }
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    func open(_ item: ShelfItem) {
        NSWorkspace.shared.open(item.url)
    }

    func reveal(_ item: ShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
}
