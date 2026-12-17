import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let icon: NSImage
    let isImage: Bool
    /// When it went on the shelf; items leave after `Prefs.shelfExpiryHours`.
    let added: Date

    var name: String { url.lastPathComponent }

    static func == (lhs: ShelfItem, rhs: ShelfItem) -> Bool { lhs.id == rhs.id }
}

/// A holding area: drop files in, drag them back out or AirDrop them later.
/// Files from Finder stay where they are on disk; the shelf only remembers them.
/// Images dragged in from a browser have no file, so TopShelf keeps its own copy
/// in ~/.topshelf/shelf.
///
/// Items expire after a day by default (Settings > General). Expiry only takes
/// an item off the shelf; the one thing it deletes is TopShelf's own copy of a
/// browser image, and that goes to the Trash.
final class ShelfModel: NSObject, ObservableObject, NSSharingServiceDelegate {
    @Published var items: [ShelfItem] = []

    /// Smoke tests turn this off so sample items never touch your real shelf.
    var persists = true
    /// Keeps the island open while the AirDrop window is up (set by AppModel).
    var onSharing: ((Bool) -> Void)?

    private let key = "shelfItems"
    private let legacyKey = "shelfPaths"
    private var sweepTimer: Timer?
    private var shareTimeout: DispatchWorkItem?

    /// Where TopShelf keeps files it made itself (images dragged from a browser,
    /// and the results of Convert and Remove background).
    static let ownFolder = Paths.supportDir.appendingPathComponent("shelf", isDirectory: true)

    override init() {
        super.init()
        let saved = UserDefaults.standard.array(forKey: key) as? [[String: Any]]
        var entries: [(URL, Date)] = saved?.compactMap { entry in
            guard let path = entry["path"] as? String else { return nil }
            return (URL(fileURLWithPath: path), entry["added"] as? Date ?? Date())
        } ?? []
        // Shelves saved before expiry existed: start their clock now.
        if saved == nil, let paths = UserDefaults.standard.stringArray(forKey: legacyKey) {
            entries = paths.map { (URL(fileURLWithPath: $0), Date()) }
        }
        items = entries
            .filter { FileManager.default.fileExists(atPath: $0.0.path) }
            .map { ShelfModel.makeItem($0.0, added: $0.1) }
    }

    /// Starts the expiry sweep. Every ten minutes is plenty for a 24-hour clock.
    func start() {
        sweep()
        let timer = Timer(timeInterval: 600, target: self, selector: #selector(sweepTick), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        sweepTimer = timer
    }

    func stop() {
        sweepTimer?.invalidate()
        sweepTimer = nil
    }

    @objc private func sweepTick() { sweep() }

    /// Takes expired items off the shelf.
    func sweep(now: Date = Date()) {
        let hours = Prefs.shared.shelfExpiryHours
        let expired = items.filter { ShelfModel.isExpired(added: $0.added, now: now, hours: hours) }
        guard !expired.isEmpty else { return }
        for item in expired { discardOwnCopy(item) }
        let ids = Set(expired.map { $0.id })
        items.removeAll { ids.contains($0.id) }
        save()
    }

    /// `hours` of 0 means never.
    static func isExpired(added: Date, now: Date, hours: Int) -> Bool {
        hours > 0 && now.timeIntervalSince(added) >= TimeInterval(hours) * 3600
    }

    /// True only for files inside TopShelf's own folder, never anything of yours.
    static func isOwnCopy(_ url: URL) -> Bool {
        let folder = ownFolder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        return url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(folder)
    }

    private func discardOwnCopy(_ item: ShelfItem) {
        guard persists, ShelfModel.isOwnCopy(item.url) else { return }
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
    }

    private func save() {
        guard persists else { return }
        UserDefaults.standard.set(items.map { ["path": $0.url.path, "added": $0.added] }, forKey: key)
        UserDefaults.standard.removeObject(forKey: legacyKey)
    }

    private static func makeItem(_ url: URL, added: Date) -> ShelfItem {
        let isImage = UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
        let icon = (isImage ? ImageProcessor.thumbnail(for: url) : nil) ?? NSWorkspace.shared.icon(forFile: url.path)
        return ShelfItem(url: url, icon: icon, isImage: isImage, added: added)
    }

    func add(urls: [URL]) {
        for url in urls where !items.contains(where: { $0.url == url }) {
            items.append(ShelfModel.makeItem(url, added: Date()))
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
                    let folder = ShelfModel.ownFolder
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

    // MARK: Image tools

    /// Items being converted right now; their cells show a spinner.
    @Published private(set) var working: Set<UUID> = []
    /// A one-line reason the last Convert or Remove background failed, per item.
    @Published private(set) var failures: [UUID: String] = [:]
    private let imageQueue = DispatchQueue(label: "topshelf.shelf-images", qos: .userInitiated)

    func convert(_ item: ShelfItem, to format: ImageFormat) {
        runImageTool(on: item) { source, folder in try ImageTools.convert(source, to: format, in: folder) }
    }

    func removeBackground(_ item: ShelfItem) {
        runImageTool(on: item) { source, folder in try ImageTools.removeBackground(source, in: folder) }
    }

    /// The result goes in TopShelf's own folder, so it expires like a browser
    /// image does, and sits on the shelf right after the original. The original
    /// file is only read.
    private func runImageTool(on item: ShelfItem, _ work: @escaping (URL, URL) throws -> URL) {
        guard item.isImage, !working.contains(item.id) else { return }
        working.insert(item.id)
        failures[item.id] = nil
        let source = item.url
        let folder = ShelfModel.ownFolder
        imageQueue.async { [weak self] in
            let result = Result { try work(source, folder) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.working.remove(item.id)
                switch result {
                case .success(let url):
                    self.insert(url, after: item.id)
                case .failure(let error):
                    self.showFailure(error.localizedDescription, for: item.id)
                }
            }
        }
    }

    private func insert(_ url: URL, after id: UUID) {
        let made = ShelfModel.makeItem(url, added: Date())
        if let index = items.firstIndex(where: { $0.id == id }) {
            items.insert(made, at: index + 1)
        } else {
            items.append(made)
        }
        save()
    }

    /// Errors fade after a few seconds so a stale one doesn't sit on the cell all day.
    private func showFailure(_ message: String, for id: UUID) {
        failures[id] = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.failures[id] == message else { return }
            self.failures[id] = nil
        }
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

    // MARK: AirDrop

    var canAirDrop: Bool {
        NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: items.map { $0.url }) ?? false
    }

    /// Opens the AirDrop window for these files. The island stays open until it
    /// closes, so the shelf doesn't vanish while you pick a device.
    func airDrop(_ items: [ShelfItem]) {
        let urls = items.map { $0.url }
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return
        }
        service.delegate = self
        sharing(true)
        // A background app's AirDrop window can open behind other windows.
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    private func sharing(_ active: Bool) {
        shareTimeout?.cancel()
        onSharing?(active)
        guard active else { return }
        // If macOS never reports back, don't hold the island open forever.
        let timeout = DispatchWorkItem { [weak self] in self?.onSharing?(false) }
        shareTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: timeout)
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        DispatchQueue.main.async { self.sharing(false) }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        DispatchQueue.main.async { self.sharing(false) }
    }
}
