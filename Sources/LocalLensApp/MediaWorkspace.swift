import AVFoundation
import AVKit
import AppKit
import LocalLensKit
import SwiftUI

enum MediaMode: String, CaseIterable, Identifiable {
    case results = "Media Results"
    case transcript = "Transcript Search"
    var id: Self { self }
}

enum MediaFilter: Hashable {
    case all, audio, video, favorites, meetings, lectures, podcasts
}

@Observable @MainActor
final class MediaPlayerModel {
    var player: AVPlayer?
    var currentTime: Double = 0
    var duration: Double = 0
    var playing = false
    var volume: Double = 0.8
    var rate: Float = 1
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    func load(url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.volume = Float(volume)
        self.player = player
        duration = 0
        currentTime = 0
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds
                if let item = player.currentItem {
                    let value = item.duration.seconds
                    if value.isFinite, value > 0 { self.duration = value }
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.playing = false
            }
        }
        Task {
            if let value = try? await item.asset.load(.duration), value.seconds.isFinite {
                duration = value.seconds
            }
        }
    }

    func toggle() {
        guard let player else { return }
        if playing {
            player.pause()
        } else {
            player.play()
            player.rate = rate
        }
        playing.toggle()
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, duration > 0 ? duration : seconds))
        player?.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    func setRate(_ value: Float) {
        rate = value
        if playing { player?.rate = value }
    }

    func stop() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        playing = false
    }
}

struct MediaWorkspace: View {
    @Bindable var state: AppState
    @State private var player = MediaPlayerModel()
    @State private var mode: MediaMode = .results
    @State private var filter: MediaFilter = .all
    @State private var transcriptQuery = ""
    @State private var pendingSeek: Double?

    private var result: MediaResult? { state.selectedMediaResult }

    private var filteredResults: [MediaResult] {
        switch filter {
        case .all: state.mediaResults
        case .audio: state.mediaResults.filter { $0.hit.kind == .audio }
        case .video: state.mediaResults.filter { $0.hit.kind == .video }
        case .favorites: state.mediaResults.filter { state.favorites.contains($0.hit.path) }
        case .meetings, .lectures, .podcasts: []
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            Divider().overlay(LensDesign.divider)
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    leftRail.frame(width: proxy.size.width * 0.19)
                    Divider().overlay(LensDesign.divider)
                    center.frame(maxWidth: .infinity)
                    Divider().overlay(LensDesign.divider)
                    rightRail.frame(width: proxy.size.width * 0.33)
                }
            }
        }
        .background(LensDesign.window)
        .tint(LensDesign.accent)
        .task(id: state.mediaSelected) { await loadSelected() }
        .onDisappear { player.stop() }
    }

    // MARK: Title bar

    private var titleBar: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 66)
            Button { state.closeWorkspace() } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(LensDesign.textSecondary)
            BrandMark(size: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text("LocalLens").font(.system(size: 14, weight: .semibold)).foregroundStyle(LensDesign.textPrimary)
                Text("Your local media intelligence").font(.system(size: 10)).foregroundStyle(LensDesign.textSecondary)
            }
            Spacer()
            Button { } label: { Image(systemName: "rectangle.split.3x1") }
                .buttonStyle(.plain)
                .foregroundStyle(LensDesign.textSecondary)
            Button { } label: { Image(systemName: "square.and.arrow.up") }
                .buttonStyle(.plain)
                .foregroundStyle(LensDesign.textSecondary)
            Menu {
                Button("Back to Search") { state.closeWorkspace() }
                Button("Reveal in Finder") { state.openSelected(reveal: true) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(LensDesign.textSecondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(LensDesign.window)
    }

    // MARK: Left rail

    private var leftRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            SidebarRow(title: "Media Intelligence", icon: "sparkles", selected: true) {}
            SidebarRow(title: "All Media", icon: "folder", count: state.mediaResults.count,
                       selected: filter == .all) { filter = .all }

            Divider().overlay(LensDesign.divider)
            SectionLabel("Media")
            VStack(spacing: 1) {
                mediaRow("Recordings", "waveform", audioCount, .audio)
                mediaRow("Videos", "film", videoCount, .video)
                mediaRow("Meetings", "person.2", 0, .meetings)
                mediaRow("Lectures", "graduationcap", 0, .lectures)
                mediaRow("Podcasts", "mic", 0, .podcasts)
            }

            Divider().overlay(LensDesign.divider)
            SectionLabel("Smart Collections")
            VStack(spacing: 1) {
                mediaRow("Favorites", "star", favoriteCount, .favorites)
                SidebarRow(title: "Research", icon: "square.stack.3d.up", count: 0, selected: false) {}
                SidebarRow(title: "Learning", icon: "book", count: 0, selected: false) {}
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "externaldrive").font(.system(size: 12)).foregroundStyle(LensDesign.textSecondary)
                    Text("Local Library").font(.system(size: 11, weight: .semibold)).foregroundStyle(LensDesign.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(LensDesign.textTertiary)
                }
                Text("\(Fmt.bytes(mediaBytes)) of \(Fmt.bytes(state.modelDiskAvailable))")
                    .font(.system(size: 9))
                    .foregroundStyle(LensDesign.textSecondary)
                ProgressView(value: libraryFraction)
                    .tint(LensDesign.accent)
                    .controlSize(.small)
            }
            .padding(10)
            .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(LensDesign.cardStroke) }
        }
        .padding(12)
        .background(LensDesign.sidebar)
    }

    private func mediaRow(_ title: String, _ icon: String, _ count: Int, _ value: MediaFilter) -> some View {
        SidebarRow(title: title, icon: icon, count: count, selected: filter == value) {
            filter = value
        }
    }

    private var audioCount: Int { state.mediaResults.filter { $0.hit.kind == .audio }.count }
    private var videoCount: Int { state.mediaResults.filter { $0.hit.kind == .video }.count }
    private var favoriteCount: Int { state.mediaResults.filter { state.favorites.contains($0.hit.path) }.count }
    private var mediaBytes: Int64 { state.mediaResults.reduce(Int64(0)) { $0 + ($1.hit.fileSize ?? 0) } }
    private var libraryFraction: Double {
        guard let available = state.modelDiskAvailable, available > 0 else { return 0 }
        return min(1, Double(mediaBytes) / Double(available))
    }

    // MARK: Center

    private var center: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                SearchFieldView(text: $state.mediaQuery, placeholder: "Where is attention explained?", large: true)
                HStack(spacing: 4) {
                    ForEach(MediaMode.allCases) { item in
                        Button {
                            mode = item
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item == .results ? "play.rectangle" : "text.alignleft")
                                    .font(.system(size: 10))
                                Text(item.rawValue)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(mode == item ? .white : LensDesign.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(mode == item ? LensDesign.accent : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Text("\(matchCount) matches in \(filteredResults.count) media")
                        .font(.system(size: 10))
                        .foregroundStyle(LensDesign.textSecondary)
                }
                .padding(3)
                .background(LensDesign.chip, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .padding(16)
            Divider().overlay(LensDesign.divider)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").font(.system(size: 14)).foregroundStyle(LensDesign.accent)
                        Text("Media Intelligence").font(.system(size: 16, weight: .semibold)).foregroundStyle(LensDesign.textPrimary)
                    }
                    Text("Found \(matchCount) segments where “\(state.mediaQuery.isEmpty ? "your query" : state.mediaQuery)” appears across your media.")
                        .font(.system(size: 11))
                        .foregroundStyle(LensDesign.textSecondary)

                    if filteredResults.isEmpty {
                        ContentUnavailableView("No media results", systemImage: "waveform",
                                               description: Text("Index a folder with audio or video files and a matching .srt or .vtt transcript."))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    } else {
                        ForEach(filteredResults) { item in
                            MediaResultCard(result: item, selected: state.mediaSelected == item.id,
                                            terms: terms, onJump: { cue in
                                if state.mediaSelected == item.id {
                                    player.seek(to: cue.start)
                                } else {
                                    pendingSeek = cue.start
                                    state.mediaSelected = item.id
                                }
                            })
                            .onTapGesture { state.mediaSelected = item.id }
                        }
                    }

                    if let result, !result.cues.isEmpty {
                        transcriptPanel(result)
                    }
                }
                .padding(16)
            }
        }
        .background(LensDesign.surface)
    }

    private var terms: [String] {
        state.mediaQuery.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private var matchCount: Int {
        filteredResults.reduce(0) { $0 + $1.matches.count }
    }

    private func transcriptPanel(_ result: MediaResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Transcript — \(result.hit.name)", systemImage: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                    .lineLimit(1)
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 9)).foregroundStyle(LensDesign.textTertiary)
                    TextField("Search in transcript…", text: $transcriptQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10))
                        .frame(width: 130)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(LensDesign.field, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(LensDesign.chipStroke) }
            }
            VStack(spacing: 2) {
                ForEach(result.cues) { cue in
                    let active = player.currentTime >= cue.start && player.currentTime < cue.end
                    let matches = transcriptQuery.isEmpty || cue.text.localizedCaseInsensitiveContains(transcriptQuery)
                    if matches {
                        Button {
                            player.seek(to: cue.start)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Text(Fmt.timecode(cue.start))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(active ? LensDesign.accent : LensDesign.textTertiary)
                                    .frame(width: 42, alignment: .leading)
                                HighlightedText(text: cue.text, terms: terms,
                                                font: .system(size: 11),
                                                color: active ? LensDesign.textPrimary : LensDesign.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(active ? LensDesign.selection : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(LensDesign.cardStroke) }
    }

    // MARK: Right rail

    private var rightRail: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    playerArea
                    controls
                    matchedSegments
                    relatedMedia
                }
                .padding(14)
            }
            HStack {
                Spacer()
                Label("Powered by MLX-One", systemImage: "cpu")
                    .font(.system(size: 9))
                    .foregroundStyle(LensDesign.textTertiary)
            }
            .padding(10)
        }
        .background(LensDesign.surface)
    }

    @ViewBuilder
    private var playerArea: some View {
        if let result {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black)
                if result.hit.kind == .video, let player = player.player {
                    PlayerSurface(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform")
                            .font(.system(size: 34))
                            .foregroundStyle(.white.opacity(0.85))
                        Text(result.hit.name)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }
                }
            }
            .frame(height: 200)
            .overlay(alignment: .bottom) {
                HStack(spacing: 8) {
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 12))
                    }
                    Text("\(Fmt.timecode(player.currentTime)) / \(Fmt.timecode(player.duration))")
                        .font(.system(size: 9))
                    Spacer()
                    Menu {
                        ForEach([0.5, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                            Button("\(value, specifier: "%.2g")×") { player.setRate(Float(value)) }
                        }
                    } label: {
                        Text("\(player.rate, specifier: "%.2g")×").font(.system(size: 9))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    Button { } label: { Image(systemName: "speaker.wave.2").font(.system(size: 10)) }
                    Button { } label: { Image(systemName: "pip").font(.system(size: 10)) }
                    Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.black.opacity(0.45))
            }
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LensDesign.chip)
                .frame(height: 200)
                .overlay {
                    Text("Select a media result")
                        .font(.system(size: 11))
                        .foregroundStyle(LensDesign.textTertiary)
                }
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Slider(value: Binding(get: { player.currentTime },
                                  set: { player.seek(to: $0) }),
                   in: 0...max(player.duration, 1))
                .tint(LensDesign.accent)
                .controlSize(.small)
            HStack {
                Text(Fmt.timecode(player.currentTime)).font(.system(size: 9)).foregroundStyle(LensDesign.textSecondary)
                Spacer()
                Text(Fmt.timecode(player.duration)).font(.system(size: 9)).foregroundStyle(LensDesign.textSecondary)
            }
        }
    }

    private var matchedSegments: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Matched Segments", systemImage: "waveform.path")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                Spacer()
                Text("\(result?.matches.count ?? 0) matches")
                    .font(.system(size: 9))
                    .foregroundStyle(LensDesign.textTertiary)
            }
            if let result, !result.matches.isEmpty {
                timeline(result)
                ForEach(result.matches) { cue in
                    Button {
                        player.seek(to: cue.start)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill").font(.system(size: 8))
                                .foregroundStyle(LensDesign.accent)
                            Text("\(Fmt.timecode(cue.start)) – \(Fmt.timecode(cue.end))")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(LensDesign.textSecondary)
                                .frame(width: 92, alignment: .leading)
                            Text(cue.text)
                                .font(.system(size: 10))
                                .foregroundStyle(LensDesign.textPrimary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(LensDesign.cardStroke) }
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("No matched segments.")
                    .font(.system(size: 10))
                    .foregroundStyle(LensDesign.textTertiary)
            }
        }
    }

    private func timeline(_ result: MediaResult) -> some View {
        GeometryReader { proxy in
            let total = max(player.duration, result.cues.last?.end ?? 1)
            ZStack(alignment: .leading) {
                Capsule().fill(LensDesign.chip)
                ForEach(result.matches) { cue in
                    let x = proxy.size.width * cue.start / total
                    let width = max(4, proxy.size.width * (cue.end - cue.start) / total)
                    Capsule().fill(LensDesign.accent.opacity(0.75))
                        .frame(width: width)
                        .offset(x: x)
                }
                Rectangle().fill(LensDesign.textPrimary)
                    .frame(width: 2)
                    .offset(x: proxy.size.width * player.currentTime / total)
            }
        }
        .frame(height: 26)
    }

    private var relatedMedia: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Related Media", systemImage: "square.stack.3d.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                Spacer()
                Text("\(related.count) suggestions")
                    .font(.system(size: 9))
                    .foregroundStyle(LensDesign.textTertiary)
            }
            if related.isEmpty {
                Text("Related media appears as more files are indexed.")
                    .font(.system(size: 10))
                    .foregroundStyle(LensDesign.textTertiary)
            } else {
                ForEach(related) { item in
                    HStack(spacing: 8) {
                        MediaThumbnail(hit: item.hit, size: 44, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.hit.name)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(LensDesign.textPrimary)
                                .lineLimit(1)
                            Text("\(item.hit.kind.label.capitalized) · \(Fmt.bytes(item.hit.fileSize))")
                                .font(.system(size: 9))
                                .foregroundStyle(LensDesign.textSecondary)
                        }
                        Spacer()
                        Button {
                            state.mediaSelected = item.id
                        } label: {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(LensDesign.textSecondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var related: [MediaResult] {
        guard let result else { return [] }
        return state.mediaResults.filter { $0.id != result.id }.prefix(4).map { $0 }
    }

    // MARK: Data

    private func loadSelected() async {
        let requestedTime = pendingSeek
        pendingSeek = nil
        player.stop()
        guard let result, let url = await state.previewItem(for: result.hit),
              !Task.isCancelled, result.id == state.mediaSelected else { return }
        player.load(url: url)
        if let position = requestedTime ?? result.matches.first?.start { player.seek(to: position) }
    }
}

struct MediaResultCard: View {
    let result: MediaResult
    let selected: Bool
    let terms: [String]
    let onJump: (MediaCue) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            MediaThumbnail(hit: result.hit, size: 92, height: 62)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(result.hit.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    if let first = result.matches.first {
                        Button {
                            onJump(first)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.right").font(.system(size: 8))
                                Text("Jump to \(Fmt.timecode(first.start))").font(.system(size: 9, weight: .medium))
                            }
                            .foregroundStyle(LensDesign.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(LensDesign.chip, in: Capsule())
                            .overlay { Capsule().strokeBorder(LensDesign.chipStroke) }
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let first = result.matches.first {
                    Text("\(Fmt.timecode(first.start)) – \(Fmt.timecode(first.end)) · \(Fmt.duration(first.end - first.start))")
                        .font(.system(size: 9))
                        .foregroundStyle(LensDesign.textSecondary)
                }
                if let first = result.matches.first {
                    HighlightedText(text: first.text, terms: terms,
                                    font: .system(size: 10), color: LensDesign.textSecondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(10)
        .background(selected ? LensDesign.selection : LensDesign.card,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? LensDesign.accent.opacity(0.65) : LensDesign.cardStroke,
                              lineWidth: selected ? 1.5 : 1)
        }
        .contentShape(Rectangle())
    }
}

struct MediaThumbnail: View {
    @Environment(AppState.self) private var state
    let hit: SearchHit
    private var url: URL { hit.url }
    var size: CGFloat = 64
    var height: CGFloat?
    @State private var image: NSImage?

    private var kind: FileKind { FileKind.of(url) }
    private var resolvedHeight: CGFloat { height ?? size }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x2A2F4A), Color(hex: 0x4B3F7A)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: resolvedHeight)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Image(systemName: kind == .video ? "film" : "waveform")
                    .font(.system(size: min(size, resolvedHeight) * 0.32))
                    .foregroundStyle(.white.opacity(0.85))
            }
            VStack {
                Spacer()
                HStack {
                    Image(systemName: "play.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(.black.opacity(0.55), in: Circle())
                    Spacer()
                }
            }
            .padding(4)
        }
        .frame(width: size, height: resolvedHeight)
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LensDesign.cardStroke)
        }
        .task(id: url) {
            image = nil
            guard let verified = await state.previewItem(for: hit) else { return }
            let frame = await MediaThumbnailCache.shared.frame(for: verified)
            if !Task.isCancelled { image = frame }
        }
    }
}

@MainActor
final class MediaThumbnailCache {
    static let shared = MediaThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    func frame(for url: URL) async -> NSImage? {
        guard FileKind.of(url) == .video else { return nil }
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let data: Data? = await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 400, height: 400)
            guard let result = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)) else {
                return nil
            }
            let rep = NSBitmapImageRep(cgImage: result.image)
            return rep.representation(using: .png, properties: [:])
        }.value
        guard let data, let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        view.player = player
    }
}
