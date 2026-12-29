import Foundation
import Network

// A bounded, pull-based HTTP bridge for the dedicated, app-owned browser test.
// Not an HTTP proxy: the only resource is the provider's immutable MP4 blob.
final class BrowserBridgeServer {
    typealias Reader = (UInt64, Int, @escaping (Result<Data, Error>) -> Void) -> Void
    static let maxBytes: UInt64 = 8 * 1024 * 1024
    static let chunkSize = 32 * 1024
    enum BridgeError: LocalizedError {
        case noWifi, invalidSource, listenerFailed, readFailed
        var errorDescription: String? {
            switch self {
            case .noWifi: return "Connect your iPhone to the same Wi-Fi as the TV."
            case .invalidSource: return "The dedicated browser test is not ready."
            case .listenerFailed: return "Could not start the browser media bridge."
            case .readFailed: return "The browser provider could not supply media bytes."
            }
        }
    }
    private var listener: NWListener?
    private var peers: [UUID: NWConnection] = [:]
    private var generation = UUID()

    // All operations and reader callbacks occur on the main queue.
    func start(size: UInt64, reader: @escaping Reader, completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        guard let ip = SubtitleServer.wifiIPv4() else { completion(.failure(BridgeError.noWifi)); return }
        startBound(size: size, ip: ip, interface: .wifi, reader: reader, completion: completion)
    }
#if CASTFLOW_TEST
    func startOnLoopbackForTesting(size: UInt64, reader: @escaping Reader, completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        startBound(size: size, ip: "127.0.0.1", interface: .loopback, reader: reader, completion: completion)
    }
#endif
    private func startBound(size: UInt64, ip: String, interface: NWInterface.InterfaceType,
                            reader: @escaping Reader, completion: @escaping (Result<URL, Error>) -> Void) {
        guard size > 0, size <= Self.maxBytes else { completion(.failure(BridgeError.invalidSource)); return }
        let current = generation
        let path = "/\(UUID().uuidString.lowercased()).mp4"
        let params = NWParameters.tcp
        params.requiredInterfaceType = interface
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(ip), port: .any)
        do {
            let socket = try NWListener(using: params)
            listener = socket
            var finished = false
            func finish(_ result: Result<URL, Error>) {
                guard !finished else { return }
                finished = true; completion(result)
            }
            socket.stateUpdateHandler = { [weak self, weak socket] state in
                guard let self, self.generation == current else { return }
                switch state {
                case .ready:
                    guard let port = socket?.port, let url = URL(string: "http://\(ip):\(port.rawValue)\(path)") else {
                        finish(.failure(BridgeError.listenerFailed)); self.stop(); return
                    }
                    finish(.success(url))
                case .failed(let error):
                    finish(.failure(error)); self.stop()
                default: break
                }
            }
            socket.newConnectionHandler = { [weak self] connection in
                guard let self, self.generation == current, self.peers.count < 4 else { connection.cancel(); return }
                let id = UUID(); self.peers[id] = connection
                connection.stateUpdateHandler = { [weak self] state in
                    switch state { case .failed, .cancelled: self?.remove(id); default: break }
                }
                connection.start(queue: .main)
                self.readHeader(id, path: path, size: size, reader: reader, buffer: Data())
                DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in self?.remove(id) }
            }
            socket.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.generation == current, !finished else { return }
                finish(.failure(BridgeError.listenerFailed)); self.stop()
            }
        } catch { stop(); completion(.failure(error)) }
    }

    private func readHeader(_ id: UUID, path: String, size: UInt64, reader: @escaping Reader, buffer: Data) {
        guard let connection = peers[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self, self.peers[id] != nil else { return }
            var input = buffer
            if let data { input.append(data) }
            guard error == nil, input.count <= 16384 else { self.remove(id); return }
            guard let end = input.range(of: Data("\r\n\r\n".utf8)) else {
                if complete { self.remove(id) } else { self.readHeader(id, path: path, size: size, reader: reader, buffer: input) }
                return
            }
            let plan = MediaFileHTTP.plan(request: Data(input[..<end.upperBound]), path: path, size: size, mime: "video/mp4")
            connection.send(content: plan.header, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if error != nil || !plan.sendBody || plan.length == 0 { self.remove(id) }
                else { self.sendChunk(id, offset: plan.offset, remaining: plan.length, reader: reader) }
            })
        }
    }

    private func sendChunk(_ id: UUID, offset: UInt64, remaining: UInt64, reader: @escaping Reader) {
        guard peers[id] != nil, remaining > 0 else { remove(id); return }
        let count = Int(min(remaining, UInt64(Self.chunkSize)))
        reader(offset, count) { [weak self] result in
            guard let self, let peer = self.peers[id] else { return }
            guard case .success(let bytes) = result, bytes.count == count else { self.remove(id); return }
            peer.send(content: bytes, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                let rest = remaining - UInt64(count)
                if error != nil || rest == 0 { self.remove(id) }
                else { self.sendChunk(id, offset: offset + UInt64(count), remaining: rest, reader: reader) }
            })
        }
    }
    private func remove(_ id: UUID) { peers.removeValue(forKey: id)?.cancel() }
    func stop() {
        generation = UUID()
        listener?.cancel(); listener = nil
        for peer in peers.values { peer.cancel() }; peers.removeAll()
    }
    deinit { stop() }
}
