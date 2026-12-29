import Foundation
import Network
import Darwin

// Serves only one explicitly chosen in-memory subtitle, never directories or video.
// The high-entropy path is regenerated per load; the listener is stopped by CastController.
final class SubtitleServer {
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var generation = UUID()

    enum ServerError: LocalizedError {
        case noWifi, failed
        var errorDescription: String? {
            switch self {
            case .noWifi: return "Imported subtitles require your iPhone on the same Wi-Fi as the TV box."
            case .failed: return "Could not start the local subtitle server. Try a WebVTT URL instead."
            }
        }
    }

    func start(data: Data, completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        guard let ip = Self.wifiIPv4() else { completion(.failure(ServerError.noWifi)); return }
        startBound(data: data, ip: ip, interface: .wifi, completion: completion)
    }
#if CASTFLOW_TEST
    func startOnLoopbackForTesting(data: Data, completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        startBound(data: data, ip: "127.0.0.1", interface: .loopback, completion: completion)
    }
#endif
    private func startBound(data: Data, ip: String, interface: NWInterface.InterfaceType,
                            completion: @escaping (Result<URL, Error>) -> Void) {
        let token = UUID().uuidString.lowercased()
        let path = "/\(token).vtt"
        let current = generation
        let params = NWParameters.tcp
        params.requiredInterfaceType = interface
        params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(ip), port: .any)
        do {
            let socket = try NWListener(using: params)
            listener = socket
            var completed = false
            func finish(_ result: Result<URL, Error>) {
                guard !completed else { return }
                completed = true
                completion(result)
            }
            socket.stateUpdateHandler = { [weak self, weak socket] state in
                guard let self, self.generation == current else { return }
                switch state {
                case .ready:
                    guard let port = socket?.port,
                          let url = URL(string: "http://\(ip):\(port.rawValue)\(path)") else {
                        finish(.failure(ServerError.failed)); return
                    }
                    finish(.success(url))
                case .failed: finish(.failure(ServerError.failed)); self.stop()
                default: break
                }
            }
            socket.newConnectionHandler = { [weak self] connection in
                guard let self, self.generation == current, self.connections.count < 8 else { connection.cancel(); return }
                self.accept(connection, path: path, bytes: data)
            }
            socket.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.generation == current, !completed else { return }
                finish(.failure(ServerError.failed)); self.stop()
            }
        } catch { completion(.failure(error)) }
    }

    func stop() {
        generation = UUID()
        listener?.cancel(); listener = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection, path: String, bytes: Data) {
        let id = UUID()
        connections[id] = connection
        connection.start(queue: .main)
        read(connection, id: id, path: path, bytes: bytes, received: Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.connections.removeValue(forKey: id)?.cancel()
        }
    }

    private func read(_ connection: NWConnection, id: UUID, path: String, bytes: Data, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self, self.connections[id] != nil else { return }
            var buffer = received; if let data { buffer.append(data) }
            guard error == nil, buffer.count <= 8192 else { self.connections.removeValue(forKey: id)?.cancel(); return }
            guard buffer.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if complete { self.connections.removeValue(forKey: id)?.cancel() }
                else { self.read(connection, id: id, path: path, bytes: bytes, received: buffer) }
                return
            }
            let response = SubtitleHTTP.response(request: buffer, path: path, bytes: bytes)
            connection.send(content: response, completion: .contentProcessed { [weak self] _ in
                self?.connections.removeValue(forKey: id)?.cancel()
            })
        }
    }

    static func wifiIPv4() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let item = cursor {
            let entry = item.pointee; cursor = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: entry.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let hostLength = socklen_t(host.count)
            let status = getnameinfo(address, socklen_t(address.pointee.sa_len), &host, hostLength,
                                      nil, 0, NI_NUMERICHOST)
            if status == 0 { return String(cString: host) }
        }
        return nil
    }
    deinit { stop() }
}
