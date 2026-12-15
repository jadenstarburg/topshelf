import Darwin
import Foundation

/// One hook invocation. The helper sends a single JSON line and, for permission
/// requests, keeps the socket open until we reply or it gives up.
final class HookConnection {
    private let fd: Int32
    private let queue: DispatchQueue
    private var source: DispatchSourceRead?
    private var buffer = Data()
    private var delivered = false
    private var closed = false

    /// Fired on the main queue if the helper disconnects before we replied
    /// (for example the prompt was answered in the terminal instead).
    var onPeerClosed: (() -> Void)?

    init(fd: Int32, queue: DispatchQueue) {
        self.fd = fd
        self.queue = queue
    }

    /// Must be called on `queue`.
    func start(onMessage: @escaping ([String: Any], HookConnection) -> Void) {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let fd = self.fd
        // The handler holds `self` strongly on purpose: the connection stays alive
        // until it is closed, then the cancel handler releases everything.
        source.setEventHandler {
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(fd, &chunk, chunk.count)
            if count <= 0 {
                if count < 0, errno == EAGAIN || errno == EINTR { return }
                let wasOpen = !self.closed
                self.shutdown()
                if wasOpen {
                    DispatchQueue.main.async { self.onPeerClosed?() }
                }
                return
            }
            guard !self.delivered else { return }
            self.buffer.append(contentsOf: chunk[0..<count])
            if let newline = self.buffer.firstIndex(of: 0x0A) {
                let line = self.buffer.subdata(in: self.buffer.startIndex..<newline)
                self.buffer.removeAll()
                self.delivered = true
                if let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                    DispatchQueue.main.async { onMessage(object, self) }
                } else {
                    self.shutdown()
                }
            } else if self.buffer.count > 8 * 1024 * 1024 {
                self.shutdown()
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        self.source = source
        source.resume()
    }

    /// Sends a JSON reply (or nothing, meaning "no opinion") and closes. Safe from any thread.
    func reply(_ object: [String: Any]?) {
        queue.async {
            guard !self.closed else { return }
            if let object, var data = try? JSONSerialization.data(withJSONObject: object) {
                data.append(0x0A)
                let bytes = [UInt8](data)
                var sent = 0
                while sent < bytes.count {
                    let written = bytes.withUnsafeBytes { raw in
                        write(self.fd, raw.baseAddress!.advanced(by: sent), bytes.count - sent)
                    }
                    if written <= 0 {
                        if written < 0, errno == EINTR { continue }
                        break
                    }
                    sent += written
                }
            }
            self.shutdown()
        }
    }

    func close() {
        reply(nil)
    }

    /// Must be called on `queue`.
    private func shutdown() {
        guard !closed else { return }
        closed = true
        source?.cancel()
        source = nil
    }
}

/// Listens on a unix socket in ~/.topshelf (owner-only), so only this user's
/// processes can report agent activity or receive approvals.
final class HookServer {
    /// Delivered on the main queue.
    var onMessage: (([String: Any], HookConnection) -> Void)?

    private let queue = DispatchQueue(label: "topshelf.hookserver")
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?

    @discardableResult
    func start() -> Bool {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: Paths.supportDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = Paths.socket.path
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Darwin.close(fd)
            return false
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
        }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
        }
        guard bound == 0, listen(fd, 32) == 0 else {
            Darwin.close(fd)
            return false
        }
        chmod(path, 0o600)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPending()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        acceptSource = source
        source.resume()
        return true
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        unlink(Paths.socket.path)
    }

    private func acceptPending() {
        while true {
            let client = accept(listenFD, nil, nil)
            if client < 0 { return }
            var enabled: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
            let connection = HookConnection(fd: client, queue: queue)
            connection.start { [weak self] message, connection in
                if let handler = self?.onMessage {
                    handler(message, connection)
                } else {
                    connection.close()
                }
            }
        }
    }
}
