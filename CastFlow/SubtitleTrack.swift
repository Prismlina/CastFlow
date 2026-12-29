import Foundation

struct SubtitleTrack: Hashable, Identifiable {
    let url: URL
    let label: String
    let language: String
    var id: String { url.absoluteString }

    init?(raw: String, label: String = "Subtitles", language: String = "") {
        guard raw.count <= 8192,
              let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.pathExtension.lowercased() == "vtt" else { return nil }
        self.url = url
        self.label = label.isEmpty ? "Subtitles" : String(label.prefix(80))
        self.language = String(language.prefix(24))
    }
}

struct ImportedSubtitle: Hashable {
    let data: Data
    let label: String
    let language: String
}

enum SubtitleFile {
    static let maxBytes = 1_000_000

    enum ParseError: LocalizedError {
        case size, encoding, format
        var errorDescription: String? {
            switch self {
            case .size: return "Choose a subtitle file smaller than 1 MB."
            case .encoding: return "The subtitle file must be UTF-8 or UTF-16 text."
            case .format: return "No valid subtitle cues were found. Use an SRT or WebVTT file."
            }
        }
    }

    static func prepare(_ data: Data, fileExtension: String) throws -> Data {
        guard data.count <= maxBytes else { throw ParseError.size }
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw ParseError.encoding }
        let text = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let result: String
        switch fileExtension.lowercased() {
        case "vtt":
            guard text.hasPrefix("WEBVTT"), text.contains("-->") else { throw ParseError.format }
            result = text + "\n"
        case "srt":
            let regex = try NSRegularExpression(pattern: #"^(\d{2,}:\d{2}:\d{2}),(\d{3})\s+-->\s+(\d{2,}:\d{2}:\d{2}),(\d{3})\s*$"#)
            var cues: [String] = []
            for block in text.components(separatedBy: "\n\n") {
                var lines = block.components(separatedBy: "\n")
                if let first = lines.first, Int(first.trimmingCharacters(in: .whitespaces)) != nil { lines.removeFirst() }
                guard let time = lines.first,
                    regex.firstMatch(in: time, range: NSRange(time.startIndex..., in: time)) != nil,
                    lines.count > 1 else { continue }
                let formatted = regex.stringByReplacingMatches(in: time, range: NSRange(time.startIndex..., in: time),
                    withTemplate: "$1.$2 --> $3.$4")
                cues.append(formatted + "\n" + lines.dropFirst().joined(separator: "\n"))
            }
            guard !cues.isEmpty else { throw ParseError.format }
            result = "WEBVTT\n\n" + cues.joined(separator: "\n\n") + "\n"
        default: throw ParseError.format
        }
        let output = Data(result.utf8)
        guard output.count <= maxBytes else { throw ParseError.size }
        return output
    }

    static let relayDemo = ImportedSubtitle(data: Data("WEBVTT\n\n00:00:00.500 --> 00:00:04.000\nCastFlow: browser relay + subtitles\n\n00:00:04.000 --> 00:00:08.000\nEnglish subtitles are on!\n\n00:00:08.000 --> 00:00:11.500\nLocal Wi-Fi relay test complete.\n".utf8),
                                           label: "CastFlow English relay captions", language: "en")

    static let demo = ImportedSubtitle(data: Data("WEBVTT\n\n00:00:00.000 --> 00:00:04.000\nCastFlow subtitle test — subtitles are on!\n".utf8),
                                      label: "CastFlow test captions", language: "en")
}
