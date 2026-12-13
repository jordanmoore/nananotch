import Foundation

/// Listens on a local socket for the hook helper.
///
/// Each connection carries one line of JSON. Connections that expect an answer
/// stay open until `reply(to:with:)` is called or the helper goes away.
final class HookServer {
    /// A hook payload arrived. The UUID is set when the helper is waiting for an answer.
    var onEvent: (([String: Any], UUID?) -> Void)?
    /// A helper that was waiting for an answer has gone: the prompt was settled
    /// in Claude Code, or the helper gave up waiting.
    var onAbandon: ((UUID) -> Void)?

    private let queue = DispatchQueue(label: "nananotch.hook-server")
    private let callbackQueue: DispatchQueue
    private var listener: DispatchSourceRead?
    private var connections: [UUID: Connection] = [:]

    private final class Connection {
        let descriptor: Int32
        var source: DispatchSourceRead?
        var buffer = Data()
        var awaitingReply = false
        init(descriptor: Int32) { self.descriptor = descriptor }
    }

    private static let lineLimit = 1 << 20

    init(callbackQueue: DispatchQueue = .main) {
        self.callbackQueue = callbackQueue
    }

    /// Starts listening. Returns false when the socket can't be created.
    @discardableResult
    func start(at url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let descriptor = UnixSocket.listen(at: url.path) else { return false }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending(on: descriptor) }
        source.setCancelHandler {
            close(descriptor)
            unlink(url.path)
        }
        queue.sync { listener = source }
        source.resume()
        return true
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for id in Array(connections.keys) { drop(id) }
        }
    }

    /// Sends the answer for a waiting helper and closes its connection.
    /// A nil answer closes without one, leaving the decision with Claude Code.
    func reply(to id: UUID, with answer: String?) {
        queue.async { [self] in
            guard let connection = connections[id] else { return }
            if let answer, var data = answer.data(using: .utf8) {
                data.append(0x0A)
                UnixSocket.writeAll(connection.descriptor, data)
            }
            drop(id)
        }
    }

    // MARK: Connections (all on `queue`)

    private func acceptPending(on listening: Int32) {
        while true {
            let descriptor = accept(listening, nil, nil)
            guard descriptor >= 0 else { return }
            var on: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

            let id = UUID()
            let connection = Connection(descriptor: descriptor)
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.readAvailable(id) }
            source.setCancelHandler { close(descriptor) }
            connection.source = source
            connections[id] = connection
            source.resume()

            // A helper that connects and never finishes its line is dropped.
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, let connection = self.connections[id], !connection.awaitingReply else { return }
                self.drop(id)
            }
        }
    }

    private func readAvailable(_ id: UUID) {
        guard let connection = connections[id] else { return }
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        let count = read(connection.descriptor, &chunk, chunk.count)

        if count <= 0 {
            if count < 0, errno == EINTR || errno == EAGAIN { return }
            // The helper closed its end.
            let wasWaiting = connection.awaitingReply
            drop(id)
            if wasWaiting { callbackQueue.async { [weak self] in self?.onAbandon?(id) } }
            return
        }
        // Anything sent after the request line is ignored.
        guard !connection.awaitingReply else { return }

        connection.buffer.append(contentsOf: chunk[0..<count])
        guard let newline = connection.buffer.firstIndex(of: 0x0A) else {
            if connection.buffer.count > Self.lineLimit { drop(id) }
            return
        }
        let line = connection.buffer.prefix(upTo: newline)
        guard let envelope = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            drop(id)
            return
        }
        if envelope["reply"] as? Bool == true {
            connection.awaitingReply = true
            connection.buffer.removeAll()
            callbackQueue.async { [weak self] in self?.onEvent?(envelope, id) }
        } else {
            drop(id)
            callbackQueue.async { [weak self] in self?.onEvent?(envelope, nil) }
        }
    }

    private func drop(_ id: UUID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.source?.cancel()
        connection.source = nil
    }
}
