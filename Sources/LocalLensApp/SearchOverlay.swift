import AppKit
import LocalLensKit
import SwiftUI

struct SearchOverlay: View {
    @Bindable var state: AppState
    let dismiss: () -> Void
    @State private var quickLook: URL?
    @FocusState private var focused: Bool

    private var terms: [String] {
        state.query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
            categoryChips
            Divider().overlay(Color.white.opacity(0.10))
            results
            Divider().overlay(Color.white.opacity(0.10))
            footer
        }
        .background(OverlayBackground())
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12))
        }
        .onExitCommand(perform: dismiss)
        .modifier(QuickLookPopover(url: $quickLook))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                state.closeWorkspace()
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    BrandMark(size: 30)
                    Text("LocalLens")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .help("Go to Home")
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 18)
            Text("AI search for your local files")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
            Spacer()
            Button {
                state.openSearch()
                dismiss()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .buttonStyle(.plain)
            .help("Open workspace")
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white.opacity(0.6))
            TextField("Search anything on your Mac…", text: $state.query)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .focused($focused)
                .onSubmit {
                    if state.openSelected() { dismiss() }
                }
                .onKeyPress(.upArrow) { state.moveSelection(-1); return .handled }
                .onKeyPress(.downArrow) { state.moveSelection(1); return .handled }
                .onKeyPress(keys: [.return], phases: .down) { press in
                    if press.modifiers.contains(.command) {
                        state.openSearch()
                        dismiss()
                        return .handled
                    }
                    return .ignored
                }
                .onKeyPress(keys: [.rightArrow], phases: .down) { press in
                    if press.modifiers.contains(.command), let hit = state.selectedHit {
                        Task { quickLook = await state.previewItem(for: hit) }
                        return .handled
                    }
                    return .ignored
                }
            if !state.query.isEmpty {
                Button { state.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.18))
        }
        .padding(.horizontal, 18)
        .onAppear { focused = true }
    }

    private var categoryChips: some View {
        HStack(spacing: 4) {
            ForEach(OverlayCategory.all) { category in
                let selected = state.fileType == category.type
                Button {
                    state.favoritesOnly = false
                    state.fileType = category.type
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: category.icon).font(.system(size: 11, weight: .medium))
                        Text(category.title).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(selected ? .white : .white.opacity(0.65))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(selected ? Color.white.opacity(0.16) : Color.clear,
                                in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var results: some View {
        if state.filteredHits.isEmpty {
            VStack(spacing: 10) {
                if state.sources.isEmpty {
                    Image(systemName: "folder").font(.system(size: 26)).foregroundStyle(.white.opacity(0.4))
                    Text("Choose a folder to start searching").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    HStack {
                        Button("Choose Folder") { state.chooseFolder(goToSearch: true); dismiss() }
                        Button("Try Sample Files") { state.trySampleFiles(); dismiss() }
                    }
                    .buttonStyle(.bordered)
                } else if state.count == 0 && state.indexing {
                    ProgressView().controlSize(.small)
                    Text(state.indexingStatusText).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                } else if state.count == 0 && state.isPaused {
                    Image(systemName: "pause.circle").font(.system(size: 24)).foregroundStyle(.white.opacity(0.4))
                    Text("Indexing paused").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    Button("Resume") { state.resumeIndexing() }
                        .buttonStyle(.bordered)
                } else if state.count == 0 {
                    Image(systemName: "folder").font(.system(size: 24)).foregroundStyle(.white.opacity(0.4))
                    Text("No files indexed yet").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    Button("Rescan Now") { state.refresh() }
                        .buttonStyle(.bordered)
                        .disabled(!state.canRescan)
                } else if state.keywordSearching {
                    ProgressView().controlSize(.small)
                    Text("Searching filenames…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                } else if state.searching {
                    ProgressView().controlSize(.small)
                    Text("Searching by meaning…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                } else if state.query.isEmpty {
                    Text("Type to search your indexed files").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                } else {
                    Image(systemName: "magnifyingglass").font(.system(size: 24)).foregroundStyle(.white.opacity(0.4))
                    Text("No results for “\(state.query)”").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(state.filteredHits.prefix(8)) { hit in
                            OverlayResultRow(hit: hit, selected: state.selected == hit.id, terms: terms)
                                .id(hit.id)
                                .onTapGesture { state.select(hit) }
                                .onTapGesture(count: 2) {
                                    state.select(hit)
                                    if state.openSelected() { dismiss() }
                                }
                                .contextMenu {
                                    Button("Open") { state.select(hit); if state.openSelected() { dismiss() } }
                                    Button("Quick Look") { Task { quickLook = await state.previewItem(for: hit) } }
                                    Button("Show in Finder") { state.select(hit); state.openSelected(reveal: true) }
                                    Button("Copy Path") { state.copyPath(of: hit) }
                                }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .onChange(of: state.selected) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint(["⌘", "K"], "Open LocalLens")
            hint(["↩"], "Open")
            hint(["⌘", "→"], "Quick Look")
            hint(["↑", "↓"], "Navigate")
            Spacer()
            Text(state.indexingStatusText)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
            Text("Powered by MLX-One")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func hint(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                OverlayKeycap(text: key)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}

struct OverlayCategory: Identifiable {
    let title: String
    let icon: String
    let type: SearchFileType
    var id: String { title }

    static let all: [OverlayCategory] = [
        OverlayCategory(title: "All", icon: "square.stack", type: .all),
        OverlayCategory(title: "Documents", icon: "doc", type: .documents),
        OverlayCategory(title: "Images", icon: "photo", type: .image),
        OverlayCategory(title: "Audio", icon: "music.note", type: .audio),
        OverlayCategory(title: "Video", icon: "play.rectangle", type: .video),
        OverlayCategory(title: "Code", icon: "chevron.left.forwardslash.chevron.right", type: .code)
    ]
}

struct OverlayResultRow: View {
    let hit: SearchHit
    let selected: Bool
    let terms: [String]

    var body: some View {
        HStack(spacing: 12) {
            FileThumbnail(hit: hit, size: 44, corner: 8)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !hit.excerpt.isEmpty {
                    HighlightedText(text: hit.excerpt, terms: terms,
                                    font: .system(size: 11), color: .white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(metaTop)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.7))
                Text("Modified \(Fmt.date(hit.modified))")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.35))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(selected ? Color.white.opacity(0.10) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private var metaTop: String {
        if let page = hit.page, hit.isPDF { return "Page \(page)" }
        if hit.isMedia { return hit.kind.label.capitalized }
        return "\(hit.kind.label) · \(Fmt.bytes(hit.fileSize))"
    }
}

struct OverlayKeycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.75))
            .frame(minWidth: 18, minHeight: 18)
            .padding(.horizontal, 4)
            .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(.white.opacity(0.14))
            }
    }
}

struct OverlayBackground: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(Color(hex: 0x1A1C22).opacity(0.74))
        }
    }
}
