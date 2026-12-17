import Foundation
import Security

/// The parts of the updater that decide and do things, kept free of app state
/// (only Foundation and Security) so they can be tried out on their own
/// against a copy of the app. `Updater` drives them and shows the result.
enum UpdateInstaller {
    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// What we need from GitHub's answer about the `latest` release.
    struct Release: Equatable {
        /// The commit CI built it from (the workflow passes the SHA as the target).
        var commit: String?
        /// When TopShelf.zip was uploaded, which is a few minutes after CI built it.
        var uploaded: Date
        var downloadURL: URL
        var size: Int
    }

    /// How much later than our own build the release must be before it counts
    /// as newer. CI uploads the zip up to about 20 minutes after it stamps the
    /// build time, and the owner builds locally just before pushing, so anything
    /// closer than this is the same code.
    static let newerMargin: TimeInterval = 30 * 60

    /// Reads the release JSON from api.github.com. Nil when TopShelf.zip is missing.
    static func parseRelease(_ data: Data) -> Release? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]],
              let zip = assets.first(where: { ($0["name"] as? String) == "TopShelf.zip" }),
              let urlString = zip["browser_download_url"] as? String,
              let url = URL(string: urlString),
              let stamp = (zip["updated_at"] as? String) ?? (json["published_at"] as? String),
              let uploaded = ISO8601DateFormatter().date(from: stamp)
        else { return nil }
        return Release(
            commit: json["target_commitish"] as? String,
            uploaded: uploaded,
            downloadURL: url,
            size: zip["size"] as? Int ?? 0
        )
    }

    /// Whether `release` is newer than the build that's running. A build with no
    /// stamp (run straight from `swift build`) is never offered an update, and
    /// neither is one built after the release, so a local build of new work
    /// never gets swapped for the older public one.
    static func isNewer(_ release: Release, thanCommit commit: String?, builtAt buildTime: Date?) -> Bool {
        guard let buildTime else { return false }
        if let commit, let releaseCommit = release.commit, !commit.isEmpty,
           releaseCommit.lowercased() == commit.lowercased() {
            return false
        }
        return release.uploaded > buildTime.addingTimeInterval(newerMargin)
    }

    // MARK: - Unpack and check

    /// Unzips with ditto (what CI zipped it with) and returns the app inside.
    static func unpack(zip: URL, into folder: URL) throws -> URL {
        let result = run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        guard result.status == 0 else { throw Failure("Couldn't unzip the download (\(result.output.trimmingCharacters(in: .whitespacesAndNewlines))).") }
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let app = items.first(where: { $0.pathExtension == "app" }) else {
            throw Failure("The download had no app in it.")
        }
        return app
    }

    /// Refuses `candidate` unless its signature is intact and it's signed by the
    /// same certificate as `reference` (the app that's running). This is what
    /// stops a tampered or someone-else's download from replacing the app, and
    /// it also means macOS keeps the app's privacy permissions after the update.
    static func verify(_ candidate: URL, sameSignerAs reference: URL) throws {
        guard let referenceCode = staticCode(reference) else { throw Failure("Couldn't read this app's own signature.") }
        guard let candidateCode = staticCode(candidate) else { throw Failure("Couldn't read the new app's signature.") }

        let referenceCerts = certificates(referenceCode)
        guard let referenceLeaf = referenceCerts.first else {
            throw Failure("This copy isn't signed with a certificate, so it can't check an update. Download TopShelf.zip by hand instead.")
        }

        // The running app's designated requirement pins its bundle identifier and
        // signing certificate. Checking the new app against it, with every nested
        // framework and helper included, proves both "valid" and "same signer".
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(referenceCode, [], &requirement) == errSecSuccess, let requirement else {
            throw Failure("Couldn't read this app's signing requirement.")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var error: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(candidateCode, flags, requirement, &error)
        guard status == errSecSuccess else {
            let reason = (error?.takeRetainedValue()).map { CFErrorCopyDescription($0) as String } ?? "code \(status)"
            throw Failure("The download is damaged or not signed like this app, so it wasn't installed (\(reason)).")
        }

        // Belt and braces: the leaf certificates themselves must be identical.
        guard let candidateLeaf = certificates(candidateCode).first,
              SecCertificateCopyData(candidateLeaf) as Data == SecCertificateCopyData(referenceLeaf) as Data
        else { throw Failure("The download is signed by a different certificate, so it wasn't installed.") }
    }

    private static func staticCode(_ url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    private static func certificates(_ code: SecStaticCode) -> [SecCertificate] {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate]
        else { return [] }
        return certs
    }

    // MARK: - Swap

    /// Where the old copy waits while the new one starts: next to the app, so
    /// moving it is a rename on the same disk and can't half-finish.
    static func previousCopy(of app: URL) -> URL {
        app.deletingLastPathComponent().appendingPathComponent(".TopShelf-previous.app")
    }

    /// Whether we may replace the app where it is.
    static func canReplace(_ app: URL) -> Bool {
        let fm = FileManager.default
        return app.pathExtension == "app"
            && fm.isWritableFile(atPath: app.deletingLastPathComponent().path)
            && fm.isWritableFile(atPath: app.path)
    }

    /// Moves the current app aside and the new one into its place. If the
    /// second move fails, the first is undone, so the app is never left missing.
    static func swap(_ newApp: URL, into app: URL) throws {
        let fm = FileManager.default
        let previous = previousCopy(of: app)
        if fm.fileExists(atPath: previous.path) { try? fm.removeItem(at: previous) }
        do {
            try fm.moveItem(at: app, to: previous)
        } catch {
            throw Failure("Couldn't move the current app aside (\(error.localizedDescription)).")
        }
        do {
            try fm.moveItem(at: newApp, to: app)
        } catch {
            try? fm.moveItem(at: previous, to: app)
            throw Failure("Couldn't put the new app in place (\(error.localizedDescription)). Nothing changed.")
        }
    }

    /// A shell script, run detached, that waits for this copy to quit, opens the
    /// new one, and puts the old one back if the new one won't open. Paths go
    /// in as arguments, never into the script text.
    static let relaunchScript = """
    pid="$1"; app="$2"; previous="$3"
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    if ! /usr/bin/open "$app" && [ -d "$previous" ]; then
        rm -rf "$app" && mv "$previous" "$app" && /usr/bin/open "$app"
    fi
    """

    static func relaunch(_ app: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", relaunchScript, "topshelf-relaunch",
                             String(ProcessInfo.processInfo.processIdentifier), app.path, previousCopy(of: app).path]
        try? process.run()
    }

    // MARK: -

    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}
