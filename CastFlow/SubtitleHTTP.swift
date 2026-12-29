import Foundation

enum SubtitleHTTP {
    static func response(request: Data, path: String, bytes: Data) -> Data {
        let line = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        let parts = line.split(separator: " ")
        let method = parts.first.map(String.init) ?? ""
        let target = parts.count > 1 ? String(parts[1]) : ""
        let matches = target == path && parts.count == 3 && parts[2].hasPrefix("HTTP/")
        let status: String
        let length: Int
        let body: Data
        if !matches { status = "404 Not Found"; length = 0; body = Data() }
        else if method == "OPTIONS" { status = "204 No Content"; length = 0; body = Data() }
        else if method == "GET" || method == "HEAD" {
            status = "200 OK"; length = bytes.count; body = method == "GET" ? bytes : Data()
        } else { status = "405 Method Not Allowed"; length = 0; body = Data() }
        let headers = [
            "HTTP/1.1 \(status)", "Content-Type: text/vtt; charset=utf-8", "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, HEAD, OPTIONS", "Access-Control-Allow-Headers: Range, Content-Type",
            "Access-Control-Allow-Private-Network: true", "Content-Length: \(length)", "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff", "Connection: close", "", ""
        ].joined(separator: "\r\n")
        return Data(headers.utf8) + body
    }
}
