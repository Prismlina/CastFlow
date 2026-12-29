import Foundation
import Network

enum HLSRelayNetworkError: LocalizedError {
    case noWifi, sourceRejected, status(Int), cors, oversized, empty
    var errorDescription: String? {
        switch self {
        case .noWifi: return "Connect to the same Wi-Fi as the TV."
        case .sourceRejected: return "The test origin or a redirect was rejected."
        case .status(let code): return "The test origin returned HTTP \(code)."
        case .cors: return "The test origin did not advertise public cross-origin access."
        case .oversized: return "The test object exceeds the relay size limit."
        case .empty: return "The test origin returned an empty response."
        }
    }
}

// A bounded, credential-free fetch of one approved object at a time.
private final class HLSRelayFetch: NSObject, URLSessionDataDelegate {
    private var session: URLSession?
    private var bytes = Data()
    private var accepted = false
    private var responseFailure: Error?
    private var done = false
    private let limit: Int
    private let expectedURL: URL
    private let completion: (Result<Data, Error>) -> Void

    init(url: URL, transport: URL, completion: @escaping (Result<Data, Error>) -> Void) {
        limit = url.pathExtension == "m3u8" ? 1024 * 1024 : 8 * 1024 * 1024
        self.completion = completion
        self.expectedURL = transport
        super.init()
        guard HLSRelayPolicy.allowed(url), transport.scheme == "http", transport.host == "127.0.0.1", transport.port != nil, transport.user == nil, transport.password == nil, transport.query == nil, transport.fragment == nil else { finish(.failure(HLSRelayPolicy.Invalid.source)); return }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        let client = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        session = client
        client.dataTask(with: transport).resume()
    }
    func cancel() { session?.invalidateAndCancel(); session = nil }
    private func finish(_ result: Result<Data, Error>) {
        guard !done else { return }
        done = true
        session?.finishTasksAndInvalidate(); session = nil
        completion(result)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.url == expectedURL else {
            responseFailure = HLSRelayNetworkError.sourceRejected; completionHandler(.cancel); return
        }
        guard http.statusCode == 200 else {
            responseFailure = HLSRelayNetworkError.status(http.statusCode); completionHandler(.cancel); return
        }
        guard http.value(forHTTPHeaderField: "Access-Control-Allow-Origin")?.trimmingCharacters(in: .whitespaces) == "*" else {
            responseFailure = HLSRelayNetworkError.cors; completionHandler(.cancel); return
        }
        guard response.expectedContentLength <= Int64(limit) else {
            responseFailure = HLSRelayNetworkError.oversized; completionHandler(.cancel); return
        }
        accepted = true; completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard bytes.count <= limit - data.count else { responseFailure = HLSRelayNetworkError.oversized; dataTask.cancel(); return }
        bytes.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let responseFailure { finish(.failure(responseFailure)) }
        else if let error { finish(.failure(error)) }
        else if accepted && !bytes.isEmpty { finish(.success(bytes)) }
        else { finish(.failure(HLSRelayNetworkError.empty)) }
    }
}

final class HLSRelayServer {
    private var listener: NWListener?
    private let origin = HLSFixtureOrigin()
    private var peers: [UUID: NWConnection] = [:]
    private var fetches: [UUID: HLSRelayFetch] = [:]
    private var routes: [String: URL] = [:]
    private var names: [URL: String] = [:]
    private var token = UUID().uuidString.lowercased()
    private var generation = UUID()

    func start(completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        guard let ip = SubtitleServer.wifiIPv4() else {
            completion(.failure(HLSRelayNetworkError.noWifi)); return
        }
        guard let directory = Bundle.main.url(forResource: "relay-sample", withExtension: nil) else {
            completion(.failure(HLSRelayPolicy.Invalid.source)); return
        }
        startBound(ip: ip, interface: .wifi, directory: directory, completion: completion)
    }
#if CASTFLOW_TEST
    // Build-time test access only. The iPhone app uses the Wi-Fi interface.
    func startOnLoopbackForTesting(directory: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        stop()
        startBound(ip: "127.0.0.1", interface: .loopback, directory: directory, completion: completion)
    }
#endif
    private func startBound(ip: String, interface: NWInterface.InterfaceType, directory: URL,
                            completion: @escaping (Result<URL, Error>) -> Void) {
        let current = generation
        origin.start(directory: directory) { [weak self] result in
            guard let self, self.generation == current else { return }
            do {
                _ = try result.get()
                self.preflight(ip: ip, interface: interface, generation: current, completion: completion)
            } catch { self.stop(); completion(.failure(error)) }
        }
    }

    private func preflight(ip: String, interface: NWInterface.InterfaceType, generation current: UUID,
                           completion: @escaping (Result<URL, Error>) -> Void) {
        let rootPath = route(HLSRelayPolicy.root)
        let id = UUID()
        guard let transport = origin.transportURL(for: HLSRelayPolicy.root) else {
            stop(); completion(.failure(HLSRelayPolicy.Invalid.source)); return
        }
        fetches[id] = HLSRelayFetch(url: HLSRelayPolicy.root, transport: transport) { [weak self] result in
            guard let self, self.generation == current else { return }
            self.fetches.removeValue(forKey: id)
            do {
                _ = try HLSRelayPolicy.rewrite(result.get(), from: HLSRelayPolicy.root, map: self.route)
                self.listen(ip: ip, interface: interface, path: rootPath, generation: current, completion: completion)
            } catch { self.stop(); completion(.failure(error)) }
        }
    }

    private func route(_ url: URL) -> String {
        if let name = names[url] { return name }
        let path = "/\(token)/\(UUID().uuidString.lowercased()).\(url.pathExtension)"
        // Bound the routing table. The developer example is a finite VOD playlist.
        guard routes.count < 8192 else { return "/unavailable" }
        routes[path] = url; names[url] = path
        return path
    }

    private func listen(ip: String, interface: NWInterface.InterfaceType, path: String, generation current: UUID,
                        completion: @escaping (Result<URL, Error>) -> Void) {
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
                        finish(.failure(HLSRelayPolicy.Invalid.source)); self.stop(); return
                    }
                    finish(.success(url))
                case .failed: finish(.failure(HLSRelayPolicy.Invalid.source)); self.stop()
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
                self.read(id, buffer: Data())
                DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in self?.remove(id) }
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
            var input = buffer; if let data { input.append(data) }
            guard error == nil, input.count <= 16384 else { self.remove(id); return }
            guard let end = input.range(of: Data("\r\n\r\n".utf8)) else {
                if complete { self.remove(id) } else { self.read(id, buffer: input) }
                return
            }
            self.serve(id, request: Data(input[..<end.upperBound]))
        }
    }

    private func serve(_ id: UUID, request: Data) {
        guard let line = String(data: request, encoding: .utf8)?.components(separatedBy: "\r\n").first else {
            remove(id); return
        }
        let fields = line.split(separator: " ")
        guard fields.count == 3, let url = routes[String(fields[1])] else { error(id, status: "404 Not Found"); return }
        let method = String(fields[0]), path = String(fields[1])
        if method == "OPTIONS" {
            send(id, data: MediaFileHTTP.plan(request: request, path: path, size: 0, mime: HLSRelayPolicy.mime(url)).header)
            return
        }
        guard ["GET", "HEAD"].contains(method) else { error(id, status: "405 Method Not Allowed"); return }
        guard let transport = origin.transportURL(for: url) else { error(id, status: "404 Not Found"); return }
        fetches[id] = HLSRelayFetch(url: url, transport: transport) { [weak self] result in
            guard let self, self.peers[id] != nil else { return }
            self.fetches.removeValue(forKey: id)
            do {
                let received = try result.get()
                let bytes = url.pathExtension == "m3u8" ? try HLSRelayPolicy.rewrite(received, from: url, map: self.route) : received
                let plan = MediaFileHTTP.plan(request: request, path: path, size: UInt64(bytes.count), mime: HLSRelayPolicy.mime(url))
                var output = plan.header
                if plan.sendBody && plan.length > 0 {
                    let start = Int(plan.offset), end = Int(plan.offset + plan.length)
                    output.append(bytes[start..<end])
                }
                self.send(id, data: output)
            } catch { print("HLS test object failed: \(error.localizedDescription)"); self.error(id, status: "502 Bad Gateway") }
        }
    }

    private func error(_ id: UUID, status: String) {
        send(id, data: Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n".utf8))
    }
    private func send(_ id: UUID, data: Data) {
        peers[id]?.send(content: data, completion: .contentProcessed { [weak self] _ in self?.remove(id) })
    }
    private func remove(_ id: UUID) {
        fetches.removeValue(forKey: id)?.cancel()
        peers.removeValue(forKey: id)?.cancel()
    }
    func stop() {
        generation = UUID()
        origin.stop()
        listener?.cancel(); listener = nil
        for fetch in fetches.values { fetch.cancel() }; fetches.removeAll()
        for peer in peers.values { peer.cancel() }; peers.removeAll()
        token = UUID().uuidString.lowercased()
        routes.removeAll(); names.removeAll()
    }
    deinit { stop() }
}
