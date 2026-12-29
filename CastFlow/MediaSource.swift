import Foundation

struct MediaSource: Identifiable, Hashable {
    let url: URL
    let title: String
    let mime: String
    let subtitles: [SubtitleTrack]
    var id: String { url.absoluteString }
    var format: String {
        switch mime {
        case "application/x-mpegURL": return "HLS"
        case "application/dash+xml": return "DASH"
        case "video/webm": return "WebM"
        default: return "MP4"
        }
    }
    var adaptive: Bool { format == "HLS" || format == "DASH" }

    // Only the recognized standard MIME types; do not treat HTML as a stream.
    static func recognizedMIME(_ value: String) -> String? {
        let hint = value.lowercased().split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        switch hint {
        case "application/vnd.apple.mpegurl", "application/x-mpegurl", "application/mpegurl", "audio/mpegurl", "audio/x-mpegurl": return "application/x-mpegURL"
        case "application/dash+xml": return "application/dash+xml"
        case "video/webm": return "video/webm"
        case "video/mp4", "video/x-m4v": return "video/mp4"
        default: return nil
        }
    }
    var host: String { url.host ?? "Unknown host" }

    init?(raw: String, title: String = "", type: String = "", subtitles: [SubtitleTrack] = []) {
        guard raw.count <= 8192,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        if let declared = Self.recognizedMIME(type) { mime = declared }
        else {
            switch url.pathExtension.lowercased() {
            case "m3u8": mime = "application/x-mpegURL"
            case "mpd": mime = "application/dash+xml"
            case "webm": mime = "video/webm"
            case "mp4", "m4v": mime = "video/mp4"
            default: return nil
            }
        }
        self.url = url
        self.subtitles = subtitles
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = label.isEmpty ? (url.lastPathComponent.isEmpty ? host : url.lastPathComponent) : String(label.prefix(120))
    }

    static let demo = MediaSource(raw: "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4", title: "Flower · public test clip")!
}
