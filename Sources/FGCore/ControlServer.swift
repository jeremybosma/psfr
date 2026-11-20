import Foundation

public enum ControlPath {
    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PS5FrameGen")
    }
    public static var socket: String {
        ProcessInfo.processInfo.environment["PS5FG_SOCKET"] ?? directory.appendingPathComponent("control.sock").path
    }
}

/// A local control endpoint: one JSON object per line in, one JSON object per line out, over a Unix-domain socket only this user can open.
public final class ControlServer {
    public typealias Handler = (_ request: [String: Any], _ client: Int) -> [String: Any]
    private let path: String
    private let handler: Handler
    private let onDisconnect: (Int) -> Void
    private var listenFD: Int32 = -1
    private var nextClient = 1

    public init(path: String = ControlPath.socket, handler: @escaping Handler, onDisconnect: @escaping (Int) -> Void) {
        self.path = path; self.handler = handler; self.onDisconnect = onDisconnect
    }

    public func start() throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard bound == 0, listen(listenFD, 8) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        chmod(path, 0o600)
        let fd = listenFD
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { if errno == EINTR { continue }; return }
                guard let self else { close(client); return }
                let id = self.nextClient
                self.nextClient += 1
                Thread.detachNewThread { self.serve(client, id: id) }
            }
        }
    }

    public func stop() { if listenFD >= 0 { close(listenFD); listenFD = -1; unlink(path) } }

    private func serve(_ fd: Int32, id: Int) {
        var nosig: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
        var pending = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        defer { close(fd); onDisconnect(id) }
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { return }
            pending.append(buf, count: n)
            while let nl = pending.firstIndex(of: 10) {
                let line = pending.subdata(in: pending.startIndex..<nl)
                pending.removeSubrange(pending.startIndex...nl)
                guard !line.isEmpty else { continue }
                var reply: [String: Any]
                if let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] { reply = handler(obj, id) }
                else { reply = ["ok": false, "error": "expected one JSON object per line"] }
                guard var out = try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys]) else { return }
                out.append(10)
                let sent = out.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                if sent < 0 { return }
            }
        }
    }
}

/// Client side of the control socket.
public final class ControlClient {
    private var fd: Int32 = -1
    private var pending = Data()

    public init(path: String = ControlPath.socket) throws {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes.prefix($0.count - 1)) }
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else {
            close(fd)
            throw NSError(domain: "control", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "cannot reach the player at \(path): is PS5 Frame Gen running?"])
        }
    }

    deinit { if fd >= 0 { close(fd) } }

    public func send(_ request: [String: Any]) throws -> [String: Any] {
        var data = try JSONSerialization.data(withJSONObject: request)
        data.append(10)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            if let nl = pending.firstIndex(of: 10) {
                let line = pending.subdata(in: pending.startIndex..<nl)
                pending.removeSubrange(pending.startIndex...nl)
                return (try JSONSerialization.jsonObject(with: line)) as? [String: Any] ?? [:]
            }
            let n = read(fd, &buf, buf.count)
            guard n > 0 else { throw NSError(domain: "control", code: 1, userInfo: [NSLocalizedDescriptionKey: "the player closed the connection"]) }
            pending.append(buf, count: n)
        }
    }
}
