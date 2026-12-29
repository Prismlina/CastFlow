import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct ContentView: View {
    @StateObject private var browser = BrowserModel()
    @StateObject private var cast = CastController()
    @StateObject private var bridge = BrowserBridgePage()
    @State private var showBridgeTest = false
    @State private var tab = 0
    @State private var directURL = ""
    @State private var directType = ""
    @State private var selected: MediaSource?
    @State private var showBookmarks = false
    @State private var showVideoImporter = false
    @State private var videoImportError: String?
    @FocusState private var addressFocused: Bool
    private let accent = Color(red: 0.41, green: 0.83, blue: 1)
    private let background = Color(red: 0.055, green: 0.075, blue: 0.105)

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            // Keep the browser alive while switching sections.
            ZStack {
                browserPane.opacity(tab == 0 && !showBridgeTest ? 1 : 0).allowsHitTesting(tab == 0 && !showBridgeTest).accessibilityHidden(tab != 0 || showBridgeTest)
                if showBridgeTest { bridgePane.opacity(tab == 0 ? 1 : 0).allowsHitTesting(tab == 0).accessibilityHidden(tab != 0) }
                if tab == 1 { sourcesPane }
                if tab == 2 { settingsPane }
            }
            Divider()
            if cast.connected { remoteBar; Divider() }
            tabBar
        }
        .background(background)
        .tint(accent)
        .onAppear { cast.start() }
        .sheet(item: $selected) { media in
            CastSheet(media: media, cast: cast).presentationDetents([.large])
        }
        .sheet(isPresented: $showBookmarks) { bookmarksSheet }
        .fileImporter(isPresented: $showVideoImporter, allowedContentTypes: [.mpeg4Movie, UTType(filenameExtension: "m4v") ?? .movie, UTType(filenameExtension: "webm") ?? .movie]) { result in
            do {
                let url = try result.get()
                guard let source = MediaSource(localFile: url) else {
                    videoImportError = "Choose an MP4, M4V or WebM file."; return
                }
                videoImportError = nil
                selected = source
            } catch { videoImportError = error.localizedDescription }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.13)).frame(width: 43, height: 43)
                Image(systemName: "play.rectangle.fill").font(.title2).foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("CastFlow").font(.title2.bold())
                HStack(spacing: 5) {
                    Circle().fill(cast.connected ? Color.green : Color.secondary).frame(width: 7, height: 7)
                    Text(cast.connected ? cast.deviceName : "Not connected").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            NativeCastButton().frame(width: 44, height: 44)
        }.padding(.horizontal, 18).padding(.vertical, 10)
    }

    private var bridgePane: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Browser-only bridge test").font(.headline)
                Spacer()
                Button("Close") {
                    if cast.browserBridgeActive || cast.busy { cast.stop() }
                    bridge.reset(); showBridgeTest = false
                }
            }.padding(.horizontal, 16).padding(.top, 12)
            BridgeTestSurface(page: bridge)
            Text(bridge.status).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            Button {
                cast.castBrowserBridge(bridge)
            } label: {
                Label("Cast browser video + subtitles", systemImage: "play.rectangle.fill")
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
            }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                .disabled(!bridge.ready || !cast.connected || cast.busy)
                .padding(.horizontal, 16)
            Text("Keep this test page open while casting.").font(.caption).foregroundStyle(.secondary)
                .padding(.bottom, 12)
        }.background(background)
    }

    private var browserPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { browser.setAdBlock(!browser.adBlockEnabled) } label: {
                    Image(systemName: browser.adBlockEnabled ? "shield.checkered" : "shield.slash")
                        .foregroundStyle(browser.adBlockEnabled ? accent : .secondary)
                }.accessibilityLabel(browser.adBlockEnabled ? "Turn off ad blocking" : "Turn on ad blocking")
                TextField("Enter a website or video link", text: $browser.address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().submitLabel(.go).focused($addressFocused)
                    .onSubmit { browser.go(); addressFocused = false }
                Button { browser.go(); addressFocused = false } label: {
                    Image(systemName: "arrow.right.circle.fill").font(.title2)
                }.accessibilityLabel("Go")
            }.padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16).padding(.top, 12)

            if browser.loading { ProgressView().tint(accent).padding(.vertical, 4) }
            if let message = browser.notice {
                Text(message).font(.caption).foregroundStyle(.orange).padding(8)
            }
            ZStack {
                BrowserSurface(model: browser)
                if browser.webView.url == nil && !browser.loading {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Image(systemName: "play.tv").font(.system(size: 42, weight: .light)).foregroundStyle(accent)
                            Text("From your phone\nto your TV.").font(.system(size: 32, weight: .bold, design: .rounded))
                            Text("Open a website, start a compatible video, then choose it in Videos.")
                                .foregroundStyle(.secondary)
                            Button {
                                selected = .demo
                            } label: {
                                Label("Try a public test video", systemImage: "play.circle.fill")
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                            Button { showBookmarks = true } label: { Label("Open bookmarks", systemImage: "bookmark") }
                            Text("Connect your iPhone and TV box to the same home network.").font(.footnote).foregroundStyle(.secondary)
                        }.padding(24).frame(maxWidth: 520, alignment: .leading)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(background)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack {
                Button(action: browser.back) { Image(systemName: "chevron.left").frame(width: 40, height: 38) }
                    .disabled(!browser.canGoBack).accessibilityLabel("Back")
                Button(action: browser.forward) { Image(systemName: "chevron.right").frame(width: 40, height: 38) }
                    .disabled(!browser.canGoForward).accessibilityLabel("Forward")
                Button { browser.loading ? browser.stop() : browser.reload() } label: {
                    Image(systemName: browser.loading ? "xmark" : "arrow.clockwise").frame(width: 40, height: 38)
                }.accessibilityLabel(browser.loading ? "Stop loading" : "Reload")
                Spacer()
                Button(action: browser.toggleBookmark) {
                    Image(systemName: browser.bookmarked ? "bookmark.fill" : "bookmark").frame(width: 40, height: 38)
                }.accessibilityLabel("Toggle bookmark")
                Button { showBookmarks = true } label: { Image(systemName: "book").frame(width: 40, height: 38) }
                    .accessibilityLabel("Open bookmarks")
            }.padding(.horizontal, 12)
        }
    }

    private var sourcesPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Videos").font(.largeTitle.bold())
                Text("Direct video links and publisher-provided alternatives from this page.").foregroundStyle(.secondary)
                if browser.sources.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("No castable link yet", systemImage: "film").font(.headline)
                        Text(browser.detectionStatus)
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Open browser") { tab = 0 }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                } else {
                    ForEach(browser.sources) { source in sourceRow(source) }
                }
                Divider()
                Text("Cast a file from this iPhone").font(.headline)
                Button { showVideoImporter = true } label: {
                    Label("Choose video file", systemImage: "folder").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
                Text("MP4, M4V or WebM. CastFlow shares only the selected file on your local Wi-Fi. Keep the app open while watching.").font(.caption).foregroundStyle(.secondary)
                if let videoImportError { Text(videoImportError).font(.caption).foregroundStyle(.orange) }
                Divider()
                Text("Direct video link").font(.headline)
                TextField("https://…/media", text: $directURL)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                Picker("Stream format", selection: $directType) {
                    Text("Automatic").tag("")
                    Text("MP4").tag("video/mp4")
                    Text("HLS").tag("application/x-mpegURL")
                    Text("DASH").tag("application/dash+xml")
                    Text("WebM").tag("video/webm")
                }.pickerStyle(.menu)
                Button {
                    if let source = MediaSource(raw: directURL, type: directType) { selected = source }
                } label: { Label("Choose video", systemImage: "link").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                    .disabled(MediaSource(raw: directURL, type: directType) == nil)
                Text("Use a direct MP4, HLS, DASH or WebM link accessible by the TV. Select its known format for links without a file extension. This does not turn a webpage into a video stream.").font(.caption).foregroundStyle(.secondary)
                Text("Test connection").font(.headline).padding(.top, 8)
                Button {
                    if cast.browserBridgeActive || cast.busy { cast.stop() }
                    bridge.openBundledTest(); showBridgeTest = true; tab = 0
                } label: {
                    Label("Browser-only bridge (no alternate)", systemImage: "play.rectangle.on.rectangle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
                Text("Uses an original browser blob, with no published video link. Keep CastFlow open.").font(.caption).foregroundStyle(.secondary)
                sourceRow(.demo)
                sourceRow(.relayDemo)
                Button {
                    browser.openBrowserRelayTest(); tab = 0
                } label: {
                    Label("Browser-only test with subtitles", systemImage: "play.rectangle.on.rectangle")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(.bordered)
                Text("Play the original test in the browser, then open Videos and choose its published HLS alternative. English test captions are selected automatically.").font(.caption).foregroundStyle(.secondary)
                Text("HLS relay experiment: serves segments of our bundled original silent test pattern over local HTTP. No browser stream extraction.").font(.caption).foregroundStyle(.secondary)
                Text(cast.status).font(.footnote).foregroundStyle(.secondary)
                if !cast.receiverPlayback.isEmpty { Text(cast.receiverPlayback).font(.footnote).foregroundStyle(.secondary) }
            }.padding(20).frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
        }.background(background)
    }

    private func sourceRow(_ source: MediaSource) -> some View {
        Button { selected = source } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.13)).frame(width: 54, height: 48)
                    Image(systemName: "play.fill").foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(source.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                    Text("\(source.format)\(source.isLive ? " · Live" : "") · \(source.host)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !source.subtitles.isEmpty { Text("\(source.subtitles.count) subtitle track(s)").font(.caption2).foregroundStyle(accent) }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(accent)
            }.padding(12).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15))
        }.buttonStyle(.plain)
    }

    private var settingsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Settings").font(.largeTitle.bold())
                VStack(alignment: .leading, spacing: 12) {
                    Label("Connection", systemImage: "wifi").font(.headline)
                    Text(cast.connected ? "Connected to \(cast.deviceName)" : "Not connected")
                    Text(cast.status).font(.subheadline).foregroundStyle(.secondary)
                    HStack { Text("Choose or disconnect a device"); Spacer(); NativeCastButton().frame(width: 44, height: 44) }
                }.padding(16).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Browser ad blocker", isOn: Binding(get: { browser.adBlockEnabled }, set: browser.setAdBlock))
                    Text(browser.adBlockStatus).font(.caption).foregroundStyle(.secondary)
                    Text("Blocks common third-party advertising and tracking requests. Turn off and reload if a site breaks. Does not remove ads inside a video or on the receiver.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(16).background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 12) {
                    Label("Privacy & compatibility", systemImage: "lock.shield").font(.headline)
                    Text("No CastFlow account, ads, or subscriptions. Bookmarks stay on your phone. Websites and the Google Cast SDK may make their normal network requests.")
                    Text("CastFlow can share a file you select over Wi-Fi. The experimental HLS relay is restricted to the original CastFlow test source. It does not copy browser cookies to the TV or bypass DRM. Some webpage and video ads may remain.")
                }.font(.subheadline).foregroundStyle(.secondary).padding(16)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                Button { showBookmarks = true } label: { Label("Manage bookmarks", systemImage: "book") }
                Text("CastFlow 1.6 · Personal build").font(.caption).foregroundStyle(.secondary)
            }.padding(20).frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
        }.background(background)
    }

    private var remoteBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(cast.status).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            if !cast.receiverPlayback.isEmpty { Text(cast.receiverPlayback).font(.caption2).foregroundStyle(accent).lineLimit(2) }
            if cast.browserBridgeActive {
                Text("Browser bridge active • Keep test open").font(.caption2).foregroundStyle(accent)
            }
            if cast.liveRelayActive {
                Text("HLS test relay active • Keep CastFlow open").font(.caption2).foregroundStyle(accent)
            }
            if cast.localVideoActive {
                Text("Local video relay active • Keep CastFlow open").font(.caption2).foregroundStyle(accent)
            }
            HStack(spacing: 16) {
                Button(action: cast.play) { Image(systemName: "play.fill") }.accessibilityLabel("Play")
                Button(action: cast.pause) { Image(systemName: "pause.fill") }.accessibilityLabel("Pause")
                Button(action: cast.stop) { Image(systemName: "stop.fill") }.accessibilityLabel("Stop")
                Spacer()
                if !cast.subtitleChoices.isEmpty {
                    Menu {
                        Button { cast.chooseSubtitle(nil) } label: {
                            if cast.selectedSubtitle == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
                        }
                        ForEach(cast.subtitleChoices) { track in
                            Button { cast.chooseSubtitle(track.id) } label: {
                                if cast.selectedSubtitle == track.id { Label(track.label, systemImage: "checkmark") } else { Text(track.label) }
                            }
                        }
                    } label: { Image(systemName: "captions.bubble").accessibilityLabel("TV subtitles") }
                }
                if cast.busy { ProgressView() }
                Button(action: cast.controls) { Label("Controls", systemImage: "slider.horizontal.3") }.font(.subheadline.weight(.semibold))
            }.font(.title3).padding(.vertical, 7)
        }.padding(.horizontal, 18).padding(.vertical, 8)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton("Browser", icon: "safari", index: 0)
            tabButton("Videos", icon: "film.stack", index: 1, count: browser.sources.count)
            tabButton("Settings", icon: "gearshape", index: 2)
        }.padding(.top, 8).padding(.bottom, 4)
    }
    private func tabButton(_ name: String, icon: String, index: Int, count: Int = 0) -> some View {
        Button { tab = index; addressFocused = false } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon).font(.system(size: 22)).frame(width: 38, height: 26)
                    if count > 0 {
                        Text("\(count)").font(.system(size: 10, weight: .bold)).padding(4)
                            .background(accent, in: Capsule()).foregroundStyle(.black).offset(x: 8, y: -4)
                    }
                }
                Text(name).font(.caption2.weight(.medium))
            }.foregroundStyle(tab == index ? accent : .secondary).frame(maxWidth: .infinity)
        }.buttonStyle(.plain).accessibilityAddTraits(tab == index ? .isSelected : [])
    }

    private var bookmarksSheet: some View {
        NavigationStack {
            List {
                if browser.bookmarks.isEmpty { Text("No bookmarks yet. Tap the bookmark icon on a page.").foregroundStyle(.secondary) }
                ForEach(browser.bookmarks, id: \.self) { value in
                    Button { browser.go(value); tab = 0; showBookmarks = false } label: {
                        VStack(alignment: .leading) {
                            Text(URL(string: value)?.host ?? value).font(.headline)
                            Text(value).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }.swipeActions { Button(role: .destructive) { browser.removeBookmark(value) } label: { Label("Remove", systemImage: "trash") } }
                }
            }.navigationTitle("Bookmarks").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showBookmarks = false } } }
        }
    }
}


private struct BridgeTestSurface: UIViewRepresentable {
    let page: BrowserBridgePage
    func makeUIView(context: Context) -> WKWebView { page.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
