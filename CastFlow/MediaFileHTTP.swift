import Foundation

// A small HTTP response planner. It only recognizes a single random path.
// File bytes are read separately in bounded chunks by MediaFileServer.
struct MediaFileHTTP {
    struct Response {
        let header: Data
        let offset: UInt64
        let length: UInt64
        let sendBody: Bool
    }

    static func plan(request: Data, path: String, size: UInt64, mime: String) -> Response {
        func response(_ status: String, offset: UInt64 = 0, length: UInt64 = 0,
                      body: Bool = false, extra: String = "") -> Response {
            let header = "HTTP/1.1 \(status)\r\n" +
                "Content-Type: \(mime)\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\n" +
                "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, HEAD, OPTIONS\r\n" +
                "Access-Control-Allow-Headers: Range\r\nAccess-Control-Expose-Headers: Content-Length, Content-Range, Accept-Ranges\r\n" +
                "Cache-Control: no-store\r\nConnection: close\r\n" + extra + "\r\n"
            return Response(header: Data(header.utf8), offset: offset, length: length, sendBody: body)
        }
        guard request.count <= 16384, let raw = String(data: request, encoding: .utf8),
              let first = raw.components(separatedBy: "\r\n").first else { return response("400 Bad Request") }
        let parts = first.split(separator: " ")
        guard parts.count == 3 else { return response("400 Bad Request") }
        guard String(parts[1]) == path else { return response("404 Not Found") }
        let method = String(parts[0])
        if method == "OPTIONS" { return response("204 No Content") }
        guard method == "GET" || method == "HEAD" else {
            return response("405 Method Not Allowed", extra: "Allow: GET, HEAD, OPTIONS\r\n")
        }
        let ranges = raw.components(separatedBy: "\r\n").dropFirst().compactMap { line -> String? in
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "range" else { return nil }
            return String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        guard !ranges.isEmpty else { return response("200 OK", length: size, body: method == "GET") }
        func invalid() -> Response { response("416 Range Not Satisfiable", extra: "Content-Range: bytes */\(size)\r\n") }
        guard ranges.count == 1, size > 0 else { return invalid() }
        let range = ranges[0]
        guard range.lowercased().hasPrefix("bytes=") else { return invalid() }
        let bounds = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return invalid() }
        let start: UInt64
        let end: UInt64
        if bounds[0].isEmpty {
            guard let suffix = UInt64(bounds[1]), suffix > 0 else { return invalid() }
            start = size - min(suffix, size); end = size - 1
        } else {
            guard let firstByte = UInt64(bounds[0]), firstByte < size else { return invalid() }
            start = firstByte
            if bounds[1].isEmpty { end = size - 1 }
            else {
                guard let lastByte = UInt64(bounds[1]), lastByte >= start else { return invalid() }
                end = min(lastByte, size - 1)
            }
        }
        return response("206 Partial Content", offset: start, length: end - start + 1,
                        body: method == "GET", extra: "Content-Range: bytes \(start)-\(end)/\(size)\r\n")
    }
}
