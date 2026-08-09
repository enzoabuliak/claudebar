import Foundation
import ClaudeBarCore

/// A live connection from a hook (or the `claudebar` helper). The daemon can
/// write a reply back down it — this is how a blocked `PermissionRequest` hook
/// receives its allow/deny decision — or just close it for fire-and-forget
/// events.
public final class HookConnection {
    private let fd: Int32
    private let queue: DispatchQueue
    private var closed = false

    init(fd: Int32, queue: DispatchQueue) {
        self.fd = fd
        self.queue = queue
    }

    /// Write a payload (a newline is appended) and close. Idempotent.
    public func reply(_ text: String) {
        queue.async { [self] in
            guard !closed else { return }
            let out = Array((text + "\n").utf8)
            _ = out.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            closeNow()
        }
    }

    /// Close with no reply (client sees EOF → empty stdout).
    public func close() {
        queue.async { [self] in self.closeNow() }
    }

    private func closeNow() {
        guard !closed else { return }
        closed = true
        Foundation.close(fd)
    }
}

/// A tiny unix-socket server. Hooks and the helper connect, write one JSON
/// object, and (for permission prompts) wait for a reply. We detect a complete
/// request by decoding a whole JSON object rather than waiting for the client
/// to close — so a plain `nc -U` works and can still read our reply.
public final class HookSocketServer {
    private let path: String
    /// Called with the decoded event and its still-open connection. The handler
    /// owns closing/replying to the connection.
    private let handler: (HookEvent, HookConnection) -> Void
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "claudebar.socket", attributes: .concurrent)

    public init(path: String, handler: @escaping (HookEvent, HookConnection) -> Void) {
        self.path = path
        self.handler = handler
    }

    public func start() throws {
        unlink(path)   // a stale socket file would make bind() fail
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw posixError("socket") }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            throw posixError("socket path too long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, size) }
        }
        guard bound == 0, listen(listenFD, 16) == 0 else {
            close(listenFD)
            throw posixError("bind/listen")
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: listenFD, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptConnection() }
        source.resume()
        acceptSource = source
    }

    private func acceptConnection() {
        let fd = accept(listenFD, nil, nil)
        guard fd >= 0 else { return }

        // Bound the *initial read* so a silent client can't wedge a worker; the
        // human wait for a permission answer happens after handoff, on the write
        // side, and isn't affected by this.
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        queue.async { [weak self] in
            guard let self else { close(fd); return }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(fd, &buffer, buffer.count)
                if n <= 0 { break }              // EOF or timeout
                data.append(buffer, count: n)
                if let event = Self.decode(data) {
                    let conn = HookConnection(fd: fd, queue: self.queue)
                    self.handler(event, conn)
                    return                        // handler owns the fd now
                }
            }
            close(fd)                            // never got a full object
        }
    }

    /// Try to decode a complete event from what we've read so far.
    static func decode(_ data: Data) -> HookEvent? {
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        return try? JSONDecoder().decode(HookEvent.self, from: data)
    }

    private func posixError(_ what: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "\(what) failed: \(String(cString: strerror(errno)))"])
    }

    deinit {
        acceptSource?.cancel()
        if listenFD >= 0 { close(listenFD) }
        unlink(path)
    }
}
