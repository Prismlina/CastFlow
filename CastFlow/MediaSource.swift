import Foundation

struct MediaSource: Identifiable, Hashable {
    let url: URL
    let title: String
    let mime: String
    let subtitles: [SubtitleTrack]
    var id: String { url.absoluteString }
    var format: String { mime == "application/x-mpegURL" ? "HLS" : "MP4" }
    var host: String { url.host ?? "Unknown host" }

    init?(raw: String, title: String = "", type: String = "", subtitles: [SubtitleTrack] = []) {
        guard raw.count <= 8192,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        let hint = type.lowercased().split(separator: ";").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let ext = url.pathExtension.lowercased()
        if ext == "m3u8" || ["application/vnd.apple.mpegurl", "application/x-mpegurl", "application/mpegurl", "audio/mpegurl", "audio/x-mpegurl"].contains(hint) {
            mime = "application/x-mpegURL"
        } else if ext == "mp4" || ext == "m4v" || ["video/mp4", "video/x-m4v"].contains(hint) {
            mime = "video/mp4"
        } else { return nil }
        self.url = url
        self.subtitles = subtitles
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = label.isEmpty ? (url.lastPathComponent.isEmpty ? host : url.lastPathComponent) : String(label.prefix(120))
    }

    static let demo = MediaSource(raw: "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4", title: "Flower · public test clip")!
}
