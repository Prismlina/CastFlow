import Foundation

// Network smoke test for the approved developer sample only.
// Fetches the root, one media playlist if necessary, and one segment.
@main
struct HLSSampleProbe {
    static func main() throws {
        func fetch(_ url: URL, max: Int) throws -> Data {
            guard HLSRelayPolicy.allowed(url) else { throw HLSRelayPolicy.Invalid.source }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let body = directory.appendingPathComponent("body")
            let headers = directory.appendingPathComponent("headers")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            process.arguments = ["--proto", "=https", "--fail", "--silent", "--show-error", "--max-time", "20",
                                 "--max-filesize", String(max), "--dump-header", headers.path, "--output", body.path, url.absoluteString]
            try process.run(); process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw HLSRelayPolicy.Invalid.source }
            let header = try String(contentsOf: headers, encoding: .utf8)
            guard header.components(separatedBy: "\n").contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "access-control-allow-origin: *"
            }) else { throw HLSRelayPolicy.Invalid.source }
            let data = try Data(contentsOf: body)
            guard !data.isEmpty, data.count <= max else { throw HLSRelayPolicy.Invalid.source }
            return data
        }
        func playlist(_ url: URL) throws -> [URL] {
            var urls: [URL] = []
            let bytes = try fetch(url, max: 1024 * 1024)
            let rewritten = try HLSRelayPolicy.rewrite(bytes, from: url) { link in
                urls.append(link); return "/probe/" + link.lastPathComponent
            }
            guard !rewritten.isEmpty else { throw HLSRelayPolicy.Invalid.playlist }
            return urls
        }
        var urls = try playlist(HLSRelayPolicy.root)
        for _ in 0..<3 {
            if urls.contains(where: { ["ts", "m4s", "mp4"].contains($0.pathExtension) }) { break }
            guard let next = urls.first(where: { $0.pathExtension == "m3u8" }) else { throw HLSRelayPolicy.Invalid.playlist }
            urls = try playlist(next)
        }
        guard let segment = urls.first(where: { ["ts", "m4s", "mp4"].contains($0.pathExtension) }) else {
            throw HLSRelayPolicy.Invalid.playlist
        }
        let bytes = try fetch(segment, max: 8 * 1024 * 1024)
        print("Approved sample playlist rewrite and one segment fetch succeeded (\(bytes.count) bytes). Physical Cast playback not checked.")
    }
}
