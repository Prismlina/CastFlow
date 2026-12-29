import Foundation

@main
struct SubtitleTests {
    static func main() throws {
        let srt = Data("1\r\n00:00:01,000 --> 00:00:03,500\r\nHello, world!\r\n\r\n2\r\n00:00:05,000 --> 00:00:08,000\r\nSecond line\r\n".utf8)
        let vtt = try SubtitleFile.prepare(srt, fileExtension: "srt")
        let converted = String(decoding: vtt, as: UTF8.self)
        precondition(converted.hasPrefix("WEBVTT\n\n"))
        precondition(converted.contains("00:00:01.000 --> 00:00:03.500\nHello, world!"))
        precondition(converted.contains("00:00:05.000 --> 00:00:08.000\nSecond line"))
        let again = try SubtitleFile.prepare(vtt, fileExtension: "vtt")
        precondition(again == vtt)
        precondition((try? SubtitleFile.prepare(Data("not a subtitle".utf8), fileExtension: "srt")) == nil)
        precondition((try? SubtitleFile.prepare(Data(repeating: 0, count: SubtitleFile.maxBytes + 1), fileExtension: "srt")) == nil)
        precondition(SubtitleTrack(raw: "https://example.test/a.vtt?token=abc") != nil)
        precondition(SubtitleTrack(raw: "https://user:pass@example.test/a.vtt") == nil)
        let path = "/random.vtt"
        func response(_ method: String, _ target: String) -> String {
            String(decoding: SubtitleHTTP.response(request: Data("\(method) \(target) HTTP/1.1\r\n\r\n".utf8),
                                                   path: path, bytes: vtt), as: UTF8.self)
        }
        let get = response("GET", path)
        precondition(get.contains("200 OK") && get.contains("Access-Control-Allow-Origin: *") && get.hasSuffix(converted))
        precondition(response("GET", "/private.txt").contains("404 Not Found"))
        precondition(!response("GET", "/private.txt").contains(converted))
        precondition(response("OPTIONS", path).contains("204 No Content"))
        precondition(!response("HEAD", path).contains(converted))
        precondition(response("POST", path).contains("405 Method Not Allowed"))
        precondition(MediaSource(raw: "https://example.test/clip.mp4")?.format == "MP4")
        precondition(MediaSource(raw: "https://example.test/live.m3u8")?.adaptive == true)
        precondition(MediaSource(raw: "https://example.test/manifest.mpd")?.mime == "application/dash+xml")
        precondition(MediaSource(raw: "https://example.test/clip.webm?hd=1")?.format == "WebM")
        precondition(MediaSource(raw: "https://example.test/dash", type: "application/dash+xml; charset=utf-8")?.adaptive == true)
        precondition(MediaSource(raw: "https://example.test/video", type: "video/webm")?.mime == "video/webm")
        precondition(MediaSource(raw: "https://example.test/page") == nil)
        precondition(MediaSource(raw: "blob:https://example.test/private", type: "video/mp4") == nil)
        precondition(MediaSource(raw: "https://user:pass@example.test/clip.webm") == nil)
        precondition(MediaSource.recognizedMIME("text/html") == nil)
        precondition(MediaSource(localFile: URL(fileURLWithPath: "/tmp/example.mp4"))?.isLocalFile == true)
        precondition(MediaSource(localFile: URL(fileURLWithPath: "/tmp/example.m3u8")) == nil)
        precondition(MediaSource(localFile: URL(string: "https://example.test/clip.mp4")!) == nil)
        let relayPath = "/test.mp4"
        func relay(_ method: String = "GET", _ target: String = "/test.mp4", _ range: String = "") -> MediaFileHTTP.Response {
            let header = range.isEmpty ? "" : "Range: \(range)\r\n"
            return MediaFileHTTP.plan(request: Data("\(method) \(target) HTTP/1.1\r\n\(header)\r\n".utf8),
                                      path: relayPath, size: 1000, mime: "video/mp4")
        }
        let entire = relay()
        precondition(entire.sendBody && entire.offset == 0 && entire.length == 1000)
        let part = relay("GET", relayPath, "bytes=10-19")
        precondition(part.sendBody && part.offset == 10 && part.length == 10)
        precondition(String(decoding: part.header, as: UTF8.self).contains("Content-Range: bytes 10-19/1000"))
        let tail = relay("GET", relayPath, "bytes=-50")
        precondition(tail.offset == 950 && tail.length == 50)
        let open = relay("GET", relayPath, "bytes=990-")
        precondition(open.offset == 990 && open.length == 10)
        precondition(relay("GET", relayPath, "bytes=990-2000").length == 10)
        precondition(!relay("HEAD").sendBody && relay("HEAD").length == 1000)
        precondition(!relay("OPTIONS").sendBody)
        precondition(String(decoding: relay("GET", "/other.mp4").header, as: UTF8.self).contains("404 Not Found"))
        for bad in ["bytes=1000-", "bytes=10-1", "bytes=-0", "bytes=1-2,3-4"] {
            let result = relay("GET", relayPath, bad)
            precondition(!result.sendBody && String(decoding: result.header, as: UTF8.self).contains("416 Range Not Satisfiable"))
        }
        print("Media formats, subtitle conversion, validation and local relay HTTP tests passed")
    }
}
