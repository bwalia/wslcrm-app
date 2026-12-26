import AVKit
import SwiftUI

/// Daybook's published videos (daybook.co.uk/videos), as listed when this build was made.
struct VideoLibrary: Codable {
    struct Group: Codable, Hashable {
        let title: String
        let videos: [Video]
    }

    struct Video: Codable, Hashable, Identifiable {
        let id: String
        let title: String
        let summary: String
        let duration: String
        /// Plays in the app. The few without a file open on YouTube.
        var file: URL?
        var captions: URL?
        var youtube: String?
        let page: URL

        var youtubeURL: URL? { youtube.flatMap { URL(string: "https://www.youtube.com/watch?v=\($0)") } }
    }

    let groups: [Group]

    static func bundled(_ bundle: Bundle = .main) -> VideoLibrary {
        guard let url = bundle.url(forResource: "videos", withExtension: "json"), let data = try? Data(contentsOf: url),
              let library = try? JSONDecoder().decode(VideoLibrary.self, from: data) else {
            preconditionFailure("videos.json is missing or broken")
        }
        return library
    }
}

struct VideoListView: View {
    private static let library = VideoLibrary.bundled()
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            ForEach(Self.library.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.videos) { video in
                        if video.file != nil {
                            NavigationLink { VideoPlayerView(video: video) } label: { row(video, "play.circle.fill") }
                                .accessibilityIdentifier("video.\(video.id)")
                        } else if let url = video.youtubeURL {
                            Button { openURL(url) } label: { row(video, "arrow.up.forward.app") }
                                .accessibilityHint("Opens YouTube")
                                .accessibilityIdentifier("video.\(video.id)")
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .brandCanvas()
        .navigationTitle("Videos")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ video: VideoLibrary.Video, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.wsTitle2).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.wsHeadline).foregroundStyle(Color.primary)
                Text(video.file == nil ? "\(video.duration) · on YouTube" : video.duration)
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            .multilineTextAlignment(.leading)
        }
        .padding(.vertical, 4)
    }
}

struct VideoPlayerView: View {
    let video: VideoLibrary.Video
    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var cues: [Cue] = []
    @State private var caption = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VideoPlayer(player: player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityIdentifier("video.player")
                if failed {
                    TaxCallout(tone: .warning, systemImage: "wifi.slash") {
                        Text("This video didn't load. Check your connection and try again.")
                    }
                }
                if !cues.isEmpty {
                    Text(caption.isEmpty ? " " : caption)
                        .font(.wsBody)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .topLeading)
                        .accessibilityHidden(true) // The voice already says it.
                }
                Text(video.title).font(.brandTitle).accessibilityAddTraits(.isHeader)
                Text(video.summary).font(.wsBody).foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
        }
        .brandCanvas()
        .navigationTitle("Video")
        .navigationBarTitleDisplayMode(.inline)
        .task { await play() }
        .onDisappear { player?.pause() }
    }

    private func play() async {
        guard let file = video.file else { return }
        // Heard even when the phone is on silent, as other video apps are.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let player = self.player ?? AVPlayer(url: file)
        self.player = player
        player.play()
        if cues.isEmpty, let url = video.captions, let (data, _) = try? await URLSession.shared.data(from: url) {
            cues = Cue.parse(String(decoding: data, as: UTF8.self))
        }
        while !Task.isCancelled {
            failed = player.currentItem?.status == .failed
            let now = player.currentTime().seconds
            caption = cues.first { $0.from <= now && now < $0.to }?.text ?? ""
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}

/// One caption from a WebVTT file.
struct Cue: Equatable {
    let from: Double
    let to: Double
    let text: String

    static func parse(_ vtt: String) -> [Cue] {
        vtt.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n").map(String.init)
            guard let index = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let ends = lines[index].components(separatedBy: "-->").map { seconds($0) }
            let text = lines[(index + 1)...].joined(separator: " ")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            guard ends.count == 2, let from = ends[0], let to = ends[1], !text.isEmpty else { return nil }
            return Cue(from: from, to: to, text: text)
        }
    }

    /// "00:01:02.500 align:start" → 62.5
    private static func seconds(_ stamp: String) -> Double? {
        guard let time = stamp.split(separator: " ").first else { return nil }
        let parts = time.split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }
}
