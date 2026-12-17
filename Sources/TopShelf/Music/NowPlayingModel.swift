import AppKit
import Combine

struct Track: Equatable {
    var title: String
    var artist: String
    var album: String
    /// Bundle id of the app that is playing (the parent app for browser helpers).
    var bundleID: String?
    var duration: Double?
    /// Playback position in seconds, measured at `timestamp`.
    var elapsed: Double?
    var timestamp: Date
    var rate: Double
    var isPlaying: Bool

    func position(at now: Date) -> Double? {
        guard let elapsed else { return nil }
        var position = elapsed
        if isPlaying {
            position += now.timeIntervalSince(timestamp) * (rate > 0 ? rate : 1)
        }
        if let duration, duration > 0 { position = min(position, duration) }
        return max(0, position)
    }
}

/// What is playing right now, from any app.
///
/// Primary source is the system-wide MediaRemote stream (browser tabs, Spotify,
/// Music, podcasts, ...). If that ever stops working after a macOS update, the
/// model falls back to asking Spotify and Music directly over AppleScript.
final class NowPlayingModel: ObservableObject {
    @Published var track: Track?
    @Published var artwork: NSImage? {
        didSet {
            guard artwork !== oldValue else { return }
            artworkColor = artwork.flatMap(ArtworkColor.accent(of:))
        }
    }
    /// One color picked from the artwork, for the glow and equalizer bars.
    @Published private(set) var artworkColor: NSColor?
    /// "system" (MediaRemote) or "apps" (AppleScript fallback); shown in Settings.
    @Published var source = "starting"

    private var stream: MediaRemoteStream?
    private var scripted: ScriptedPlayers?

    func start() {
        guard stream == nil, scripted == nil else { return }
        if MediaRemoteStream.isAvailable {
            let stream = MediaRemoteStream()
            stream.onUpdate = { [weak self] info, artworkChanged in
                self?.apply(info, artworkChanged: artworkChanged)
            }
            stream.onFailure = { [weak self] in
                self?.stream = nil
                self?.startFallback()
            }
            self.stream = stream
            source = "system"
            stream.start()
        } else {
            startFallback()
        }
    }

    func stop() {
        stream?.stop()
        scripted?.stop()
    }

    private func startFallback() {
        source = "apps"
        let scripted = ScriptedPlayers()
        scripted.onUpdate = { [weak self] track, artwork in
            guard let self else { return }
            if self.track != track { self.track = track }
            if track == nil {
                self.artwork = nil
            } else if let artwork {
                self.artwork = artwork
            }
        }
        self.scripted = scripted
        scripted.start()
    }

    private func apply(_ info: [String: Any], artworkChanged: Bool) {
        guard let title = (info["title"] as? String)?.nonEmpty else {
            if track != nil { track = nil }
            artwork = nil
            return
        }
        func seconds(_ key: String) -> Double? {
            (info[key] as? NSNumber).map { $0.doubleValue / 1_000_000 }
        }
        let playing = (info["playing"] as? Bool) ?? false
        let rate = (info["playbackRate"] as? NSNumber)?.doubleValue ?? (playing ? 1 : 0)
        let parent = info["parentApplicationBundleIdentifier"] as? String
        let updated = Track(
            title: title,
            artist: (info["artist"] as? String) ?? "",
            album: (info["album"] as? String) ?? "",
            bundleID: parent ?? (info["bundleIdentifier"] as? String),
            duration: seconds("durationMicros"),
            elapsed: seconds("elapsedTimeMicros"),
            timestamp: seconds("timestampEpochMicros").map { Date(timeIntervalSince1970: $0) } ?? Date(),
            rate: rate,
            isPlaying: playing
        )
        if updated != track { track = updated }

        if artworkChanged {
            if let encoded = info["artworkData"] as? String,
               let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
               let image = NSImage(data: data) {
                artwork = image
            } else {
                artwork = nil
            }
        }
    }

    // MARK: - Controls

    func togglePlayPause() {
        // Update the UI immediately; the stream corrects us if the app disagrees.
        if var current = track {
            current.elapsed = current.position(at: Date())
            current.timestamp = Date()
            current.isPlaying.toggle()
            track = current
        }
        if let stream { stream.send(command: 2) } else { scripted?.command("playpause", bundleID: track?.bundleID) }
    }

    func next() {
        if let stream { stream.send(command: 4) } else { scripted?.command("next track", bundleID: track?.bundleID) }
    }

    func previous() {
        if let stream { stream.send(command: 5) } else { scripted?.command("previous track", bundleID: track?.bundleID) }
    }

    func seek(to position: Double) {
        if var current = track {
            current.elapsed = position
            current.timestamp = Date()
            track = current
        }
        if let stream { stream.seek(to: position) } else { scripted?.seek(to: position, bundleID: track?.bundleID) }
    }

    /// Brings the app that is playing to the front.
    func openPlayer() {
        guard let bundleID = track?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}

// MARK: - System-wide source (MediaRemote via the bundled adapter)

/// Wraps https://github.com/ungive/mediaremote-adapter. Since macOS 15.4 only
/// Apple-signed processes may read system now-playing info, so the adapter runs
/// inside /usr/bin/perl and streams JSON lines to us.
final class MediaRemoteStream {
    /// Latest merged state and whether the artwork changed. Delivered on the main queue.
    var onUpdate: (([String: Any], Bool) -> Void)?
    /// The adapter gave up (e.g. blocked by a future macOS). Delivered on the main queue.
    var onFailure: (() -> Void)?

    private let queue = DispatchQueue(label: "topshelf.mediaremote")
    private var process: Process?
    private var buffer = Data()
    private var info: [String: Any] = [:]
    private var stopping = false
    private var recentStarts: [Date] = []

    static var scriptURL: URL? {
        Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl")
    }

    static var frameworkURL: URL? {
        guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("MediaRemoteAdapter.framework"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    static var isAvailable: Bool {
        scriptURL != nil && frameworkURL != nil && FileManager.default.isExecutableFile(atPath: "/usr/bin/perl")
    }

    private static func baseArguments() -> [String]? {
        guard let script = scriptURL, let framework = frameworkURL else { return nil }
        return [script.path, framework.path]
    }

    func start() {
        guard let base = Self.baseArguments() else {
            DispatchQueue.main.async { self.onFailure?() }
            return
        }
        stopping = false
        recentStarts.append(Date())

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = base + ["stream", "--micros", "--debounce=80"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self?.queue.async { self?.consume(data) }
        }
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async { self?.handleExit(status: status) }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            DispatchQueue.main.async { self.onFailure?() }
        }
    }

    func stop() {
        stopping = true
        process?.terminate()
        process = nil
    }

    private func handleExit(status: Int32) {
        guard !stopping else { return }
        process = nil
        queue.async {
            self.buffer.removeAll()
            self.info.removeAll()
        }
        // Tolerate the odd crash, but stop retrying if it keeps dying.
        let cutoff = Date().addingTimeInterval(-60)
        recentStarts = recentStarts.filter { $0 > cutoff }
        if recentStarts.count >= 3 {
            onFailure?()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, !self.stopping, self.process == nil else { return }
                self.start()
            }
        }
    }

    /// Called on `queue`. Splits the byte stream into JSON lines and merges diffs.
    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty,
                  let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  let payload = object["payload"] as? [String: Any] else { continue }

            let isDiff = (object["diff"] as? Bool) ?? false
            var artworkChanged = !isDiff
            if !isDiff { info.removeAll() }
            for (key, value) in payload {
                if key == "artworkData" { artworkChanged = true }
                if value is NSNull {
                    info.removeValue(forKey: key)
                } else {
                    info[key] = value
                }
            }
            let snapshot = info
            let changed = artworkChanged
            DispatchQueue.main.async {
                guard !self.stopping else { return }
                self.onUpdate?(snapshot, changed)
            }
        }
        // A single update should never be this large; drop it rather than grow forever.
        if buffer.count > 32 * 1024 * 1024 { buffer.removeAll() }
    }

    func send(command: Int) {
        runAdapter(["send", String(command)])
    }

    func seek(to seconds: Double) {
        runAdapter(["seek", String(Int(max(0, seconds) * 1_000_000))])
    }

    private func runAdapter(_ arguments: [String]) {
        guard let base = Self.baseArguments() else { return }
        Shell.run("/usr/bin/perl", base + arguments, timeout: 5)
    }
}

// MARK: - Fallback source (Spotify and Music over AppleScript)

final class ScriptedPlayers: NSObject {
    var onUpdate: ((Track?, NSImage?) -> Void)?

    private struct Player {
        let bundleID: String
        let name: String
        let hasArtworkURL: Bool
    }

    private let players = [
        Player(bundleID: "com.spotify.client", name: "Spotify", hasArtworkURL: true),
        Player(bundleID: "com.apple.Music", name: "Music", hasArtworkURL: false),
    ]
    private var timer: Timer?
    private var busy = false
    private var artworkURL: String?
    private var artworkImage: NSImage?

    func start() {
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(poll), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    func stop() {
        timer?.invalidate()
    }

    private func isRunning(_ player: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
    }

    @objc private func poll() {
        guard !busy, ScreenAwake.shared.isAwake else { return }
        let running = players.filter(isRunning)
        guard !running.isEmpty else {
            onUpdate?(nil, nil)
            return
        }
        busy = true
        query(running, index: 0, paused: nil)
    }

    /// Asks each running player in turn; prefers one that is actually playing.
    private func query(_ candidates: [Player], index: Int, paused: Track?) {
        guard index < candidates.count else {
            busy = false
            finish(with: paused)
            return
        }
        let player = candidates[index]
        let artworkField = player.hasArtworkURL ? "(artwork url of t)" : "\"\""
        let durationField = player.hasArtworkURL ? "((duration of t) / 1000)" : "(duration of t)"
        let script = """
        tell application "\(player.name)"
            if player state is stopped then return ""
            set t to current track
            set sep to character id 9
            return (name of t) & sep & (artist of t) & sep & (album of t) & sep & \(durationField) & sep & (player position) & sep & (player state as text) & sep & \(artworkField)
        end tell
        """
        Shell.appleScript(script, timeout: 5) { [weak self] result in
            guard let self else { return }
            let track = result.ok ? self.parse(result.stdout, player: player) : nil
            if let track, track.isPlaying {
                self.busy = false
                self.finish(with: track)
            } else {
                self.query(candidates, index: index + 1, paused: paused ?? track)
            }
        }
    }

    private func parse(_ output: String, player: Player) -> Track? {
        let fields = output.trimmingCharacters(in: .newlines).components(separatedBy: "\t")
        guard fields.count >= 6, !fields[0].isEmpty else { return nil }
        // AppleScript formats numbers with the user's locale (may use a decimal comma).
        func number(_ text: String) -> Double? {
            Double(text.replacingOccurrences(of: ",", with: "."))
        }
        if player.hasArtworkURL, fields.count >= 7 { pendingArtworkURL = fields[6].nonEmpty }
        return Track(
            title: fields[0],
            artist: fields[1],
            album: fields[2],
            bundleID: player.bundleID,
            duration: number(fields[3]),
            elapsed: number(fields[4]),
            timestamp: Date(),
            rate: 1,
            isPlaying: fields[5].lowercased().contains("playing")
        )
    }

    private var pendingArtworkURL: String?

    private func finish(with track: Track?) {
        guard let track else {
            onUpdate?(nil, nil)
            return
        }
        let wantsArtwork = track.bundleID == "com.spotify.client" ? pendingArtworkURL : nil
        if wantsArtwork != artworkURL {
            artworkURL = wantsArtwork
            artworkImage = nil
            if let wantsArtwork, let url = URL(string: wantsArtwork) {
                URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                    guard let data, let image = NSImage(data: data) else { return }
                    DispatchQueue.main.async {
                        guard let self, self.artworkURL == wantsArtwork else { return }
                        self.artworkImage = image
                    }
                }.resume()
            }
        }
        onUpdate?(track, artworkImage ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.bundleID ?? "").map {
            NSWorkspace.shared.icon(forFile: $0.path)
        })
    }

    private func appName(for bundleID: String?) -> String? {
        players.first(where: { $0.bundleID == bundleID })?.name
    }

    func command(_ verb: String, bundleID: String?) {
        guard let name = appName(for: bundleID) else { return }
        Shell.appleScript("tell application \"\(name)\" to \(verb)", timeout: 5) { [weak self] _ in
            self?.poll()
        }
    }

    func seek(to seconds: Double, bundleID: String?) {
        guard let name = appName(for: bundleID) else { return }
        Shell.appleScript("tell application \"\(name)\" to set player position to \(Int(seconds))", timeout: 5)
    }
}
