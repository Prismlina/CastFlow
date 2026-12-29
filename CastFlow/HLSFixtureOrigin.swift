import Foundation
import Network

// A private loopback HTTP origin for the five original bundled fixture files.
// No external requests, arbitrary file paths, browser data or credentials.
final class HLSFixtureOrigin {
    private var listener: NWListener?
    private var peers: [UUID: NWConnection] = [:]
    private var files: [String: Data] = [:]
    private var base: URL?
    private var token = UUID().uuidString.lowercased()
    private var generation = UUID()
    private static let filenames = ["stream.m3u8", "segment00.ts", "segment01.ts", "segment02.ts", "segment03.ts"]

    func transportURL(for logical: URL) -> URL? {
        guard HLSRelayPolicy.allowed(logical), let base,
              logical.path == "/relay-sample/" + logical.lastPathComponent,
              files[logical.lastPathComponent] != nil else { return nil }
        return base.appendingPathComponent(logical.lastPathComponent)
    }

    func start(directory: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        let current = generation
        do {
            for name in Self.filenames {
                let file = directory.appendingPathComponent(name)
                let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                let limit = name.hasSuffix(".m3u8") ? 1024 * 1024 : 8 * 1024 * 1024
                guard size > 0, size <= limit else { throw HLSRelayPolicy.Invalid.source }
                let data = try Data(contentsOf: file)
                guard data.count == size else { throw HLSRelayPolicy.Invalid.source }
                files[name] = data
            }
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let socket = try NWListener(using: params)
            listener = socket
            var finished = false
            func finish(_ result: Result<URL, Error>) {
                guard !finished else { return }
                finished = true
                completion(result)
            }
            socket.stateUpdateHandler = { [weak self, weak socket] state in
                guard let self, self.generation == current else { return }
                switch state {
                case .ready:
                    guard let port = socket?.port,
                          let url = URL(string: "http://127.0.0.1:\(port.rawValue)/\(self.token)/") else {
                        finish(.failure(HLSRelayPolicy.Invalid.source)); self.stop(); return
                    }
                    self.base = url
                    finish(.success(url))
                case .failed(let error):
                    finish(.failure(error)); self.stop()
                default: break
                }
            }
            socket.newConnectionHandler = { [weak self] connection in
                guard let self, self.generation == current, self.peers.count < 8 else { connection.cancel(); return }
                let id = UUID()
                self.peers[id] = connection
                connection.stateUpdateHandler = { [weak self] state in
                    switch state { case .failed, .cancelled: self?.remove(id); default: break }
                }
                connection.start(queue: .main)
                self.read(id, buffer: Data())
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.remove(id) }
            }
            socket.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.generation == current, !finished else { return }
                finish(.failure(HLSRelayPolicy.Invalid.source)); self.stop()
            }
        } catch { stop(); completion(.failure(error)) }
    }

    private func read(_ id: UUID, buffer: Data) {
        guard let connection = peers[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self, self.peers[id] != nil else { return }
            var input = buffer
            if let data { input.append(data) }
            guard error == nil, input.count <= 16384 else { self.remove(id); return }
            guard let end = input.range(of: Data("\r\n\r\n".utf8)) else {
                if complete { self.remove(id) } else { self.read(id, buffer: input) }
                return
            }
            self.serve(id, request: Data(input[..<end.upperBound]))
        }
    }

    private func serve(_ id: UUID, request: Data) {
        let first = String(data: request, encoding: .utf8)?.components(separatedBy: "\r\n").first
        let fields = first?.split(separator: " ") ?? []
        guard fields.count == 3,
              let name = Self.filenames.first(where: { String(fields[1]) == "/\(token)/\($0)" }),
              let bytes = files[name],
              let logical = URL(string: name, relativeTo: HLSRelayPolicy.root)?.absoluteURL else {
            send(id, data: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            return
        }
        let plan = MediaFileHTTP.plan(request: request, path: String(fields[1]), size: UInt64(bytes.count), mime: HLSRelayPolicy.mime(logical))
        var output = plan.header
        if plan.sendBody && plan.length > 0 {
            output.append(bytes[Int(plan.offset)..<Int(plan.offset + plan.length)])
        }
        send(id, data: output)
    }

    private func send(_ id: UUID, data: Data) {
        peers[id]?.send(content: data, completion: .contentProcessed { [weak self] _ in self?.remove(id) })
    }

    private func remove(_ id: UUID) { peers.removeValue(forKey: id)?.cancel() }
    func stop() {
        generation = UUID()
        listener?.cancel(); listener = nil
        for peer in peers.values { peer.cancel() }; peers.removeAll()
        base = nil; files.removeAll(); token = UUID().uuidString.lowercased()
    }
    deinit { stop() }
}
