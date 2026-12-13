import Darwin
import Foundation
import LunaAudioCore

/// Client side of the Electron-owned Unix domain socket. One blocking reader
/// thread; writes are serialised on a private queue so frames never interleave.
final class IPCConnection: @unchecked Sendable {
    private let fd: Int32
    private let writeQueue = DispatchQueue(label: "luna.ipc.write")
    private var closed = false
    private let closeLock = NSLock()

    var onMessage: ((IPCMessage) -> Void)?
    var onClose: ((String) -> Void)?

    private init(fd: Int32) { self.fd = fd }

    static func connect(path: String) throws -> IPCConnection {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HelperError(code: "ipc", message: "socket(): \(String(cString: strerror(errno)))") }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count < capacity else {
            Darwin.close(fd)
            throw HelperError(code: "ipc", message: "socket path longer than \(capacity - 1) bytes")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let message = String(cString: strerror(errno))
            Darwin.close(fd)
            throw HelperError(code: "ipc", message: "connect(\(path)): \(message)")
        }
        return IPCConnection(fd: fd)
    }

    func startReading() {
        let thread = Thread { [self] in readLoop() }
        thread.name = "luna.ipc.read"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func send(_ frame: Data) {
        writeQueue.async { [self] in
            guard !isClosed else { return }
            frame.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                    if n > 0 { offset += n; continue }
                    if n < 0, errno == EINTR { continue }
                    close(reason: "write failed: \(String(cString: strerror(errno)))")
                    return
                }
            }
        }
    }

    func sendControl(_ object: [String: Any]) {
        send(IPCCodec.encodeControl(object))
    }

    /// Waits for queued writes to hit the socket.
    func flush() { writeQueue.sync {} }

    /// Like flush(), but gives up after `timeout` (a peer that stopped reading cannot hold a quit).
    @discardableResult
    func flush(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        writeQueue.async { done.signal() }
        return done.wait(timeout: .now() + timeout) == .success
    }

    func close(reason: String) {
        closeLock.lock()
        let wasClosed = closed
        closed = true
        closeLock.unlock()
        guard !wasClosed else { return }
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        onClose?(reason)
    }

    private var isClosed: Bool {
        closeLock.lock()
        defer { closeLock.unlock() }
        return closed
    }

    private func readLoop() {
        var decoder = IPCFrameDecoder()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if n == 0 { close(reason: "peer closed"); return }
            if n < 0 {
                if errno == EINTR { continue }
                close(reason: "read failed: \(String(cString: strerror(errno)))")
                return
            }
            do {
                for message in try decoder.feed(Data(buffer[0 ..< n])) { onMessage?(message) }
            } catch {
                close(reason: "protocol error: \(error)")
                return
            }
        }
    }
}
