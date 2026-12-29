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
        print("Subtitle conversion, validation and HTTP response tests passed")
    }
}
