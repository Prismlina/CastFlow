import SwiftUI
import WebKit

private final class WeakMediaHandler: NSObject, WKScriptMessageHandler {
    weak var owner: BrowserModel?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var address = ""
    @Published private(set) var sources: [MediaSource] = []
    @Published private(set) var detectionStatus = "Start a video in the browser, then check Videos."
    @Published private(set) var loading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published var notice: String?
    @Published private(set) var adBlockEnabled = UserDefaults.standard.object(forKey: "castflow.adblock") as? Bool ?? true
    @Published private(set) var adBlockStatus = "Preparing ad blocker…"
    private var adBlockRules: WKContentRuleList?
    private var adBlockCompiling = false
    private var queuedNavigation: URL?
    @Published private(set) var bookmarks: [String] = UserDefaults.standard.stringArray(forKey: "castflow.bookmarks") ?? []
    let webView: WKWebView
    private let bridge = WeakMediaHandler()
    private let world = WKContentWorld.world(name: "CastFlowMedia")
    private var frames: [String: (Date, [MediaSource], [String: Int])] = [:]
    private var direct: MediaSource?
    private var timer: Timer?

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        bridge.owner = self
        webView.configuration.userContentController.add(bridge, contentWorld: world, name: "castFlowMedia")
        if let file = Bundle.main.url(forResource: "detect", withExtension: "js"),
           let code = try? String(contentsOf: file, encoding: .utf8) {
            webView.configuration.userContentController.addUserScript(WKUserScript(source: code, injectionTime: .atDocumentStart,
                forMainFrameOnly: false, in: world))
        } else { notice = "Video detector resource is missing. Direct links still work." }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        configureAdBlock(reload: false)
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refreshSources() }
    }

    deinit { timer?.invalidate() }

    func go(_ input: String? = nil) {
        var value = (input ?? address).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if !value.contains("://") { value = "https://" + value }
        guard let u = URL(string: value), ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
              let host = u.host, !host.isEmpty, u.user == nil, u.password == nil else {
            notice = "Enter a valid HTTP or HTTPS website address."
            return
        }
        address = u.absoluteString
        notice = nil
        if adBlockEnabled && adBlockCompiling { queuedNavigation = u; return }
        webView.load(URLRequest(url: u))
    }

    // A real browser-only blob video of our own test pattern. The page publishes
    // a separate HLS representation; the browser detector must find that only.
    func openBrowserRelayTest() {
        guard let directory = Bundle.main.url(forResource: "relay-sample", withExtension: nil),
              let template = try? String(contentsOf: directory.appendingPathComponent("browser-demo.html"), encoding: .utf8),
              let video = try? Data(contentsOf: directory.appendingPathComponent("browser-demo.mp4")) else {
            notice = "Bundled browser test is missing."; return
        }
        let html = template.replacingOccurrences(of: "__VIDEO_BASE64__", with: video.base64EncodedString())
            .replacingOccurrences(of: "__CAPTIONS_BASE64__", with: SubtitleFile.relayDemo.data.base64EncodedString())
        queuedNavigation = nil
        address = "CastFlow browser relay test"
        webView.loadHTMLString(html, baseURL: URL(string: "https://castflow.invalid/"))
    }

    func setAdBlock(_ enabled: Bool) {
        adBlockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "castflow.adblock")
        configureAdBlock(reload: true)
    }

    private func configureAdBlock(reload: Bool) {
        let controller = webView.configuration.userContentController
        if let rules = adBlockRules { controller.remove(rules) }
        guard adBlockEnabled else {
            adBlockStatus = "Off"
            if let url = queuedNavigation { queuedNavigation = nil; webView.load(URLRequest(url: url)) }
            else if reload && webView.url != nil { webView.reload() }
            return
        }
        if let rules = adBlockRules {
            controller.add(rules); adBlockStatus = "On • common ad and tracker domains"
            if reload && webView.url != nil { webView.reload() }
            return
        }
        guard !adBlockCompiling else { return }
        guard let file = Bundle.main.url(forResource: "ad-rules", withExtension: "json"),
              let json = try? String(contentsOf: file, encoding: .utf8) else {
            adBlockStatus = "Rules missing"; return
        }
        adBlockCompiling = true
        adBlockStatus = "Preparing ad blocker…"
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "castflow-adblock-v1",
            encodedContentRuleList: json) { [weak self] rules, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.adBlockCompiling = false
                self.adBlockRules = rules
                if self.adBlockEnabled {
                    if let rules {
                        self.webView.configuration.userContentController.add(rules)
                        self.adBlockStatus = "On • common ad and tracker domains"
                    } else { self.adBlockStatus = "Unavailable • rules failed to compile" }
                }
                if let url = self.queuedNavigation {
                    self.queuedNavigation = nil; self.webView.load(URLRequest(url: url))
                } else if self.adBlockEnabled && self.webView.url != nil { self.webView.reload() }
            }
        }
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }
    func reload() { webView.reload() }
    func stop() { webView.stopLoading(); loading = false }
    func toggleBookmark() {
        guard let url = webView.url?.absoluteString, url.hasPrefix("http") else { return }
        if bookmarks.contains(url) { bookmarks.removeAll { $0 == url } } else { bookmarks.insert(url, at: 0) }
        UserDefaults.standard.set(bookmarks, forKey: "castflow.bookmarks")
    }
    func removeBookmark(_ value: String) {
        bookmarks.removeAll { $0 == value }
        UserDefaults.standard.set(bookmarks, forKey: "castflow.bookmarks")
    }
    var bookmarked: Bool { bookmarks.contains(webView.url?.absoluteString ?? "") }

    fileprivate func receive(_ message: WKScriptMessage) {
        guard message.name == "castFlowMedia",
              let body = message.body as? [String: Any],
              let frame = body["frame"] as? String, frame.count < 150,
              let items = body["items"] as? [[String: Any]] else { return }
        frames[frame] = (Date(), items.prefix(40).compactMap {
            guard let raw = $0["url"] as? String else { return nil }
            let tracks = ($0["tracks"] as? [[String: String]] ?? []).prefix(20).compactMap {
                SubtitleTrack(raw: $0["url"] ?? "", label: $0["label"] ?? "", language: $0["language"] ?? "")
            }
            return MediaSource(raw: raw, title: $0["title"] as? String ?? "", type: $0["type"] as? String ?? "", subtitles: tracks, live: $0["live"] as? Bool ?? false)
        }, body["diagnostics"] as? [String: Int] ?? [:])
        refreshSources()
    }

    private func refreshSources() {
        frames = frames.filter { Date().timeIntervalSince($0.value.0) < 12 }
        var unique: [String: MediaSource] = [:]
        if let direct { unique[direct.id] = direct }
        for (_, value) in frames { for source in value.1 { unique[source.id] = source } }
        let updated = unique.values.sorted { $0.id < $1.id }
        if sources != updated { sources = updated }
        let count: (String) -> Int = { key in
            self.frames.values.reduce(0) { $0 + min(1000, max(0, $1.2[key] ?? 0)) }
        }
        let status: String
        if !updated.isEmpty {
            status = "\(updated.count) compatible video link(s) found. Select one to cast."
        } else if count("protected") > 0 {
            status = "This page has a protected video. Use its official casting feature."
        } else if count("browserOnly") > 0 {
            status = "Browser-only video detected. No publisher-provided compatible alternative was found. Use the provider’s official Cast feature."
        } else if count("unsupported") > 0 {
            status = "A video is present, but no recognized directly accessible MP4, HLS, DASH or WebM link is available."
        } else if count("videos") > 0 {
            status = "A video player is present. Start playback and wait a few seconds."
        } else if !frames.isEmpty {
            status = "No accessible HTML video player found on this page. Start playback and wait a few seconds."
        } else {
            status = "Start a video in the browser, then check Videos."
        }
        if detectionStatus != status { detectionStatus = status }
    }

    private func syncNavigation() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let u = webView.url, ["http", "https"].contains(u.scheme ?? "") { address = u.absoluteString }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true; notice = nil; frames.removeAll(); direct = nil; sources = []; detectionStatus = "Looking for video…"; syncNavigation()
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false; syncNavigation()
        refreshSources()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false; syncNavigation(); if (error as NSError).code != NSURLErrorCancelled { notice = error.localizedDescription }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        // Only a user-opened top-level media response, not requests inside a website.
        if navigationResponse.isForMainFrame,
           let response = navigationResponse.response as? HTTPURLResponse,
           (200..<300).contains(response.statusCode),
           let url = response.url, let mime = response.mimeType,
           let recognized = MediaSource.recognizedMIME(mime),
           let source = MediaSource(raw: url.absoluteString, type: recognized) {
            direct = source
            refreshSources()
            if !navigationResponse.canShowMIMEType {
                loading = false
                notice = "Direct media link found. Open Videos to send it to your TV."
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Open a user-selected new-window link in this tab, not unsolicited popups.
        if navigationAction.targetFrame == nil, navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url, ["http", "https"].contains(url.scheme ?? "") {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

struct BrowserSurface: UIViewRepresentable {
    let model: BrowserModel
    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
