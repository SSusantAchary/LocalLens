import AppKit
import Foundation
import LocalLensKit
import MLXOneWorkerClient
import Observation

enum SearchMode: String, CaseIterable, Identifiable {
    case hybrid = "Hybrid"
    case keyword = "Keyword"
    case meaning = "Meaning"

    var id: Self { self }
}

enum WorkspacePage: String, CaseIterable, Identifiable {
    case settings = "Settings"
    case welcome = "Welcome"
    case sources = "Choose Folders"
    case models = "Download Models"
    case privacy = "Privacy"
    case performance = "Performance"
    case keyboard = "Keyboard Shortcut"
    case appearance = "Appearance"

    var id: Self { self }

    var icon: String {
        switch self {
        case .settings: "gearshape"
        case .welcome: "house"
        case .sources: "folder"
        case .models: "arrow.down.circle"
        case .privacy: "lock"
        case .performance: "gauge.with.dots.needle.67percent"
        case .keyboard: "keyboard"
        case .appearance: "paintpalette"
        }
    }
}

enum WorkspaceMode: String, Sendable {
    case search, document, media
}

enum LibraryFilter: Hashable, Sendable {
    case all, recent, favorites, documents, images, audio, video, code, pdf, data
}

enum SortOrder: String, CaseIterable, Identifiable {
    case relevance = "Relevance"
    case name = "Name"
    case date = "Date Modified"
    case size = "Size"

    var id: Self { self }
}

enum IndexingPhase: Equatable {
    case noSources
    case scanning
    case indexing(processed: Int, total: Int)
    case embedding
    case paused
    case ready
}

struct Collection: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var paths: [String] = []
}

struct MediaResult: Identifiable, Sendable {
    let hit: SearchHit
    let cues: [MediaCue]
    let matches: [MediaCue]
    var id: String { hit.id }
}

@Observable @MainActor
final class AppState {
    private let search: LocalSearch?
    private let setup: ModelSetup
    private let worker: WorkerClient
    private var queryTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var mediaTask: Task<Void, Never>?
    private var watcher: FolderWatcher?
    private var refreshNeeded = false
    private var started = false
    private var sampleQueryPending = false

    private static let favoritesKey = "favorites"
    private static let collectionsKey = "collections"
    private static let notesKey = "notes"

    var page: WorkspacePage = .settings
    var workspaceMode: WorkspaceMode = .search
    var showingWelcome = true
    var sources: [Source] = []
    var query = "" { didSet { submitSearch() } }
    var fileType: SearchFileType = .all { didSet { submitSearch() } }
    var sourceFilter: String? { didSet { submitSearch() } }
    var timeFilter: SearchDateRange = .anytime { didSet { submitSearch() } }
    var mode: SearchMode = .hybrid { didSet { submitSearch() } }
    var hits: [SearchHit] = []
    var selected: SearchHit.ID?
    var previewURL: URL?
    var count = 0
    var counts = LibraryCounts()
    var recentCount = 0
    var notice: String?
    var semanticStatus: String?
    var queryIssue: String?
    var indexing = false
    var preparingSamples = false
    var searching = false
    var keywordSearching = false
    var installing = false
    var isPaused = false
    var currentSource: String?
    var indexProgress: IndexProgress?
    var focusRequest = 0
    private var queryGeneration = 0
    private var semanticGeneration = 0
    var storageBytes: Int64?
    var downloadedModelBytes: Int64?
    var pendingRemoval: Source?
    var confirmModelRemoval = false
    var removingModel = false
    var relatedTo: String?
    var processingLimit = UserDefaults.standard.integer(forKey: "processingLimit") {
        didSet {
            UserDefaults.standard.set(processingLimit, forKey: "processingLimit")
        }
    }

    var useGPU = UserDefaults.standard.object(forKey: "useGPU") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(useGPU, forKey: "useGPU")
            worker.setGPUEnabled(useGPU)
        }
    }

    var modelInstalled: Bool
    var shortcut = SearchShortcut(rawValue: UserDefaults.standard.string(forKey: "searchShortcut") ?? "")
        ?? .controlOption

    var favoritesOnly = false
    var favorites: Set<String> = []
    var collections: [Collection] = []
    var notes: [String: String] = [:]
    var sortOrder: SortOrder = .relevance
    var collectionFilter: UUID?

    var mediaQuery = "" { didSet { submitMediaSearch() } }
    var mediaResults: [MediaResult] = []
    var mediaSelected: SearchHit.ID?
    var mediaSearching = false

    var modelBytes: Int64? { try? setup.manifest().totalBytes }
    var modelCanBeRemoved: Bool { modelInstalled && setup.isManaged }
    var modelDiskAvailable: Int64? {
        try? LocalLensPaths.support.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    private var sampleURL: URL { LocalLensPaths.support.appending(path: "Sample Files", directoryHint: .isDirectory) }
    var hasSampleSource: Bool { sources.contains { $0.path == sampleURL.path } }
    var hasSearch: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || fileType != .all || sourceFilter != nil
            || timeFilter != .anytime
    }

    var indexingPhase: IndexingPhase {
        if sources.isEmpty { return .noSources }
        if isPaused { return .paused }
        if indexing {
            if let progress = indexProgress {
                if progress.embedding { return .embedding }
                if progress.total > 0 { return .indexing(processed: progress.processed, total: progress.total) }
            }
            return .scanning
        }
        return .ready
    }

    var indexingStatusText: String {
        switch indexingPhase {
        case .noSources:
            return "No folders indexed"
        case .scanning:
            return currentSource.map { "Scanning \($0)…" } ?? "Scanning folders…"
        case .indexing(let processed, let total):
            return "Indexing \(processed.formatted()) of \(total.formatted()) files"
        case .embedding:
            return "Preparing semantic search…"
        case .paused:
            return "Indexing paused"
        case .ready:
            return "\(count.formatted()) files searchable"
        }
    }

    var canRescan: Bool { !indexing && !isPaused && !sources.isEmpty }

    var rescanHint: String? {
        if sources.isEmpty { return "Add a folder first." }
        if indexing { return "A scan is already running." }
        if isPaused { return "Resume indexing to scan again." }
        return nil
    }

    var libraryFilter: LibraryFilter {
        if favoritesOnly { return .favorites }
        if timeFilter == .lastWeek && fileType == .all { return .recent }
        switch fileType {
        case .all: return .all
        case .documents: return .documents
        case .image: return .images
        case .audio: return .audio
        case .video: return .video
        case .code: return .code
        case .pdf: return .pdf
        case .data: return .data
        case .media: return .all
        }
    }

    var filteredHits: [SearchHit] {
        var result = hits
        if favoritesOnly { result = result.filter { favorites.contains($0.path) } }
        if let collectionFilter, let collection = collections.first(where: { $0.id == collectionFilter }) {
            let paths = Set(collection.paths)
            result = result.filter { paths.contains($0.path) }
        }
        switch sortOrder {
        case .relevance:
            break
        case .name:
            result.sort(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        case .date:
            result.sort(by: { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) })
        case .size:
            result.sort(by: { ($0.fileSize ?? 0) > ($1.fileSize ?? 0) })
        }
        return result
    }

    var selectedHit: SearchHit? { hits.first(where: { $0.id == selected }) }
    var selectedMediaResult: MediaResult? { mediaResults.first(where: { $0.id == mediaSelected }) }

    init() {
        let config = WorkerConfiguration.bundled(model: LocalLensPaths.checkpoint)
        setup = ModelSetup(configuration: config.manifest, checkpoint: config.model)
        worker = WorkerClient(configuration: config, useGPU: UserDefaults.standard.object(forKey: "useGPU") as? Bool ?? true)
        modelInstalled = FileManager.default.fileExists(atPath: config.model.appending(path: "model.safetensors").path)
        favorites = Set(UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? [])
        if let data = UserDefaults.standard.data(forKey: Self.collectionsKey),
           let decoded = try? JSONDecoder().decode([Collection].self, from: data) {
            collections = decoded
        }
        if let data = UserDefaults.standard.data(forKey: Self.notesKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            notes = decoded
        }
        do {
            search = try LocalSearch(database: LocalLensPaths.database, worker: worker)
        } catch {
            search = nil
            notice = error.localizedDescription
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        await reload()
        refresh()
    }

    // MARK: Navigation

    func openSearch() {
        showingWelcome = false
        workspaceMode = .search
        focusRequest += 1
    }

    func openDocument(_ hit: SearchHit) {
        selected = hit.id
        showingWelcome = false
        workspaceMode = .document
    }

    func openMedia(_ hit: SearchHit) {
        selected = hit.id
        mediaSelected = hit.id
        showingWelcome = false
        workspaceMode = .media
        if mediaQuery.isEmpty { mediaQuery = query }
        submitMediaSearch()
    }

    func closeWorkspace() {
        showingWelcome = true
        workspaceMode = .search
    }

    func selectLibrary(_ filter: LibraryFilter) {
        favoritesOnly = filter == .favorites
        collectionFilter = nil
        switch filter {
        case .all:
            fileType = .all; timeFilter = .anytime
        case .recent:
            fileType = .all; timeFilter = .lastWeek
        case .favorites:
            fileType = .all; timeFilter = .anytime
        case .documents:
            fileType = .documents; timeFilter = .anytime
        case .images:
            fileType = .image; timeFilter = .anytime
        case .audio:
            fileType = .audio; timeFilter = .anytime
        case .video:
            fileType = .video; timeFilter = .anytime
        case .code:
            fileType = .code; timeFilter = .anytime
        case .pdf:
            fileType = .pdf; timeFilter = .anytime
        case .data:
            fileType = .data; timeFilter = .anytime
        }
    }

    func selectCollection(_ collection: Collection) {
        favoritesOnly = false
        collectionFilter = collection.id
        fileType = .all
        timeFilter = .anytime
    }

    // MARK: Favorites, collections, notes

    func isFavorite(_ hit: SearchHit) -> Bool { favorites.contains(hit.path) }

    func toggleFavorite(_ hit: SearchHit) {
        if favorites.contains(hit.path) { favorites.remove(hit.path) } else { favorites.insert(hit.path) }
        UserDefaults.standard.set(Array(favorites), forKey: Self.favoritesKey)
    }

    func addCollection(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        collections.append(Collection(name: trimmed))
        persistCollections()
    }

    func removeCollection(_ collection: Collection) {
        collections.removeAll { $0.id == collection.id }
        if collectionFilter == collection.id { collectionFilter = nil }
        persistCollections()
    }

    func addToCollection(_ hit: SearchHit, collection: Collection) {
        guard let index = collections.firstIndex(where: { $0.id == collection.id }) else { return }
        if !collections[index].paths.contains(hit.path) {
            collections[index].paths.append(hit.path)
            persistCollections()
        }
    }

    private func persistCollections() {
        if let data = try? JSONEncoder().encode(collections) {
            UserDefaults.standard.set(data, forKey: Self.collectionsKey)
        }
    }

    func note(for path: String) -> String { notes[path] ?? "" }

    func setNote(_ text: String, for path: String) {
        if text.isEmpty { notes.removeValue(forKey: path) } else { notes[path] = text }
        if let data = try? JSONEncoder().encode(notes) {
            UserDefaults.standard.set(data, forKey: Self.notesKey)
        }
    }

    // MARK: Sources and indexing

    func chooseFolder(goToSearch: Bool = false) {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = false
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = false
        dialog.prompt = "Index Folder"
        guard dialog.runModal() == .OK, let url = dialog.url, let search else { return }
        Task {
            do {
                _ = try await search.addSource(url)
                await reload()
                if goToSearch { openSearch() }
                refresh()
            } catch { notice = error.localizedDescription }
        }
    }

    func trySampleFiles() {
        guard let search, !preparingSamples else { return }
        preparingSamples = true
        Task {
            defer { preparingSamples = false }
            do {
                guard let resource = Bundle.main.resourceURL?.appending(path: "Demo", directoryHint: .isDirectory),
                      FileManager.default.fileExists(atPath: resource.path) else {
                    throw SearchFailure("Sample files are unavailable in this build.")
                }
                let destination = sampleURL
                try await Task.detached(priority: .utility) {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        let values = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                        guard values.isDirectory == true, values.isSymbolicLink != true else {
                            throw SearchFailure("The sample folder is unavailable.")
                        }
                        let assets = try FileManager.default.contentsOfDirectory(at: resource, includingPropertiesForKeys: nil)
                        for asset in assets {
                            let target = destination.appending(path: asset.lastPathComponent)
                            if !FileManager.default.fileExists(atPath: target.path) {
                                try FileManager.default.copyItem(at: asset, to: target)
                            }
                        }
                    } else {
                        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                                withIntermediateDirectories: true)
                        let staging = destination.deletingLastPathComponent().appending(path: UUID().uuidString)
                        defer { try? FileManager.default.removeItem(at: staging) }
                        try FileManager.default.copyItem(at: resource, to: staging)
                        try FileManager.default.moveItem(at: staging, to: destination)
                    }
                }.value
                _ = try await search.addSource(destination)
                await reload()
                workspaceMode = .search
                showingWelcome = false
                query = ""
                sampleQueryPending = true
                resumeIndexing()
            } catch { notice = error.localizedDescription }
        }
    }

    func title(for source: Source) -> String {
        source.url.lastPathComponent
    }

    func requestRemoval(of source: Source) { pendingRemoval = source }

    func revealLocalData() {
        NSWorkspace.shared.activateFileViewerSelecting([LocalLensPaths.support])
    }

    func remove(_ source: Source) {
        guard let search else { return }
        scanTask?.cancel()
        Task {
            do {
                try await search.removeSource(source)
                if sourceFilter == source.path { sourceFilter = nil }
                await reload()
                submitSearch()
                refresh()
            } catch { notice = error.localizedDescription }
        }
    }

    func refresh() {
        guard let search, !sources.isEmpty, !isPaused, !removingModel else { return }
        guard scanTask == nil else { refreshNeeded = true; return }
        let selectedSources = sources
        indexing = true
        scanTask = Task {
            defer {
                indexing = false
                currentSource = nil
                indexProgress = nil
                scanTask = nil
                if refreshNeeded { refreshNeeded = false; refresh() }
            }
            for source in selectedSources {
                guard !Task.isCancelled else { return }
                currentSource = title(for: source)
                do {
                    let report = try await search.index(source, semantic: modelInstalled, parallelFiles: processingLimit == 6 ? 6 : 4) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.indexing else { return }
                            self.indexProgress = progress
                            if progress.embedding || progress.processed == 1 || progress.processed == progress.total {
                                self.count = (try? await search.fileCount()) ?? self.count
                                self.counts = (try? await search.counts()) ?? self.counts
                                self.recentCount = (try? await search.recentCount()) ?? self.recentCount
                                if self.sampleQueryPending, self.query.isEmpty, progress.processed > 0 {
                                    self.sampleQueryPending = false
                                    self.query = "thermocouple"
                                } else if self.relatedTo == nil {
                                    self.refreshKeywordResults()
                                }
                            }
                        }
                    }
                    semanticStatus = report.semanticIssue
                    if report.unavailable > 0 {
                        notice = "\(report.unavailable) files could not be read in \(source.url.lastPathComponent)."
                    }
                    count = try await search.fileCount()
                    counts = try await search.counts()
                    recentCount = try await search.recentCount()
                    storageBytes = try await search.storageBytes()
                } catch is CancellationError {
                    return
                } catch { notice = error.localizedDescription }
            }
            if sampleQueryPending {
                sampleQueryPending = false
                if query.isEmpty { query = "thermocouple" }
                else { submitSearch() }
            } else if relatedTo == nil {
                submitSearch()
            }
            if workspaceMode == .media { submitMediaSearch() }
        }
    }

    func pauseIndexing() {
        isPaused = true
        refreshNeeded = false
        scanTask?.cancel()
    }

    func resumeIndexing() {
        isPaused = false
        refresh()
    }

    // MARK: Model

    func installModel() {
        guard installTask == nil, !removingModel else { return }
        installing = true
        downloadedModelBytes = nil
        installTask = Task {
            defer { installing = false; installTask = nil; downloadedModelBytes = nil }
            do {
                try await setup.install { [weak self] bytes in
                    Task { @MainActor in
                        guard let self, self.installing else { return }
                        self.downloadedModelBytes = max(self.downloadedModelBytes ?? 0, bytes)
                    }
                }
                modelInstalled = true
                semanticStatus = nil
                refresh()
            } catch {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
            }
        }
    }

    func cancelInstallation() { installTask?.cancel() }

    func removeModel() {
        guard modelCanBeRemoved, !installing, !removingModel, let search else { return }
        let scan = scanTask
        modelInstalled = false
        removingModel = true
        queryTask?.cancel()
        scan?.cancel()
        Task {
            defer { removingModel = false; refresh() }
            await scan?.value
            // An unavailable worker has no live model to release.
            try? await worker.unload()
            do {
                try setup.removeManagedModel()
                try await search.clearEmbeddings()
                semanticStatus = nil
            } catch {
                modelInstalled = FileManager.default.fileExists(atPath: setup.checkpoint.appending(path: "model.safetensors").path)
                notice = error.localizedDescription
            }
        }
    }

    // MARK: Search

    func findRelated(to hit: SearchHit) {
        guard let search else { return }
        queryTask?.cancel()
        queryTask = Task {
            do {
                let similar = try await search.related(toPath: hit.path, page: hit.page)
                try Task.checkCancellation()
                relatedTo = hit.name
                searching = false
                apply(similar)
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
    }

    func closeRelated() { submitSearch() }

    func select(_ hit: SearchHit) {
        selected = hit.id
        previewURL = nil
        guard let search else { return }
        Task {
            let verified = try? await search.verifiedURL(for: hit)
            guard selected == hit.id else { return }
            previewURL = verified
        }
    }

    func moveSelection(_ amount: Int) {
        let list = filteredHits
        guard !list.isEmpty else { return }
        let current = list.firstIndex(where: { $0.id == selected }) ?? 0
        select(list[min(max(0, current + amount), list.count - 1)])
    }

    @discardableResult
    func openSelected(reveal: Bool = false) -> Bool {
        guard let hit = selectedHit,
              filteredHits.contains(where: { $0.id == hit.id }),
              let search else { return false }
        Task {
            do {
                let url = try await search.verifiedURL(for: hit)
                if reveal {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else {
                    NSWorkspace.shared.open(url)
                }
            } catch { notice = error.localizedDescription }
        }
        return true
    }

    func copyPath(of hit: SearchHit) {
        Task {
            guard let url = await previewItem(for: hit) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
    }

    func previewItem(for hit: SearchHit) async -> URL? {
        try? await search?.verifiedURL(for: hit)
    }

    func previewData(for hit: SearchHit) async -> Data? {
        try? await search?.previewData(for: hit)
    }

    func answer(_ question: String, in hit: SearchHit) async throws -> [DocumentPassage] {
        guard let search else { return [] }
        return try await search.answer(question, in: hit, useSemanticRanking: modelInstalled)
    }

    func transcript(for hit: SearchHit) async -> [MediaCue] {
        (try? await search?.transcript(for: hit)) ?? []
    }

    func relatedHits(for hit: SearchHit, limit: Int = 4) async -> [SearchHit] {
        (try? await search?.related(toPath: hit.path, page: hit.page, limit: limit)) ?? []
    }

    private func reload() async {
        guard let search else { return }
        do {
            sources = try await search.sources()
            count = try await search.fileCount()
            counts = try await search.counts()
            recentCount = try await search.recentCount()
            storageBytes = try await search.storageBytes()
            watcher = FolderWatcher(paths: sources.map(\.path)) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
        } catch { notice = error.localizedDescription }
    }

    private func refreshKeywordResults() {
        guard let search else { return }
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = SearchScope(type: fileType, source: sourceFilter, after: timeFilter.since)
        guard !typed.isEmpty || scope.isFiltered else { return }
        let generation = queryGeneration
        Task {
            guard let exact = try? await search.keyword(typed, scope: scope) else { return }
            guard generation == queryGeneration, !searching, semanticGeneration != generation else { return }
            apply(exact)
        }
    }

    private func submitSearch() {
        queryTask?.cancel()
        queryGeneration += 1
        let generation = queryGeneration
        relatedTo = nil
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = SearchScope(type: fileType, source: sourceFilter, after: timeFilter.since)
        let mode = mode
        queryIssue = nil
        guard let search, !typed.isEmpty || scope.isFiltered else {
            hits = []; selected = nil; previewURL = nil; searching = false; keywordSearching = false
            return
        }
        queryTask = Task {
            do {
                keywordSearching = true
                searching = false
                let exact = try await search.keyword(typed, scope: scope)
                try Task.checkCancellation()
                guard generation == queryGeneration else { return }
                keywordSearching = false
                apply(exact)
                guard mode != .keyword, modelInstalled, !typed.isEmpty else { return }
            } catch is CancellationError {
                if generation == queryGeneration { keywordSearching = false }
                return
            } catch {
                if generation == queryGeneration { keywordSearching = false }
                guard !Task.isCancelled else { return }
                apply([])
                queryIssue = error.localizedDescription
                return
            }
            searching = true
            do {
                try await Task.sleep(for: .milliseconds(250))
                let blended = try await search.search(typed, semanticOnly: mode == .meaning, scope: scope)
                try Task.checkCancellation()
                guard generation == queryGeneration else { return }
                apply(blended)
                semanticGeneration = generation
                searching = false
                semanticStatus = nil
            } catch {
                guard !Task.isCancelled else { return }
                searching = false
                semanticStatus = error.localizedDescription
            }
        }
    }

    private func submitMediaSearch() {
        mediaTask?.cancel()
        let typed = mediaQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let search else { mediaResults = []; return }
        mediaSearching = true
        mediaTask = Task {
            defer { if !Task.isCancelled { mediaSearching = false } }
            do {
                let hits = try await search.keyword(typed, limit: 60, scope: SearchScope(type: .media))
                try Task.checkCancellation()
                var results: [MediaResult] = []
                for hit in hits {
                    let cues = (try? await search.transcript(for: hit)) ?? []
                    try Task.checkCancellation()
                    let matches: [MediaCue]
                    if typed.isEmpty {
                        matches = Array(cues.prefix(3))
                    } else {
                        matches = cues.filter { $0.text.localizedCaseInsensitiveContains(typed) }
                    }
                    results.append(MediaResult(hit: hit, cues: cues, matches: matches))
                }
                mediaResults = results
                if mediaSelected == nil || !results.contains(where: { $0.id == mediaSelected }) {
                    mediaSelected = results.first?.id
                }
            } catch {
                if !Task.isCancelled { mediaResults = [] }
            }
        }
    }

    private func apply(_ newHits: [SearchHit]) {
        let old = selectedHit
        hits = newHits
        if let retained = newHits.first(where: { $0.id == selected }) {
            if retained.page != old?.page { select(retained) }
        } else if let first = newHits.first {
            select(first)
        } else {
            selected = nil
            previewURL = nil
        }
    }
}
