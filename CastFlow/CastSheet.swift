import SwiftUI
import UniformTypeIdentifiers

struct CastSheet: View {
    let media: MediaSource
    @ObservedObject var cast: CastController
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [SubtitleTrack] = []
    @State private var selectedID: String = ""
    @State private var live = false
    @State private var imported: ImportedSubtitle?
    @State private var showImporter = false
    @State private var link = ""
    @State private var language = "en"
    @State private var errorText: String?
    private let accent = Color(red: 0.41, green: 0.83, blue: 1)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(media.title).font(.title2.bold())
                    Text("\(media.format) • \(media.host)").foregroundStyle(.secondary)
                    if media.id == MediaSource.relayDemo.id {
                        Text("Experimental relay for CastFlow’s original silent HLS test pattern. The sample is bundled in the app; keep CastFlow open while casting.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if media.isLocalFile {
                        Text("Your selected file streams from this iPhone to your TV over Wi-Fi. Keep CastFlow open while watching.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if !cast.connected {
                        HStack {
                            Text("Connect to your Proximus box first.").font(.subheadline)
                            Spacer()
                            NativeCastButton().frame(width: 44, height: 44)
                        }
                    }
                    if media.adaptive && media.id != MediaSource.relayDemo.id {
                        Toggle("Live broadcast", isOn: $live)
                        Text("Turn on only for a live HLS or DASH source authorized for direct playback.").font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    Label("TV subtitles", systemImage: "captions.bubble").font(.headline)
                    Text("Select a detected track, add a WebVTT link or import a subtitle file.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Picker("Subtitle", selection: $selectedID) {
                        Text("Off").tag("")
                        ForEach(tracks) { track in
                            Text(track.language.isEmpty ? track.label : "\(track.label) (\(track.language))").tag(track.id)
                        }
                        if let imported { Text(imported.label + " (local file)").tag("__local__") }
                    }.pickerStyle(.menu)
                    Picker("Language for new subtitles", selection: $language) {
                        Text("English").tag("en"); Text("Dutch").tag("nl"); Text("French").tag("fr")
                        Text("German").tag("de"); Text("Spanish").tag("es"); Text("Other / unknown").tag("und")
                    }
                    HStack {
                        TextField("https://…/subtitles.vtt", text: $link)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        Button("Add") {
                            guard let track = SubtitleTrack(raw: link, label: "Added subtitles", language: language) else {
                                errorText = "Enter a direct HTTP(S) WebVTT (.vtt) link."; return
                            }
                            if !tracks.contains(where: { $0.id == track.id }) { tracks.append(track) }
                            selectedID = track.id; link = ""; errorText = nil
                        }.buttonStyle(.bordered)
                    }
                    Button { showImporter = true } label: { Label("Import SRT or VTT file", systemImage: "doc.badge.plus") }
                        .buttonStyle(.bordered)
                    if media.id == MediaSource.demo.id || media.id == MediaSource.relayDemo.id {
                        Button { imported = media.id == MediaSource.relayDemo.id ? SubtitleFile.relayDemo : SubtitleFile.demo; selectedID = "__local__"; errorText = nil } label: {
                            Label("Use built-in test captions", systemImage: "captions.bubble.fill")
                        }.buttonStyle(.bordered)
                    }
                    if let errorText { Text(errorText).font(.caption).foregroundStyle(.orange) }
                    if selectedID == "__local__" {
                        Text("Keep CastFlow open while casting an imported file. Your TV loads the subtitles over your local Wi-Fi; no file is uploaded to an online service.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("The TV must be able to load both video and subtitle links. Some sites or receivers may reject them.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button {
                        cast.cast(media, tracks: selectedID.isEmpty ? [] : tracks, selectedID: selectedID.isEmpty || selectedID == "__local__" ? nil : selectedID,
                                  imported: selectedID == "__local__" ? imported : nil, live: live)
                        dismiss()
                    } label: {
                        Label("Cast video", systemImage: "play.rectangle.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 7)
                    }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                        .disabled(!cast.connected || cast.busy)
                }.padding(24)
            }.navigationTitle("Send to TV").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            var ids = Set<String>()
            tracks = media.subtitles.filter { ids.insert($0.id).inserted }
            live = media.isLive && media.id != MediaSource.relayDemo.id
            if media.id == MediaSource.relayDemo.id {
                imported = SubtitleFile.relayDemo; selectedID = "__local__"
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, UTType(filenameExtension: "srt") ?? .text, UTType(filenameExtension: "vtt") ?? .text]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let bytes = try handle.read(upToCount: SubtitleFile.maxBytes + 1) ?? Data()
                let vtt = try SubtitleFile.prepare(bytes, fileExtension: url.pathExtension)
                imported = ImportedSubtitle(data: vtt, label: url.deletingPathExtension().lastPathComponent, language: language)
                selectedID = "__local__"; errorText = nil
            } catch { errorText = error.localizedDescription }
        }
    }
}
