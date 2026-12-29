import Foundation
import WebKit
import Combine

// Dedicated ephemeral WebKit view, never used for ordinary browsing.
// The only producer is a bundled original fixture; no extraction from other pages.
final class BrowserBridgePage: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published private(set) var ready = false
    @Published private(set) var status = "Open the bundled browser-only test."
    private(set) var size: UInt64 = 0
    private var expectedSize: UInt64 = 0
    private var navigation: WKNavigation?
    private var generation = UUID()
    private var pending: ((Result<UInt64, Error>) -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
#if os(iOS)
        config.allowsInlineMediaPlayback = true
#endif
        config.mediaTypesRequiringUserActionForPlayback = .all
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
    }

    func openBundledTest() {
        guard let directory = Bundle.main.url(forResource: "relay-sample", withExtension: nil) else {
            status = "Browser bridge resources missing."; return
        }
        open(directory: directory) { _ in }
    }
    func open(directory: URL, completion: @escaping (Result<UInt64, Error>) -> Void) {
        reset()
        do {
            let videoURL = directory.appendingPathComponent("browser-demo.mp4")
            let count = try videoURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard count > 0, UInt64(count) <= BrowserBridgeServer.maxBytes else { throw BrowserBridgeServer.BridgeError.invalidSource }
            let video = try Data(contentsOf: videoURL)
            guard video.count == count else { throw BrowserBridgeServer.BridgeError.invalidSource }
            let template = try String(contentsOf: directory.appendingPathComponent("bridge-demo.html"), encoding: .utf8)
            let html = template.replacingOccurrences(of: "__VIDEO_BASE64__", with: video.base64EncodedString())
                .replacingOccurrences(of: "__CAPTIONS_BASE64__", with: SubtitleFile.relayDemo.data.base64EncodedString())
            expectedSize = UInt64(count); pending = completion
            let current = generation
            status = "Preparing browser-owned blob…"
            navigation = webView.loadHTMLString(html, baseURL: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
                guard let self, self.generation == current, self.pending != nil else { return }
                self.finish(.failure(BrowserBridgeServer.BridgeError.invalidSource))
            }
        } catch { status = error.localizedDescription; completion(.failure(error)) }
    }

    func read(offset: UInt64, length: Int, completion: @escaping (Result<Data, Error>) -> Void) {
        guard ready, length > 0, length <= BrowserBridgeServer.chunkSize,
              offset < size, UInt64(length) <= size - offset else {
            completion(.failure(BrowserBridgeServer.BridgeError.invalidSource)); return
        }
        let current = generation
        webView.callAsyncJavaScript("return await window.castFlowBridge.read(offset, length)",
            arguments: ["offset": Int(offset), "length": length], in: nil, in: .page) { [weak self] result in
                guard let self, self.generation == current, self.ready else {
                    completion(.failure(BrowserBridgeServer.BridgeError.readFailed)); return
                }
                switch result {
                case .success(let value):
                    guard let encoded = value as? String, encoded.count <= 4 * (length + 2) / 3 + 4,
                          let bytes = Data(base64Encoded: encoded), bytes.count == length else {
                        completion(.failure(BrowserBridgeServer.BridgeError.readFailed)); return
                    }
                    completion(.success(bytes))
                case .failure(let error): completion(.failure(error))
                }
            }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only local HTML created by open(directory:). No remote navigations or new windows.
        let scheme = action.request.url?.scheme?.lowercased()
        let initial = pending != nil && action.targetFrame?.isMainFrame != false &&
            ((scheme == "about" && action.request.url?.absoluteString == "about:blank") || scheme == "data")
        decisionHandler(initial ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard self.navigation === navigation, pending != nil else { return }
        let current = generation
        webView.callAsyncJavaScript("return window.castFlowBridge.describe()",
            arguments: [:], in: nil, in: .page) { [weak self] result in
                guard let self, self.generation == current, self.pending != nil else { return }
                switch result {
                case .success(let value):
                    guard let info = value as? [String: Any], let count = info["size"] as? NSNumber,
                          count.uint64Value == self.expectedSize, info["blobOnly"] as? Bool == true,
                          info["hasAlternate"] as? Bool == false else {
                        self.finish(.failure(BrowserBridgeServer.BridgeError.invalidSource)); return
                    }
                    self.finish(.success(count.uint64Value))
                case .failure(let error): self.finish(.failure(error))
                }
            }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation, pending != nil { finish(.failure(error)) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if self.navigation === navigation, pending != nil { finish(.failure(error)) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if pending != nil { finish(.failure(BrowserBridgeServer.BridgeError.readFailed)) }
        else { ready = false; status = "Browser stopped. Reopen the test." }
    }
    private func finish(_ result: Result<UInt64, Error>) {
        let completion = pending; pending = nil
        switch result {
        case .success(let count): size = count; ready = true; status = "Browser blob ready. No alternate media link."
        case .failure(let error): ready = false; size = 0; status = error.localizedDescription
        }
        completion?(result)
    }
    func reset() {
        generation = UUID()
        expectedSize = 0; size = 0; ready = false; navigation = nil
        let old = pending; pending = nil
        webView.stopLoading()
        old?(.failure(BrowserBridgeServer.BridgeError.invalidSource))
        status = "Open the bundled browser-only test."
    }
}
