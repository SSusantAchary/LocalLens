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

@Observable @MainActor
final class AppState {
    private let search: LocalSearch?
    private let setup: ModelSetup
    private let worker: WorkerClient
    private var queryTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var watcher: FolderWatcher?
    private var refreshNeeded = false
    private var started = false
    private var sampleQueryPending = false

    var page: WorkspacePage = .welcome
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
    var notice: String?
    var semanticStatus: String?
    var queryIssue: String?
    var indexing = false
    var preparingSamples = false
    var searching = false
    var installing = false
    var isPaused = false
    var currentSource: String?
    var indexProgress: IndexProgress?
    var storageBytes: Int64?
    var downloadedModelBytes: Int64?
    var pendingRemoval: Source?
    var confirmModelRemoval = false
    var removingModel = false
    var relatedTo: String?
    var modelInstalled: Bool
    var shortcut = SearchShortcut(rawValue: UserDefaults.standard.string(forKey: "searchShortcut") ?? "")
        ?? .controlOption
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

    init() {
        let config = WorkerConfiguration.bundled(model: LocalLensPaths.checkpoint)
        setup = ModelSetup(configuration: config.manifest, checkpoint: config.model)
        worker = WorkerClient(configuration: config)
        modelInstalled = FileManager.default.fileExists(atPath: config.model.appending(path: "model.safetensors").path)
        do {
            search = try LocalSearch(database: LocalLensPaths.database, worker: worker)
        } catch {
            search = nil
            notice = error.localizedDescription
        }
    }

    var selectedHit: SearchHit? { hits.first(where: { $0.id == selected }) }

    func start() async {
        guard !started else { return }
        started = true
        await reload()
        refresh()
    }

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
                if goToSearch { page = .search }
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
                page = .search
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
                    let report = try await search.index(source, semantic: modelInstalled) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.indexing else { return }
                            self.indexProgress = progress
                            if progress.embedding || progress.processed == 1 || progress.processed == progress.total {
                                self.count = (try? await search.fileCount()) ?? self.count
                                if self.sampleQueryPending, self.query.isEmpty, progress.processed > 0 {
                                    self.sampleQueryPending = false
                                    self.query = "thermocouple"
                                } else if self.relatedTo == nil {
                                    self.submitSearch()
                                }
                            }
                        }
                    }
                    semanticStatus = report.semanticIssue
                    if report.unavailable > 0 {
                        notice = "\(report.unavailable) files could not be read in \(source.url.lastPathComponent)."
                    }
                    count = try await search.fileCount()
                    storageBytes = try await search.storageBytes()
                } catch is CancellationError {
                    return
                } catch { notice = error.localizedDescription }
            }
            if sampleQueryPending {
                sampleQueryPending = false
                if query.isEmpty { query = "thermocouple" }
                else { submitSearch() }
            } else if relatedTo == nil { submitSearch() }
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
        guard !hits.isEmpty else { return }
        let current = hits.firstIndex(where: { $0.id == selected }) ?? 0
        select(hits[min(max(0, current + amount), hits.count - 1)])
    }

    func openSelected(reveal: Bool = false) {
        guard let hit = selectedHit, let search else { return }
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

    private func reload() async {
        guard let search else { return }
        do {
            sources = try await search.sources()
            count = try await search.fileCount()
            storageBytes = try await search.storageBytes()
            watcher = FolderWatcher(paths: sources.map(\.path)) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
        } catch { notice = error.localizedDescription }
    }

    private func submitSearch() {
        queryTask?.cancel()
        relatedTo = nil
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = SearchScope(type: fileType, source: sourceFilter, after: timeFilter.since)
        let mode = mode
        queryIssue = nil
        guard let search, !typed.isEmpty || scope.isFiltered else {
            hits = []; selected = nil; previewURL = nil; searching = false
            return
        }
        queryTask = Task {
            do {
                searching = false
                let exact = try await search.keyword(typed, scope: scope)
                try Task.checkCancellation()
                apply(exact)
                guard mode != .keyword, modelInstalled, !typed.isEmpty else { return }
            } catch is CancellationError {
                return
            } catch {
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
                apply(blended)
                searching = false
                semanticStatus = nil
            } catch {
                guard !Task.isCancelled else { return }
                searching = false
                semanticStatus = error.localizedDescription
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
