import SwiftUI
import GoogleCast

final class CastController: NSObject, ObservableObject, GCKRequestDelegate {
    @Published private(set) var connected = false
    @Published private(set) var deviceName = ""
    @Published private(set) var status = "Connect to your TV box using the Cast icon."
    @Published private(set) var busy = false
    @Published private(set) var receiverPlayback = ""
    @Published private(set) var subtitleChoices: [SubtitleTrack] = []
    @Published private(set) var selectedSubtitle: String?
    @Published private(set) var localSubtitleActive = false
    @Published private(set) var localVideoActive = false
    @Published private(set) var liveRelayActive = false
    private var pendingRequest: GCKRequest?
    private var pendingTrack: GCKRequest?
    private var requestedSubtitle: String?
    private var pendingSelection: String?
    private let subtitleServer = SubtitleServer()
    private let mediaFileServer = MediaFileServer()
    private let hlsRelayServer = HLSRelayServer()
    private let browserBridgeServer = BrowserBridgeServer()
    @Published private(set) var browserBridgeActive = false
    private var loadGeneration = UUID()
    private var timer: Timer?

    private var session: GCKCastSession? { GCKCastContext.sharedInstance().sessionManager.currentCastSession }
    private var client: GCKRemoteMediaClient? { session?.remoteMediaClient }

    func start() {
        guard timer == nil else { return }
        update()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
    }
    private func update() {
        let ready = client != nil
        if ready != connected {
            connected = ready
            if !ready { resetSubtitleSession(); pendingRequest = nil; busy = false; status = "Connect to your TV box using the Cast icon." }
            else { status = "Connected. Choose a video to cast." }
        }
        let name = ready ? (session?.device.friendlyName ?? "TV box") : ""
        if name != deviceName { deviceName = name }
        let playback: String
        if let media = client?.mediaStatus {
            switch media.playerState {
            case .playing: playback = "TV reports playing"
            case .paused: playback = "TV reports paused"
            case .buffering: playback = "TV is buffering"
            case .idle:
                if media.idleReason == .error {
                    playback = "TV playback failed. Check stream access, format and codec."
                } else if media.idleReason == .finished { playback = "TV playback finished" }
                else { playback = "TV is idle" }
            default: playback = ""
            }
        } else { playback = "" }
        if receiverPlayback != playback { receiverPlayback = playback }
    }

    func cast(_ source: MediaSource, tracks: [SubtitleTrack] = [], selectedID: String? = nil, imported: ImportedSubtitle? = nil, live: Bool = false) {
        guard client != nil else { status = "Tap the Cast icon and choose your TV box first."; return }
        guard !busy else { return }
        resetSubtitleSession()
        let unique = tracks.reduce(into: [SubtitleTrack]()) { result, track in
            if !result.contains(where: { $0.id == track.id }) { result.append(track) }
        }
        let current = loadGeneration
        busy = true
        if source.url == HLSRelayPolicy.root {
            status = "Checking authorized HLS test stream…"
            hlsRelayServer.start { [weak self] result in
                guard let self, self.loadGeneration == current else { return }
                switch result {
                case .success(let link):
                    guard let served = MediaSource(raw: link.absoluteString, title: source.title, type: source.mime) else {
                        self.busy = false; self.status = "Could not create relay link."; self.resetSubtitleSession(); return
                    }
                    self.liveRelayActive = true
                    self.prepareSubtitles(served, tracks: unique, selectedID: selectedID, imported: imported, live: live && source.adaptive && source.url != HLSRelayPolicy.root, generation: current)
                case .failure(let error):
                    self.busy = false
                    self.status = "HLS relay unavailable: " + error.localizedDescription
                    self.resetSubtitleSession()
                }
            }
        } else if source.isLocalFile {
            status = "Starting local Wi-Fi video relay…"
            mediaFileServer.start(url: source.url, mime: source.mime) { [weak self] result in
                guard let self, self.loadGeneration == current else { return }
                switch result {
                case .success(let link):
                    guard let served = MediaSource(raw: link.absoluteString, title: source.title, type: source.mime) else {
                        self.busy = false; self.status = "Could not prepare local video."; self.resetSubtitleSession(); return
                    }
                    self.localVideoActive = true
                    self.prepareSubtitles(served, tracks: unique, selectedID: selectedID, imported: imported, live: live && source.adaptive && source.url != HLSRelayPolicy.root, generation: current)
                case .failure(let error):
                    self.busy = false; self.status = error.localizedDescription; self.resetSubtitleSession()
                }
            }
        } else {
            prepareSubtitles(source, tracks: unique, selectedID: selectedID, imported: imported, live: live && source.adaptive && source.url != HLSRelayPolicy.root, generation: current)
        }
    }

    func castBrowserBridge(_ page: BrowserBridgePage) {
        guard client != nil else { status = "Connect to your TV box first."; return }
        guard !busy, page.ready else { return }
        resetSubtitleSession()
        let current = loadGeneration
        busy = true; status = "Starting browser media bridge…"
        browserBridgeServer.start(size: page.size, reader: { [weak page] offset, length, completion in
            guard let page else { completion(.failure(BrowserBridgeServer.BridgeError.readFailed)); return }
            page.read(offset: offset, length: length, completion: completion)
        }) { [weak self] result in
            guard let self, self.loadGeneration == current else { return }
            switch result {
            case .success(let link):
                guard let media = MediaSource(raw: link.absoluteString, title: "CastFlow · browser-only bridge test", type: "video/mp4") else {
                    self.busy = false; self.resetSubtitleSession(); self.status = "Could not prepare browser relay."; return
                }
                self.browserBridgeActive = true
                self.prepareSubtitles(media, tracks: [], selectedID: nil, imported: SubtitleFile.relayDemo,
                                      live: false, generation: current)
            case .failure(let error):
                self.busy = false; self.resetSubtitleSession(); self.status = error.localizedDescription
            }
        }
    }

    private func prepareSubtitles(_ source: MediaSource, tracks unique: [SubtitleTrack],
                                  selectedID: String?, imported: ImportedSubtitle?, live: Bool, generation current: UUID) {
        if let imported {
            status = "Preparing imported subtitle…"
            subtitleServer.start(data: imported.data) { [weak self] result in
                guard let self, self.loadGeneration == current else { return }
                switch result {
                case .success(let url):
                    guard let track = SubtitleTrack(raw: url.absoluteString, label: imported.label, language: imported.language) else {
                        self.busy = false; self.status = "Could not prepare subtitle link."; self.resetSubtitleSession(); return
                    }
                    self.localSubtitleActive = true
                    self.load(source, tracks: [track] + unique, selectedID: track.id, live: live)
                case .failure(let error):
                    self.busy = false; self.status = error.localizedDescription; self.resetSubtitleSession()
                }
            }
        } else {
            load(source, tracks: unique, selectedID: selectedID, live: live)
        }
    }

    private func load(_ source: MediaSource, tracks: [SubtitleTrack], selectedID: String?, live: Bool) {
        guard let client else { busy = false; resetSubtitleSession(); status = "The TV box disconnected."; return }
        let metadata = GCKMediaMetadata()
        metadata.setString(source.title, forKey: kGCKMetadataKeyTitle)
        let builder = GCKMediaInformationBuilder(contentURL: source.url)
        builder.streamType = live ? .live : (source.adaptive ? .none : .buffered)
        builder.contentType = source.mime
        builder.metadata = metadata
        var mediaTracks: [GCKMediaTrack] = []
        var choices: [SubtitleTrack] = []
        let ordered = tracks.sorted { a, b in a.id == selectedID && b.id != selectedID }
        for track in ordered.prefix(21) {
            if let castTrack = GCKMediaTrack(identifier: choices.count + 1,
                                             contentIdentifier: track.url.absoluteString,
                                             contentType: "text/vtt", type: .text, textSubtype: .subtitles,
                                             name: track.label, languageCode: track.language.isEmpty ? nil : track.language,
                                             customData: nil) {
                mediaTracks.append(castTrack); choices.append(track)
            }
        }
        subtitleChoices = choices
        if !mediaTracks.isEmpty { builder.mediaTracks = mediaTracks }
        requestedSubtitle = selectedID
        let request = client.loadMedia(builder.build())
        pendingRequest = request
        status = "Sending video to \(deviceName)…"
        request.delegate = self
    }

    func chooseSubtitle(_ id: String?) {
        guard let client, !busy, pendingTrack == nil else { return }
        let ids: [NSNumber]
        if let id {
            guard let index = subtitleChoices.firstIndex(where: { $0.id == id }) else { return }
            ids = [NSNumber(value: index + 1)]
        } else { ids = [] }
        pendingSelection = id
        let request = client.setActiveTrackIDs(ids)
        pendingTrack = request
        request.delegate = self
        status = "Updating TV subtitles…"
    }

    func requestDidComplete(_ request: GCKRequest) {
        if request === pendingTrack {
            pendingTrack = nil
            selectedSubtitle = pendingSelection
            status = selectedSubtitle == nil ? "TV subtitles off." : "TV accepted subtitle selection."
            if localSubtitleActive { status += " Keep CastFlow open for imported files." }
            return
        }
        guard request === pendingRequest else { return }
        busy = false; pendingRequest = nil
        status = "Load request accepted. Check TV playback status below."
        if let requestedSubtitle { chooseSubtitle(requestedSubtitle) }
    }
    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        if request === pendingTrack {
            pendingTrack = nil; status = "TV could not activate subtitles (Cast error \((error as NSError).code)). Try a reachable WebVTT link."; return
        }
        guard request === pendingRequest else { return }
        busy = false; pendingRequest = nil; resetSubtitleSession()
        status = "TV rejected the load (Cast error \((error as NSError).code)). Check the format, receiver access and subtitles."
    }
    func request(_ request: GCKRequest, didAbortWith abortReason: GCKRequestAbortReason) {
        if request === pendingTrack { pendingTrack = nil; status = "Subtitle selection was not confirmed."; return }
        guard request === pendingRequest else { return }
        busy = false; pendingRequest = nil; resetSubtitleSession()
        status = "The load request ended before confirmation."
    }

    private func resetSubtitleSession() {
        loadGeneration = UUID()
        subtitleServer.stop()
        mediaFileServer.stop()
        hlsRelayServer.stop()
        browserBridgeServer.stop()
        browserBridgeActive = false
        liveRelayActive = false
        localVideoActive = false
        pendingTrack = nil
        requestedSubtitle = nil; pendingSelection = nil
        subtitleChoices = []; selectedSubtitle = nil; localSubtitleActive = false
    }

    func play() { _ = client?.play() }
    func pause() { _ = client?.pause() }
    func stop() { _ = client?.stop(); pendingRequest = nil; busy = false; resetSubtitleSession(); status = "Stop requested." }
    func controls() { if connected { GCKCastContext.sharedInstance().presentDefaultExpandedMediaControls() } }
    deinit { timer?.invalidate() }
}

struct NativeCastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> GCKUICastButton {
        let button = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        button.tintColor = UIColor(red: 0.41, green: 0.83, blue: 1, alpha: 1)
        button.accessibilityLabel = "Connect to Google Cast device"
        return button
    }
    func updateUIView(_ uiView: GCKUICastButton, context: Context) {}
}
