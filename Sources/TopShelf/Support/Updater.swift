import AppKit
import Combine
import Foundation

/// Checks GitHub for a newer build of TopShelf and installs it on one click.
/// No accounts or tokens: it asks GitHub's public API about the repo's rolling
/// `latest` release, the same place the download link points to. The decisions
/// (is it newer, is it signed by us, swapping the app) live in `UpdateInstaller`.
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    /// One line for Settings: "Up to date", "Update ready", an error...
    @Published private(set) var status = "Not checked yet"
    /// Set when a newer release is waiting; Settings then offers "Update".
    @Published private(set) var available: UpdateInstaller.Release?
    @Published private(set) var busy = false

    /// Stamped into Info.plist by scripts/build-app.sh.
    let buildCommit = Bundle.main.object(forInfoDictionaryKey: "TopShelfCommit") as? String
    let buildTime: Date? = {
        guard let seconds = Bundle.main.object(forInfoDictionaryKey: "TopShelfBuildTime") as? String,
              let value = TimeInterval(seconds) else { return nil }
        return Date(timeIntervalSince1970: value)
    }()
    /// "owner/repo" the build came from, also stamped by the build script, so a
    /// fork updates from itself and nothing here names anyone.
    let repository = Bundle.main.object(forInfoDictionaryKey: "TopShelfRepository") as? String

    private let lastCheckKey = "updateLastCheck"
    private var timer: Timer?
    private var cancellable: AnyCancellable?
    /// No cookies or cache: each check is an anonymous request.
    private lazy var session = URLSession(configuration: .ephemeral)

    var appURL: URL { Bundle.main.bundleURL }

    /// Starts the daily check. Not called by the smoke test, which never goes online.
    func start() {
        removePreviousCopy()
        // Hourly tick that checks only when a day has passed, so a Mac that was
        // asleep at the usual time still checks soon after it wakes.
        let timer = Timer(timeInterval: 60 * 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Turning automatic checks back on checks straight away if it's due.
        cancellable = Prefs.shared.$autoUpdateCheck.dropFirst().sink { [weak self] on in
            if on { DispatchQueue.main.async { self?.tick() } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.tick() }
    }

    @objc private func tick() {
        guard Prefs.shared.autoUpdateCheck else { return }
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        if Date().timeIntervalSince(last) > 24 * 60 * 60 { check() }
    }

    /// The old copy kept aside by the last update. The new app deletes it once
    /// it's running, which proves the update worked.
    private func removePreviousCopy() {
        let previous = UpdateInstaller.previousCopy(of: appURL)
        guard appURL.pathExtension == "app", FileManager.default.fileExists(atPath: previous.path) else { return }
        try? FileManager.default.removeItem(at: previous)
    }

    // MARK: - Check

    func check() {
        guard !busy else { return }
        guard buildTime != nil, appURL.pathExtension == "app" else {
            status = "Updates work in the built app only"
            return
        }
        guard let repository, let url = URL(string: "https://api.github.com/repos/\(repository)/releases/tags/latest") else {
            status = "This build doesn't know where to look for updates"
            return
        }
        busy = true
        status = "Checking…"
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TopShelf-Updater", forHTTPHeaderField: "User-Agent")
        session.dataTask(with: request) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let release = data.flatMap(UpdateInstaller.parseRelease)
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                UserDefaults.standard.set(Date(), forKey: self.lastCheckKey)
                if let error {
                    self.status = "Couldn't check: \(error.localizedDescription)"
                } else if code != 200 || release == nil {
                    self.status = "Couldn't check (GitHub answered \(code))"
                } else if let release, UpdateInstaller.isNewer(release, thanCommit: self.buildCommit, builtAt: self.buildTime) {
                    self.available = release
                    self.status = "Update ready"
                } else {
                    self.available = nil
                    // The build's date and time ride along, so after an update you can
                    // see that a newer copy really took over.
                    let built = self.buildTime.map { " · built " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
                    self.status = "Up to date" + built
                }
            }
        }.resume()
    }

    // MARK: - Install

    func install() {
        guard let release = available, !busy else { return }
        let app = appURL
        guard UpdateInstaller.canReplace(app) else {
            status = "Can't replace the app where it is. Download TopShelf.zip by hand."
            return
        }
        busy = true
        status = "Downloading…"
        var request = URLRequest(url: release.downloadURL, timeoutInterval: 120)
        request.setValue("TopShelf-Updater", forHTTPHeaderField: "User-Agent")
        session.downloadTask(with: request) { [weak self] location, response, error in
            // The downloaded file is deleted when this closure returns, so it is
            // moved and unpacked here, off the main thread.
            let outcome: Result<URL, Error>
            if let location, error == nil, (response as? HTTPURLResponse)?.statusCode == 200 {
                outcome = Result { try Self.prepare(download: location, for: app) }
            } else {
                outcome = .failure(UpdateInstaller.Failure("The download failed\(error.map { ": " + $0.localizedDescription } ?? ".")"))
            }
            DispatchQueue.main.async { self?.finish(outcome, app: app) }
        }.resume()
    }

    /// Unzips and checks the download in a scratch folder on the same disk as
    /// the app, so the final move is a quick rename.
    private static func prepare(download: URL, for app: URL) throws -> URL {
        let fm = FileManager.default
        let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        let zip = scratch.appendingPathComponent("TopShelf.zip")
        try fm.moveItem(at: download, to: zip)
        let unpacked = scratch.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        do {
            let newApp = try UpdateInstaller.unpack(zip: zip, into: unpacked)
            try UpdateInstaller.verify(newApp, sameSignerAs: app)
            return newApp
        } catch {
            try? fm.removeItem(at: scratch)
            throw error
        }
    }

    private func finish(_ outcome: Result<URL, Error>, app: URL) {
        switch outcome {
        case .failure(let error):
            busy = false
            status = error.localizedDescription
        case .success(let newApp):
            status = "Installing…"
            do {
                try UpdateInstaller.swap(newApp, into: app)
            } catch {
                busy = false
                status = error.localizedDescription
                return
            }
            try? FileManager.default.removeItem(at: newApp.deletingLastPathComponent().deletingLastPathComponent())
            UpdateInstaller.relaunch(app)
            NSApp.terminate(nil)
        }
    }

    // MARK: -

    /// Sample state for the smoke test's Settings screenshot. Touches no network
    /// and no preferences.
    func showSample() {
        available = UpdateInstaller.Release(
            commit: nil,
            uploaded: Date().addingTimeInterval(-2 * 60 * 60),
            downloadURL: URL(string: "https://example.com/TopShelf.zip")!,
            size: 0
        )
        status = "Update ready"
    }
}
