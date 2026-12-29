import Foundation
import Network

// A local relay for one user-selected file, never a web proxy. Scoped access
// lasts only while sharing. Random paths are regenerated per cast.
final class MediaFileServer {
    private final class Peer {
        let connection: NWConnection
        var handle: FileHandle?
        var readingHeader = true
        init(_ connection: NWConnection) { self.connection = connection }
        func close() { try? handle?.close(); handle = nil; connection.cancel() }
    }

    private let queue = DispatchQueue(label: "CastFlow.MediaFileRelay", qos: .utility)
    private var listener: NWListener?
    private var peers: [UUID: Peer] = [:]
    private var fileURL: URL?
    private var scoped = false
    private var generation = UUID()

    enum RelayError: LocalizedError {
        case noWifi, unreadable, failed
        var errorDescription: String? {
            switch self {
            case .noWifi: return "Connect your iPhone to the TV box’s Wi-Fi."
            case .unreadable: return "Could not read the selected video. Save an MP4 or WebM file to Files first."
            case .failed: return "Could not start the local video relay."
            }
        }
    }

    func start(url: URL, mime: String, completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            let current = self.generation
            var finished = false
            func finish(_ result: Result<URL, Error>) {
                guard !finished else { return }
                finished = true
                DispatchQueue.main.async { completion(result) }
            }
            guard let ip = SubtitleServer.wifiIPv4() else { finish(.failure(RelayError.noWifi)); return }
            guard url.isFileURL, ["video/mp4", "video/webm"].contains(mime) else {
                finish(.failure(RelayError.unreadable)); return
            }
            self.fileURL = url
            self.scoped = url.startAccessingSecurityScopedResource()
            do {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true, let count = info.fileSize, count > 0 else { throw RelayError.unreadable }
                let check = try FileHandle(forReadingFrom: url)
                try check.close()
                let size = UInt64(count)
                let path = "/\(UUID().uuidString.lowercased())." + (mime == "video/webm" ? "webm" : "mp4")
                let params = NWParameters.tcp
                params.requiredInterfaceType = .wifi
                params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(ip), port: .any)
                let socket = try NWListener(using: params)
                self.listener = socket
                socket.stateUpdateHandler = { [weak self, weak socket] state in
                    guard let self, self.generation == current else { return }
                    switch state {
                    case .ready:
                        guard let port = socket?.port,
                              let link = URL(string: "http://\(ip):\(port.rawValue)\(path)") else {
                            finish(.failure(RelayError.failed)); self.stopOnQueue(); return
                        }
                        finish(.success(link))
                    case .failed:
                        finish(.failure(RelayError.failed)); self.stopOnQueue()
                    default: break
                    }
                }
                socket.newConnectionHandler = { [weak self] connection in
                    guard let self, self.generation == current, self.peers.count < 8 else { connection.cancel(); return }
                    self.accept(connection, url: url, path: path, size: size, mime: mime)
                }
                socket.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, self.generation == current, !finished else { return }
                    finish(.failure(RelayError.failed)); self.stopOnQueue()
                }
            } catch {
                finish(.failure(error)); self.stopOnQueue()
            }
        }
    }

    func stop() { queue.async { [weak self] in self?.stopOnQueue() } }

    private func stopOnQueue() {
        generation = UUID()
        listener?.cancel(); listener = nil
        for peer in peers.values { peer.close() }
        peers.removeAll()
        if scoped { fileURL?.stopAccessingSecurityScopedResource() }
        scoped = false; fileURL = nil
    }

    private func remove(_ id: UUID) { peers.removeValue(forKey: id)?.close() }

    private func accept(_ connection: NWConnection, url: URL, path: String, size: UInt64, mime: String) {
        let id = UUID()
        let peer = Peer(connection)
        peers[id] = peer
        connection.stateUpdateHandler = { [weak self] state in
            switch state { case .failed, .cancelled: self?.remove(id); default: break }
        }
        connection.start(queue: queue)
        readHeader(id, url: url, path: path, size: size, mime: mime, received: Data())
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.peers[id]?.readingHeader == true else { return }
            self.remove(id)
        }
    }

    private func readHeader(_ id: UUID, url: URL, path: String, size: UInt64, mime: String, received: Data) {
        guard let peer = peers[id] else { return }
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, complete, error in
            guard let self, let peer = self.peers[id] else { return }
            var buffer = received; if let data { buffer.append(data) }
            guard error == nil, buffer.count <= 16384 else { self.remove(id); return }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if complete { self.remove(id) }
                else { self.readHeader(id, url: url, path: path, size: size, mime: mime, received: buffer) }
                return
            }
            peer.readingHeader = false
            let plan = MediaFileHTTP.plan(request: Data(buffer[..<end.upperBound]), path: path, size: size, mime: mime)
            if plan.sendBody && plan.length > 0 {
                do {
                    let handle = try FileHandle(forReadingFrom: url)
                    peer.handle = handle
                    try handle.seek(toOffset: plan.offset)
                } catch { self.remove(id); return }
            }
            peer.connection.send(content: plan.header, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                if error != nil || !plan.sendBody || plan.length == 0 { self.remove(id) }
                else { self.sendChunk(id, remaining: plan.length) }
            })
        }
    }

    private func sendChunk(_ id: UUID, remaining: UInt64) {
        guard let peer = peers[id], let handle = peer.handle, remaining > 0 else { remove(id); return }
        do {
            guard let bytes = try handle.read(upToCount: Int(min(remaining, 128 * 1024))), !bytes.isEmpty else {
                remove(id); return
            }
            peer.connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                let rest = remaining - UInt64(bytes.count)
                if error != nil || rest == 0 { self.remove(id) }
                else { self.sendChunk(id, remaining: rest) }
            })
        } catch { remove(id) }
    }

    deinit { stopOnQueue() }
}
