import Foundation

struct ShellResult {
    let status: Int32
    let stdout: String
    let stderr: String
    var ok: Bool { status == 0 }
}

/// Mutable box so background closures never mutate captured local variables.
final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
}

enum Shell {
    private static let queue = DispatchQueue(label: "topshelf.shell", qos: .userInitiated, attributes: .concurrent)

    /// Runs a process off the main thread; `completion` is delivered on the main queue.
    static func run(
        _ executable: String,
        _ arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 20,
        completion: ((ShellResult) -> Void)? = nil
    ) {
        queue.async {
            let result = runSync(executable, arguments, environment: environment, timeout: timeout)
            if let completion {
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    static func runSync(
        _ executable: String,
        _ arguments: [String],
        environment: [String: String]? = nil,
        timeout: TimeInterval = 20
    ) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ShellResult(status: -1, stdout: "", stderr: error.localizedDescription)
        }

        let outBox = Box(Data())
        let errBox = Box(Data())
        let group = DispatchGroup()
        group.enter()
        queue.async {
            outBox.value = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        queue.async {
            errBox.value = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let killer = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        group.wait()

        return ShellResult(
            status: process.terminationStatus,
            stdout: String(decoding: outBox.value, as: UTF8.self),
            stderr: String(decoding: errBox.value, as: UTF8.self)
        )
    }

    /// Runs an AppleScript through /usr/bin/osascript. Arguments are passed as
    /// `argv` to the script's `on run argv` handler, so no string escaping is needed.
    static func appleScript(_ source: String, arguments: [String] = [], timeout: TimeInterval = 15, completion: ((ShellResult) -> Void)? = nil) {
        run("/usr/bin/osascript", ["-e", source, "--"] + arguments, timeout: timeout, completion: completion)
    }
}

extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func truncated(_ limit: Int) -> String {
        count > limit ? String(prefix(limit)) + "…" : self
    }

    var firstLine: String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }
}
