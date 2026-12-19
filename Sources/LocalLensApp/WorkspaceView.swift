import AppKit
import LocalLensKit
import PDFKit
import Quartz
import SwiftUI

// MARK: - Workspace

struct WorkspaceView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var quickLook: URL?
    @State private var showInspector = true
    @State private var showNewCollection = false
    @State private var newCollectionName = ""

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceTitleBar(state: state, showInspector: $showInspector)
            Divider().overlay(LensDesign.divider)
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    WorkspaceSidebar(state: state, showNewCollection: $showNewCollection)
                        .frame(width: proxy.size.width * (scheme == .light ? 0.17 : 0.19))
                    Divider().overlay(LensDesign.divider)
                    WorkspaceCenter(state: state, quickLook: $quickLook)
                        .frame(maxWidth: .infinity)
                    if showInspector {
                        Divider().overlay(LensDesign.divider)
                        WorkspaceInspector(state: state, quickLook: $quickLook)
                            .frame(width: proxy.size.width * (scheme == .light ? 0.30 : 0.34))
                    }
                }
            }
        }
        .background(LensDesign.window)
        .tint(LensDesign.accent)
        .modifier(QuickLookPopover(url: $quickLook))
        .sheet(isPresented: $showNewCollection) {
            NewCollectionSheet(name: $newCollectionName) {
                state.addCollection(named: newCollectionName)
                newCollectionName = ""
                showNewCollection = false
            } cancel: {
                newCollectionName = ""
                showNewCollection = false
            }
        }
    }
}

struct WorkspaceTitleBar: View {
    @Bindable var state: AppState
    @Binding var showInspector: Bool

    var body: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 66)
            Button {
                state.closeWorkspace()
            } label: {
                HStack(spacing: 12) {
                    BrandMark(size: 30)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("LocalLens")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LensDesign.textPrimary)
                        Text("AI-Native Local Search")
                            .font(.system(size: 10))
                            .foregroundStyle(LensDesign.textSecondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .help("Go to Home")
            HStack(spacing: 2) {
                Button { state.closeWorkspace() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                }
                .help("Back to Settings")
                Button { } label: {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                }
                .disabled(true)
            }
            .buttonStyle(.plain)
            .foregroundStyle(LensDesign.textSecondary)
            .padding(.leading, 6)

            Spacer()

            StatusPill(text: state.indexingStatusText)
            Text("Powered by MLX-One")
                .font(.system(size: 11))
                .foregroundStyle(LensDesign.textSecondary)
            Button {
                showInspector.toggle()
            } label: {
                Image(systemName: "sidebar.right").font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(LensDesign.textSecondary)
            .help("Toggle inspector")
            Menu {
                Button("Settings") { state.closeWorkspace() }
                Button("Rescan Now") { state.refresh() }
                    .disabled(!state.canRescan)
                if state.indexing {
                    Button("Pause Indexing") { state.pauseIndexing() }
                }
                if state.isPaused {
                    Button("Resume Indexing") { state.resumeIndexing() }
                }
                Divider()
                Button("Quit LocalLens") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13))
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
}

// MARK: - Sidebar

struct WorkspaceSidebar: View {
    @Bindable var state: AppState
    @Binding var showNewCollection: Bool

    @Environment(\.colorScheme) private var scheme
    @State private var showCollections = true
    @State private var showSmartViews = true

    var body: some View {
        if scheme == .light { lightSidebar } else { darkSidebar }
    }

    private var lightSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                row("Search", "magnifyingglass", state.counts.total, .all)
                row("Library", "book", state.counts.documents, .documents)
                Divider().overlay(LensDesign.divider)
                DisclosureGroup("Collections", isExpanded: $showCollections) {
                    if state.collections.isEmpty {
                        Button("New Collection", systemImage: "plus") { showNewCollection = true }
                            .buttonStyle(.borderless)
                            .padding(.top, 7)
                    } else {
                        ForEach(state.collections) { collection in
                            SidebarRow(title: collection.name, icon: "folder", count: collection.paths.count,
                                       selected: state.collectionFilter == collection.id) { state.selectCollection(collection) }
                        }
                    }
                }
                .font(.system(size: 12, weight: .medium))
                Divider().overlay(LensDesign.divider)
                DisclosureGroup("Smart Views", isExpanded: $showSmartViews) {
                    row("Recent", "clock", state.recentCount, .recent)
                    row("Favorites", "star", state.favorites.count, .favorites)
                    row("Images", "photo", state.counts.images, .images)
                    row("Documents", "doc", state.counts.documents, .documents)
                    row("PDFs", "doc.richtext", state.counts.pdf, .pdf)
                }
                .font(.system(size: 12, weight: .medium))
                Divider().overlay(LensDesign.divider)
                SidebarRow(title: "Settings", icon: "gearshape", selected: false) { state.closeWorkspace() }
            }
            .padding(12)
        }
        .background(LensDesign.sidebar)
    }

    private var darkSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionLabel("Library")
                VStack(spacing: 1) {
                    row("All Files", "square.stack", state.counts.total, .all)
                    row("Recent", "clock", state.recentCount, .recent)
                    row("Favorites", "star", state.favorites.count, .favorites)
                    row("Documents", "doc", state.counts.documents, .documents)
                    row("Images", "photo", state.counts.images, .images)
                    row("Audio", "music.note", state.counts.audio, .audio)
                    row("Video", "film", state.counts.video, .video)
                    row("Code", "chevron.left.forwardslash.chevron.right", state.counts.code, .code)
                }

                Divider().overlay(LensDesign.divider)

                SectionLabel("Collections") {
                    Button { showNewCollection = true } label: {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(LensDesign.textSecondary)
                }
                if state.collections.isEmpty {
                    Text("No collections yet")
                        .font(.system(size: 11))
                        .foregroundStyle(LensDesign.textTertiary)
                        .padding(.leading, 10)
                } else {
                    VStack(spacing: 1) {
                        ForEach(state.collections) { collection in
                            SidebarRow(title: collection.name, icon: "folder",
                                       count: collection.paths.count,
                                       selected: state.collectionFilter == collection.id) {
                                state.selectCollection(collection)
                            }
                            .contextMenu {
                                Button("Remove Collection", role: .destructive) {
                                    state.removeCollection(collection)
                                }
                            }
                        }
                    }
                }

                Divider().overlay(LensDesign.divider)

                SectionLabel("Indexed Folders")
                if state.sources.isEmpty {
                    Text("No folders indexed")
                        .font(.system(size: 11))
                        .foregroundStyle(LensDesign.textTertiary)
                        .padding(.leading, 10)
                } else {
                    VStack(spacing: 1) {
                        ForEach(state.sources) { source in
                            SidebarRow(title: state.title(for: source), icon: "folder",
                                       selected: state.sourceFilter == source.path,
                                       trailingCheck: true) {
                                state.favoritesOnly = false
                                state.collectionFilter = nil
                                state.sourceFilter = state.sourceFilter == source.path ? nil : source.path
                            }
                        }
                    }
                }

                Spacer(minLength: 8)
            }
            .padding(12)
        }
        .background(LensDesign.sidebar)
    }

    private func row(_ title: String, _ icon: String, _ count: Int, _ filter: LibraryFilter) -> some View {
        SidebarRow(title: title, icon: icon, count: count, selected: state.libraryFilter == filter) {
            state.selectLibrary(filter)
        }
    }
}

// MARK: - Center

struct WorkspaceCenter: View {
    @Bindable var state: AppState
    @Binding var quickLook: URL?
    @Environment(\.colorScheme) private var scheme

    private var terms: [String] {
        state.query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                SearchFieldView(text: $state.query, placeholder: "Search your files", large: true,
                                focusTrigger: state.focusRequest)
                if scheme == .light {
                    LightFilterChips(state: state)
                } else {
                    FilterChips(state: state)
                }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(resultSummary)
                            .font(.system(size: 12))
                            .foregroundStyle(LensDesign.textSecondary)
                        if state.indexing {
                            Text(state.indexingStatusText)
                                .font(.system(size: 10))
                                .foregroundStyle(LensDesign.textTertiary)
                        }
                        if let status = state.semanticStatus {
                            Text(status)
                                .font(.system(size: 10))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if state.keywordSearching {
                        ProgressView().controlSize(.small)
                        Text("Searching filenames…")
                            .font(.system(size: 11))
                            .foregroundStyle(LensDesign.textTertiary)
                    } else if state.searching {
                        ProgressView().controlSize(.small)
                        Text("Finding semantic matches…")
                            .font(.system(size: 11))
                            .foregroundStyle(LensDesign.textTertiary)
                    }
                }
            }
            .padding(16)
            Divider().overlay(LensDesign.divider)
            results
        }
        .background(LensDesign.surface)
    }

    private var resultSummary: String {
        let count = state.filteredHits.count
        let typed = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            return "\(count.formatted()) \(count == 1 ? "file" : "files")"
        }
        return "\(count.formatted()) \(count == 1 ? "result" : "results") for “\(typed)”"
    }

    @ViewBuilder
    private var results: some View {
        if state.filteredHits.isEmpty {
            emptyState
        } else if scheme == .dark {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(state.filteredHits) { hit in
                        ResultCard(hit: hit, selected: state.selected == hit.id, terms: terms)
                            .onTapGesture { state.select(hit) }
                            .onTapGesture(count: 2) { state.select(hit); state.openSelected() }
                            .contextMenu { contextMenu(hit) }
                    }
                }
                .padding(16)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let images = state.filteredHits.filter { $0.kind == .image }
                    let documents = state.filteredHits.filter { $0.kind != .image }
                    if !images.isEmpty {
                        HStack {
                            Label("Images", systemImage: "photo")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(LensDesign.textPrimary)
                            Text("\(images.count) results")
                                .font(.system(size: 11))
                                .foregroundStyle(LensDesign.textSecondary)
                            Spacer()
                            Button("View All") { state.fileType = .image }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(LensDesign.accent)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3),
                                  spacing: 12) {
                            ForEach(images) { hit in
                                ImageGridCard(hit: hit, selected: state.selected == hit.id)
                                    .onTapGesture { state.select(hit) }
                                    .onTapGesture(count: 2) { state.select(hit); state.openSelected() }
                                    .contextMenu { contextMenu(hit) }
                            }
                        }
                    }
                    if !documents.isEmpty {
                        HStack {
                            Label("Documents", systemImage: "doc")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(LensDesign.textPrimary)
                            Text("\(documents.count) results")
                                .font(.system(size: 11))
                                .foregroundStyle(LensDesign.textSecondary)
                            Spacer()
                        }
                        VStack(spacing: 0) {
                            ForEach(documents) { hit in
                                DocumentRow(hit: hit, selected: state.selected == hit.id, terms: terms)
                                    .onTapGesture { state.select(hit) }
                                    .onTapGesture(count: 2) { state.select(hit); state.openSelected() }
                                    .contextMenu { contextMenu(hit) }
                                if hit.id != documents.last?.id {
                                    Divider().overlay(LensDesign.divider)
                                }
                            }
                        }
                        .background(LensDesign.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(LensDesign.cardStroke)
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 12) {
            if let issue = state.queryIssue {
                ContentUnavailableView("Check your filters", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text(issue))
            } else if state.relatedTo != nil {
                ContentUnavailableView("No related files yet", systemImage: "doc.on.doc",
                                       description: Text("Index the file with the English document model to find similar documents."))
            } else if state.sources.isEmpty {
                ContentUnavailableView("Search your folders", systemImage: "folder",
                                       description: Text("Choose a folder to index its documents."))
                HStack {
                    Button("Choose Folder") { state.chooseFolder() }
                    Button("Try Sample Files") { state.trySampleFiles() }
                }
            } else if state.count == 0 && state.indexing {
                ProgressView(state.indexingStatusText)
                Text("Search becomes available as files are indexed.")
                    .font(.system(size: 12))
                    .foregroundStyle(LensDesign.textSecondary)
            } else if state.count == 0 && state.isPaused {
                ContentUnavailableView("Indexing paused", systemImage: "pause.circle",
                                       description: Text("Resume indexing to make your files searchable."))
                Button("Resume") { state.resumeIndexing() }
            } else if state.count == 0 {
                ContentUnavailableView("No files indexed yet", systemImage: "folder",
                                       description: Text("Rescan the selected folders to make them searchable."))
                Button("Rescan Now") { state.refresh() }
                    .disabled(!state.canRescan)
            } else if !state.hasSearch {
                ContentUnavailableView("Search your files", systemImage: "magnifyingglass")
                if state.hasSampleSource {
                    Text("Try a sample query")
                        .font(.system(size: 12))
                        .foregroundStyle(LensDesign.textSecondary)
                    HStack {
                        Button("Thermocouple") { state.query = "thermocouple" }
                        Button("Attention") { state.query = "attention" }
                    }
                }
            } else if state.keywordSearching {
                ProgressView("Searching filenames…")
            } else if state.searching {
                ProgressView("Searching by meaning…")
            } else {
                ContentUnavailableView("No matching files", systemImage: "magnifyingglass")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func contextMenu(_ hit: SearchHit) -> some View {
        Button("Open") { state.select(hit); state.openSelected() }
        Button("Quick Look") { Task { quickLook = await state.previewItem(for: hit) } }
        Button("Show in Finder") { state.select(hit); state.openSelected(reveal: true) }
        Button("Copy Path") { state.copyPath(of: hit) }
        Divider()
        Button(state.isFavorite(hit) ? "Remove from Favorites" : "Add to Favorites") {
            state.toggleFavorite(hit)
        }
        if hit.isPDF {
            Button("Open Document Intelligence") { state.openDocument(hit) }
        }
        if hit.isMedia {
            Button("Open Media Intelligence") { state.openMedia(hit) }
        }
        if !state.collections.isEmpty {
            Menu("Add to Collection") {
                ForEach(state.collections) { collection in
                    Button(collection.name) { state.addToCollection(hit, collection: collection) }
                }
            }
        }
    }
}

private struct LightFilterChips: View {
    @Bindable var state: AppState

    private let tabs: [(SearchFileType, String, String)] = [
        (.all, "All Results", "square.stack"), (.image, "Images", "photo"),
        (.documents, "Documents", "doc"), (.pdf, "PDFs", "doc.richtext"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(tabs, id: \.0) { type, title, icon in
                        Button {
                            state.selectLibrary(type == .image ? .images : type == .documents ? .documents
                                                : type == .pdf ? .pdf : .all)
                        } label: {
                            Chip(title: title, icon: icon, selected: state.fileType == type)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    MenuChip(title: state.sortOrder.rawValue) {
                        ForEach(SortOrder.allCases) { order in
                            Button(order.rawValue) { state.sortOrder = order }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    MenuChip(title: state.timeFilter.rawValue, icon: "calendar") {
                        ForEach(SearchDateRange.allCases) { range in
                            Button(range.rawValue) { state.timeFilter = range }
                        }
                    }
                    MenuChip(title: state.fileType == .all ? "Any Type" : state.fileType.rawValue) {
                        ForEach(SearchFileType.allCases) { type in
                            Button(type.rawValue) { state.fileType = type }
                        }
                    }
                    MenuChip(title: state.sources.first { $0.path == state.sourceFilter }.map(state.title(for:)) ?? "Any Source") {
                        Button("Any Source") { state.sourceFilter = nil }
                        ForEach(state.sources) { source in
                            Button(state.title(for: source)) { state.sourceFilter = source.path }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

struct FilterChips: View {
    @Bindable var state: AppState

    var body: some View {
        HStack(spacing: 8) {
            MenuChip(title: state.fileType.rawValue, icon: "line.3.horizontal.decrease") {
                ForEach(SearchFileType.allCases) { type in
                    Button(type.rawValue) {
                        state.favoritesOnly = false
                        state.fileType = type
                    }
                }
            }
            MenuChip(title: "Type", icon: "doc") {
                ForEach(SearchFileType.allCases) { type in
                    Button(type.rawValue) {
                        state.favoritesOnly = false
                        state.fileType = type
                    }
                }
            }
            MenuChip(title: state.timeFilter.rawValue, icon: "calendar") {
                ForEach(SearchDateRange.allCases) { range in
                    Button(range.rawValue) { state.timeFilter = range }
                }
            }
            MenuChip(title: "Size", icon: "arrow.up.arrow.down") {
                Button("Largest First") { state.sortOrder = .size }
                Button("Name") { state.sortOrder = .name }
                Button("Date Modified") { state.sortOrder = .date }
            }
            Spacer(minLength: 4)
            MenuChip(title: state.sortOrder.rawValue, icon: "arrow.up.arrow.down") {
                ForEach(SortOrder.allCases) { order in
                    Button(order.rawValue) { state.sortOrder = order }
                }
            }
        }
    }
}

struct MenuChip<Content: View>: View {
    let title: String
    var icon: String?
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            Chip(title: title, icon: icon, trailingChevron: true)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - Result rows

struct ResultCard: View {
    let hit: SearchHit
    let selected: Bool
    let terms: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            FileThumbnail(hit: hit, size: 76, corner: 8)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    FileTypeBadge(kind: hit.kind)
                    Text(hit.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Image(systemName: "folder").font(.system(size: 9))
                    Text(hit.relativeFolder).lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(Fmt.bytes(hit.fileSize)) · \(Fmt.date(hit.modified))")
                }
                .font(.system(size: 10))
                .foregroundStyle(LensDesign.textSecondary)
                if !hit.excerpt.isEmpty {
                    HighlightedText(text: hit.excerpt, terms: terms,
                                    font: .system(size: 11), color: LensDesign.textSecondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(12)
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

struct ImageGridCard: View {
    let hit: SearchHit
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                FileThumbnail(hit: hit, size: proxy.size.width, height: 112, corner: 10)
            }
            .frame(height: 112)
            Text(hit.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(LensDesign.textPrimary)
                .lineLimit(1)
            Text("\(Fmt.bytes(hit.fileSize)) · \(Fmt.date(hit.modified))")
                .font(.system(size: 9))
                .foregroundStyle(LensDesign.textSecondary)
        }
        .padding(8)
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

struct DocumentRow: View {
    let hit: SearchHit
    let selected: Bool
    let terms: [String]

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            FileThumbnail(hit: hit, size: 34, corner: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                    .lineLimit(1)
                Text(hit.relativeFolder)
                    .font(.system(size: 10))
                    .foregroundStyle(LensDesign.textSecondary)
                    .lineLimit(1)
            }
            .frame(width: 190, alignment: .leading)
            HighlightedText(text: hit.excerpt, terms: terms,
                            font: .system(size: 10), color: LensDesign.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(hit.kind.label) · \(Fmt.bytes(hit.fileSize)) · \(Fmt.date(hit.modified))")
                .font(.system(size: 9))
                .foregroundStyle(LensDesign.textTertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(selected ? LensDesign.selection : Color.clear)
        .contentShape(Rectangle())
    }
}

// MARK: - Inspector

struct WorkspaceInspector: View {
    @Bindable var state: AppState
    @Binding var quickLook: URL?
    @State private var summary = ""
    @State private var related: [SearchHit] = []

    var body: some View {
        Group {
            if let hit = state.selectedHit {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header(hit)
                        preview(hit)
                        summaryCard(hit)
                        matchCard(hit)
                        actionGrid(hit)
                        if hit.kind == .image {
                            relatedCard(hit)
                            extractedCard(hit)
                        }
                    }
                    .padding(16)
                }
                .task(id: hit.id) {
                    summary = ""
                    related = []
                    let data = hit.isMedia || hit.isImage ? nil : await state.previewData(for: hit)
                    let text = await DocumentText.summary(for: hit, data: data)
                    let matches = await state.relatedHits(for: hit)
                    if !Task.isCancelled { summary = text; related = matches }
                }
            } else {
                ContentUnavailableView("Select a result", systemImage: "doc.text.magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(LensDesign.surface)
    }

    private func header(_ hit: SearchHit) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                FileTypeBadge(kind: hit.kind)
                Text(hit.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    state.toggleFavorite(hit)
                } label: {
                    Image(systemName: state.isFavorite(hit) ? "star.fill" : "star")
                        .font(.system(size: 13))
                        .foregroundStyle(state.isFavorite(hit) ? LensDesign.accent : LensDesign.textSecondary)
                }
                .buttonStyle(.plain)
                Menu {
                    Button("Copy Path") { state.copyPath(of: hit) }
                    Button("Quick Look") { Task { quickLook = await state.previewItem(for: hit) } }
                    if !state.collections.isEmpty {
                        Menu("Add to Collection") {
                            ForEach(state.collections) { collection in
                                Button(collection.name) { state.addToCollection(hit, collection: collection) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .foregroundStyle(LensDesign.textSecondary)
            }
            Text("\(Fmt.bytes(hit.fileSize)) · \(Fmt.date(hit.modified))")
                .font(.system(size: 11))
                .foregroundStyle(LensDesign.textSecondary)
        }
    }

    @ViewBuilder
    private func preview(_ hit: SearchHit) -> some View {
        if hit.isPDF {
            PDFInspectorPreview(hit: hit)
        } else if hit.kind == .image {
            ImagePreview(hit: hit)
        } else if hit.isMedia {
            MediaPoster(url: hit.url)
        } else {
            FileThumbnail(hit: hit, size: 340, height: 200, corner: 10)
        }
    }

    private func summaryCard(_ hit: SearchHit) -> some View {
        PanelCard {
            VStack(alignment: .leading, spacing: 7) {
                Label("Summary", systemImage: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                Text(summary.isEmpty ? hit.excerpt : summary)
                    .font(.system(size: 11))
                    .foregroundStyle(LensDesign.textSecondary)
                    .lineLimit(8)
            }
        }
    }

    private func matchCard(_ hit: SearchHit) -> some View {
        PanelCard {
            VStack(alignment: .leading, spacing: 7) {
                Label("Match Explanation", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LensDesign.textPrimary)
                HighlightedText(text: explanation(hit), terms: terms,
                                font: .system(size: 11), color: LensDesign.textSecondary)
                    .lineLimit(6)
            }
        }
    }

    private var terms: [String] {
        state.query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private func explanation(_ hit: SearchHit) -> String {
        let typed = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            return "This file is indexed in \(hit.relativeFolder). Select a query to see why it matched."
        }
        return "This file is a strong match because it directly contains “\(typed)” in its indexed text. The excerpt above shows the surrounding context from \(hit.relativeFolder)."
    }

    private func actionGrid(_ hit: SearchHit) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ActionTile(title: "Open File", icon: "arrow.up.forward.app", prominent: true) {
                state.select(hit); state.openSelected()
            }
            ActionTile(title: "Reveal in Finder", icon: "folder") {
                state.select(hit); state.openSelected(reveal: true)
            }
            ActionTile(title: "Find Related", icon: "point.3.connected.trianglepath.dotted",
                       enabled: state.modelInstalled) {
                state.findRelated(to: hit)
            }
            if hit.isPDF {
                ActionTile(title: "Ask this File", icon: "text.bubble") {
                    state.openDocument(hit)
                }
            } else if hit.isMedia {
                ActionTile(title: "Open Media", icon: "play.rectangle") {
                    state.openMedia(hit)
                }
            } else {
                ActionTile(title: "Quick Look", icon: "eye") {
                    Task { quickLook = await state.previewItem(for: hit) }
                }
            }
        }
    }

    private func relatedCard(_ hit: SearchHit) -> some View {
        PanelCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Related Files", systemImage: "square.stack.3d.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    Spacer()
                    Text("\(related.count)")
                        .font(.system(size: 10))
                        .foregroundStyle(LensDesign.textTertiary)
                }
                if related.isEmpty {
                    Text("Related files appear after the English document model indexes this folder.")
                        .font(.system(size: 10))
                        .foregroundStyle(LensDesign.textTertiary)
                } else {
                    ForEach(related) { item in
                        Button {
                            state.select(item)
                        } label: {
                            HStack(spacing: 8) {
                                FileThumbnail(hit: item, size: 26, corner: 5)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(LensDesign.textPrimary)
                                        .lineLimit(1)
                                    Text("\(Fmt.bytes(item.fileSize)) · \(Fmt.date(item.modified))")
                                        .font(.system(size: 9))
                                        .foregroundStyle(LensDesign.textSecondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func extractedCard(_ hit: SearchHit) -> some View {
        PanelCard {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Extracted Text", systemImage: "text.viewfinder")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(LensDesign.textPrimary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(hit.excerpt, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc").font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(LensDesign.accent)
                }
                Text(hit.excerpt.isEmpty ? "No text was recognized in this image." : hit.excerpt)
                    .font(.system(size: 11))
                    .foregroundStyle(LensDesign.textSecondary)
                    .lineLimit(8)
            }
        }
    }
}

// MARK: - Previews

struct PDFInspectorPreview: View {
    @Environment(AppState.self) private var state
    let hit: SearchHit
    @State private var document: PDFDocument?
    @State private var pageIndex = 0
    @State private var zoom: CGFloat = 1

    var body: some View {
        VStack(spacing: 8) {
            if let document {
                PDFPreview(document: document, pageIndex: pageIndex, zoom: zoom)
                    .frame(height: 300)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LensDesign.cardStroke)
                    }
                HStack(spacing: 12) {
                    Button { pageIndex = max(0, pageIndex - 1) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(pageIndex == 0)
                    Text("\(pageIndex + 1) of \(document.pageCount)")
                        .font(.system(size: 10))
                    Button { pageIndex = min(document.pageCount - 1, pageIndex + 1) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(pageIndex >= document.pageCount - 1)
                    Spacer()
                    Button { zoom = max(0.5, zoom / 1.25) } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    Button { zoom = min(3, zoom * 1.25) } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    Button { zoom = 1 } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(LensDesign.textSecondary)
            } else {
                ProgressView().frame(height: 300)
            }
        }
        .task(id: hit.id + ":" + String(hit.page ?? 0)) {
            document = nil
            guard let data = await state.previewData(for: hit), !Task.isCancelled else { return }
            document = PDFDocument(data: data)
            pageIndex = max(0, min((hit.page ?? 1) - 1, (document?.pageCount ?? 1) - 1))
        }
    }
}

struct PDFPreview: NSViewRepresentable {
    let document: PDFDocument
    let pageIndex: Int
    var zoom: CGFloat = 1

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.backgroundColor = .white
        view.document = document
        if let page = document.page(at: pageIndex) { view.go(to: page) }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
        if let page = document.page(at: pageIndex), view.currentPage !== page { view.go(to: page) }
        if zoom == 1 {
            view.autoScales = true
        } else {
            view.autoScales = false
            let fit = view.scaleFactorForSizeToFit
            if fit > 0 { view.scaleFactor = fit * zoom }
        }
    }
}

struct ImagePreview: View {
    @Environment(AppState.self) private var state
    let hit: SearchHit
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(height: 240)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                FileThumbnail(hit: hit, size: 340, height: 200, corner: 10)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(LensDesign.cardStroke)
        }
        .task(id: hit.id) {
            image = nil
            guard let data = await state.previewData(for: hit), !Task.isCancelled else { return }
            image = NSImage(data: data)
        }
    }
}

struct MediaPoster: View {
    let url: URL
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x2A2F4A), Color(hex: 0x4B3F7A)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(spacing: 8) {
                Image(systemName: FileKind.of(url) == .video ? "film" : "waveform")
                    .font(.system(size: 30))
                    .foregroundStyle(.white.opacity(0.9))
                Text(url.lastPathComponent)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(12)
        }
        .frame(height: 180)
    }
}

struct QuickLookPopover: ViewModifier {
    @Binding var url: URL?

    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(get: { url != nil }, set: { if !$0 { url = nil } })) {
            if let url {
                QuickLookPreview(url: url)
                    .frame(width: 540, height: 420)
            }
        }
    }
}

struct QuickLookPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
}

// MARK: - Helpers

enum DocumentText {
    static func summary(for hit: SearchHit, data: Data?) async -> String {
        await Task.detached(priority: .utility) {
            switch hit.kind {
            case .pdf:
                guard let data, let document = PDFDocument(data: data) else { return hit.excerpt }
                let index = max(0, (hit.page ?? 1) - 1)
                let text = document.page(at: index)?.string ?? document.page(at: 0)?.string ?? ""
                return clean(text)
            case .image:
                return hit.excerpt
            case .audio, .video:
                return hit.excerpt
            default:
                guard let data, let text = String(data: data, encoding: .utf8) else { return hit.excerpt }
                return clean(text)
            }
        }.value
    }

    static func clean(_ text: String) -> String {
        let joined = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(joined.prefix(900))
    }
}

struct NewCollectionSheet: View {
    @Binding var name: String
    var create: () -> Void
    var cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Collection").font(.system(size: 16, weight: .semibold))
            TextField("Collection name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(create)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Create", action: create)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}
