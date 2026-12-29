import Foundation

// Experimental source integration: only the public developer test source.
// No arbitrary hosts, redirects, cookies, keys, or browser data.
enum HLSRelayPolicy {
    static let root = URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8")!
    private static let prefix = "/videos/streaming/examples/bipbop_16x9/"
    enum Invalid: LocalizedError {
        case source, playlist
        var errorDescription: String? { "This test relay supports only the approved clear HLS sample and standard segment playlists." }
    }

    static func allowed(_ url: URL) -> Bool {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: true),
              c.scheme == "https", c.host == "devstreaming-cdn.apple.com", c.port == nil,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.percentEncodedPath.hasPrefix(prefix), !c.percentEncodedPath.contains("%"),
              !c.path.split(separator: "/").contains("..") else { return false }
        return ["m3u8", "ts", "m4s", "mp4", "aac", "vtt", "webvtt"].contains(url.pathExtension.lowercased())
    }

    static func mime(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "m3u8": return "application/vnd.apple.mpegurl"
        case "ts": return "video/mp2t"
        case "vtt", "webvtt": return "text/vtt"
        case "aac": return "audio/aac"
        default: return "video/mp4"
        }
    }

    static func rewrite(_ bytes: Data, from base: URL, map: (URL) -> String) throws -> Data {
        guard allowed(base), bytes.count <= 1024 * 1024,
              let text = String(data: bytes, encoding: .utf8) else { throw Invalid.playlist }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "#EXTM3U" else { throw Invalid.playlist }
        func mapped(_ raw: String) throws -> String {
            guard let url = URL(string: raw, relativeTo: base)?.absoluteURL, allowed(url) else { throw Invalid.source }
            return map(url)
        }
        let uri = try NSRegularExpression(pattern: #"URI="([^"]+)""#)
        var output: [String] = []
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = line.uppercased()
            if upper.hasPrefix("#EXT-X-KEY:") {
                guard upper == "#EXT-X-KEY:METHOD=NONE" else { throw Invalid.playlist }
                output.append(line); continue
            }
            if ["#EXT-X-SESSION-KEY", "#EXT-X-BYTERANGE", "#EXT-X-DEFINE", "#EXT-X-CONTENT-STEERING", "#EXT-X-PART:", "#EXT-X-PRELOAD-HINT"].contains(where: { upper.hasPrefix($0) }) {
                throw Invalid.playlist
            }
            if line.isEmpty { output.append(""); continue }
            if !line.hasPrefix("#") { output.append(try mapped(line)); continue }
            if upper.contains("URI=") {
                guard ["#EXT-X-MEDIA:", "#EXT-X-I-FRAME-STREAM-INF:", "#EXT-X-MAP:"].contains(where: { upper.hasPrefix($0) }),
                      !upper.contains("BYTERANGE") else { throw Invalid.playlist }
                let matches = uri.matches(in: line, range: NSRange(line.startIndex..., in: line))
                guard matches.count == 1, let capture = Range(matches[0].range(at: 1), in: line) else { throw Invalid.playlist }
                var replaced = line
                replaced.replaceSubrange(capture, with: try mapped(String(line[capture])))
                output.append(replaced)
            } else { output.append(line) }
        }
        return Data(output.joined(separator: "\n").utf8)
    }
}
