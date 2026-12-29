import Foundation
import WebKit
import AppKit

// Uses a real WKWebView, the app's exact provider page, and the actual HTTP relay.
// The receiver here is a repeatable HTTP client, not physical Chromecast hardware.
@main
struct BrowserBridgeProbe {
    struct Failed: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }
    static func require(_ condition: Bool, _ reason: String) throws {
        if !condition { throw Failed(reason: reason) }
    }
    @MainActor static func main() async {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let page = BrowserBridgePage()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page.webView
        window.orderFront(nil)
        let bridge = BrowserBridgeServer()
        let subtitleServer = SubtitleServer()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 35
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel(); bridge.stop(); subtitleServer.stop(); page.reset(); window.orderOut(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 100) {
            print("BROWSER BRIDGE END-TO-END FAILED: test timed out")
            exit(1)
        }
        do {
            print("Starting real WebKit browser-only source (no alternate link).")
            let fixture = URL(fileURLWithPath: "relay-sample", isDirectory: true)
            let expected = try Data(contentsOf: fixture.appendingPathComponent("browser-demo.mp4"))
            let size: UInt64 = try await withCheckedThrowingContinuation { continuation in
                page.open(directory: fixture) { continuation.resume(with: $0) }
            }
            try require(page.ready && size == UInt64(expected.count), "Browser-only blob metadata mismatch")
            print("Real WebKit confirmed blob-only video with no alternate link (\(size) bytes).")
            let root: URL = try await withCheckedThrowingContinuation { continuation in
                bridge.startOnLoopbackForTesting(size: size, reader: { offset, length, completion in
                    page.read(offset: offset, length: length, completion: completion)
                }) { continuation.resume(with: $0) }
            }
            let captions = SubtitleFile.relayDemo.data
            let subtitle: URL = try await withCheckedThrowingContinuation { continuation in
                subtitleServer.startOnLoopbackForTesting(data: captions) { continuation.resume(with: $0) }
            }
            func get(_ url: URL, range: String? = nil, method: String = "GET") async throws -> (Data, HTTPURLResponse) {
                var request = URLRequest(url: url)
                request.httpMethod = method
                if let range { request.setValue(range, forHTTPHeaderField: "Range") }
                let (data, response) = try await client.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw Failed(reason: "Non-HTTP response") }
                return (data, http)
            }
            let (full, response) = try await get(root)
            try require(response.statusCode == 200 && full == expected, "Full HTTP stream differs from WebKit source")
            try require(response.value(forHTTPHeaderField: "Content-Type") == "video/mp4", "MP4 MIME missing")
            try require(response.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*", "Video CORS missing")
            print("Browser blob streamed in bounded chunks: byte-for-byte match.")
            let (part, partial) = try await get(root, range: "bytes=32760-65551")
            try require(partial.statusCode == 206 && part == Data(expected[32760..<65552]), "Browser range differs")
            let (tail, suffix) = try await get(root, range: "bytes=-400")
            try require(suffix.statusCode == 206 && tail == Data(expected.suffix(400)), "Browser suffix differs")
            let (head, headResponse) = try await get(root, method: "HEAD")
            try require(head.isEmpty && headResponse.statusCode == 200, "Browser HEAD failed")
            let (_, invalid) = try await get(root, range: "bytes=\(size)-")
            try require(invalid.statusCode == 416, "Invalid range was not rejected")
            let (_, denied) = try await get(URL(string: "/not-approved.mp4", relativeTo: root)!.absoluteURL)
            try require(denied.statusCode == 404, "Unexpected route was not rejected")
            let (vtt, vttResponse) = try await get(subtitle)
            try require(vttResponse.statusCode == 200 && vtt == captions, "Subtitle bytes differ")
            try require(vttResponse.value(forHTTPHeaderField: "Content-Type")?.contains("text/vtt") == true, "Subtitle MIME missing")
            try require(vttResponse.value(forHTTPHeaderField: "Access-Control-Allow-Origin") == "*", "Subtitle CORS missing")
            print("BROWSER BRIDGE END-TO-END PASSED: real WebKit blob without alternate, complete and ranged MP4 delivery, HEAD, invalid requests and timed WebVTT.")
        } catch {
            print("BROWSER BRIDGE END-TO-END FAILED: \(error.localizedDescription) [\(error)]")
            client.invalidateAndCancel(); bridge.stop(); subtitleServer.stop(); page.reset(); window.orderOut(nil)
            exit(1)
        }
    }
}
