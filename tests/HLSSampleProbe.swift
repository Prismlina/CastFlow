import Foundation

// End-to-end test of the actual native relay listener on macOS loopback.
// The upstream media is the original silent test pattern committed in this repo.
@main
struct HLSSampleProbe {
    struct Failed: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
    static func require(_ condition: Bool, _ reason: String) throws {
        if !condition { throw Failed(reason: reason) }
    }
    @MainActor static func main() async {
        let server = HLSRelayServer()
        let subtitleServer = SubtitleServer()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 35
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel(); server.stop(); subtitleServer.stop() }
        do {
            print("Starting native relay against the original bundled HLS fixture via a private HTTP origin.")
            let fixture = URL(fileURLWithPath: "relay-sample", isDirectory: true)
            let root: URL = try await withCheckedThrowingContinuation { continuation in
                server.startOnLoopbackForTesting(directory: fixture) { result in continuation.resume(with: result) }
            }
            print("Native relay listener started; testing local playlist.")
            func get(_ url: URL, range: String? = nil, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
                var request = URLRequest(url: url)
                request.httpMethod = method
                if let range { request.setValue(range, forHTTPHeaderField: "Range") }
                let (data, response) = try await client.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw Failed(reason: "Non-HTTP relay response") }
                return (data, http)
            }
            let captions = SubtitleFile.relayDemo.data
            let subtitleURL: URL = try await withCheckedThrowingContinuation { continuation in
                subtitleServer.startOnLoopbackForTesting(data: captions) { continuation.resume(with: $0) }
            }
            let (playlist, response) = try await get(root)
            try require(response.statusCode == 200, "Relay playlist HTTP status was \(response.statusCode)")
            try require(response.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*", "Relay CORS missing")
            guard let rewritten = String(data: playlist, encoding: .utf8) else { throw Failed(reason: "Invalid playlist") }
            let routes = rewritten.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
            try require(routes.count == 4 && routes.allSatisfy { $0.hasPrefix("/") }, "Incorrect rewritten playlist")
            for (index, route) in routes.enumerated() {
                guard let url = URL(string: route, relativeTo: root)?.absoluteURL else { throw Failed(reason: "Invalid segment route") }
                let (bytes, result) = try await get(url)
                let expected = try Data(contentsOf: fixture.appendingPathComponent(String(format: "segment%02d.ts", index)))
                try require(result.statusCode == 200 && bytes == expected, "Relayed segment \(index) did not match original")
                if index == 0 {
                    let (part, partial) = try await get(url, range: "bytes=0-187")
                    try require(partial.statusCode == 206 && part == Data(expected.prefix(188)), "Byte range test failed")
                    let (head, headResponse) = try await get(url, method: "HEAD")
                    try require(head.isEmpty && headResponse.statusCode == 200, "HEAD test failed")
                }
                print("Segment \(index + 1)/4: exact match (\(bytes.count) bytes)")
            }
            let (_, denied) = try await get(URL(string: "/not-an-approved-route", relativeTo: root)!.absoluteURL)
            try require(denied.statusCode == 404, "Unexpected route was not rejected")
            let (vtt, vttResponse) = try await get(subtitleURL)
            try require(vttResponse.statusCode == 200 && vtt == captions, "Subtitle relay bytes did not match")
            try require(vttResponse.value(forHTTPHeaderField: "Content-Type")?.contains("text/vtt") == true, "Incorrect subtitle MIME")
            try require(vttResponse.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*", "Subtitle CORS missing")
            let (emptySubtitle, subtitleHead) = try await get(subtitleURL, method: "HEAD")
            try require(emptySubtitle.isEmpty && subtitleHead.statusCode == 200, "Subtitle HEAD failed")
            let (_, deniedSubtitle) = try await get(URL(string: "/not-a-subtitle", relativeTo: subtitleURL)!.absoluteURL)
            try require(deniedSubtitle.statusCode == 404, "Unexpected subtitle route was not rejected")
            print("SUBTITLE RELAY END-TO-END PASSED: timed WebVTT bytes, MIME, CORS, HEAD and unknown-route rejection.")
            print("HLS RELAY END-TO-END PASSED: local HTTP origin playlist, four segments, byte range, HEAD and unknown-route rejection.")
        } catch {
            print("HLS RELAY END-TO-END FAILED: \(error.localizedDescription) [\(error)]")
            // Cleanup before exiting, with a nonzero CI result.
            client.invalidateAndCancel(); server.stop(); subtitleServer.stop()
            exit(1)
        }
    }
}
