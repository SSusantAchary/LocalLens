import AppKit
import Foundation
import LocalLensKit
import MLXOneWorkerClient
import Observation

@Observable @MainActor
final class AppState {
    private let search: LocalSearch?
    private let setup: ModelSetup
    private var queryTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var installTask: Task<Void, Never>?
    private var watcher: FolderWatcher?
    private var refreshNeeded = false

    var sources: [Source] = []
    var query = "" { didSet { submitSearch() } }
    var hits: [SearchHit] = []
    var selected: SearchHit.ID?
    var previewURL: URL?
    var count = 0
    var notice: String?
    var semanticStatus: String?
    var indexing = false
    var searching = false
    var installing = false
    var modelInstalled: Bool
    var shortcut = SearchShortcut(rawValue: UserDefaults.standard.string(forKey: "searchShortcut") ?? "")
        ?? .controlOption
    var modelBytes: Int64? { try? setup.manifest().totalBytes }

    init() {
        let config = WorkerConfiguration.bundled(model: LocalLensPaths.checkpoint)
        setup = ModelSetup(configuration: config.manifest, checkpoint: config.model)
        modelInstalled = FileManager.default.fileExists(atPath: config.model.appending(path: "model.safetensors").path)
        do {
            search = try LocalSearch(database: LocalLensPaths.database, worker: WorkerClient(configuration: config))
        } catch {
            search = nil
            notice = error.localizedDescription
        }
    }

    var selectedHit: SearchHit? { hits.first(where: { $0.id == selected }) }

    func start() async {
        await reload()
        refresh()
    }

    func chooseFolder() {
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
                refresh()
            } catch { notice = error.localizedDescription }
        }
    }

    func remove(_ source: Source) {
        guard let search else { return }
        scanTask?.cancel()
        Task {
            do {
                try await search.removeSource(source)
                await reload()
                submitSearch()
                refresh()
            } catch { notice = error.localizedDescription }
        }
    }

    func refresh() {
        guard let search, !sources.isEmpty else { return }
        guard scanTask == nil else { refreshNeeded = true; return }
        let selectedSources = sources
        indexing = true
        scanTask = Task {
            defer {
                indexing = false
                scanTask = nil
                if refreshNeeded { refreshNeeded = false; refresh() }
            }
            for source in selectedSources {
                guard !Task.isCancelled else { return }
                do {
                    let report = try await search.index(source, semantic: modelInstalled)
                    semanticStatus = report.semanticIssue
                    if report.unavailable > 0 {
                        notice = "\(report.unavailable) files could not be read in \(source.url.lastPathComponent)."
                    }
                    count = try await search.fileCount()
                } catch is CancellationError {
                    return
                } catch { notice = error.localizedDescription }
            }
            submitSearch()
        }
    }

    func installModel() {
        guard installTask == nil else { return }
        installing = true
        installTask = Task {
            defer { installing = false; installTask = nil }
            do {
                try await setup.install()
                modelInstalled = true
                semanticStatus = nil
                refresh()
            } catch is CancellationError {
                return
            } catch { notice = error.localizedDescription }
        }
    }

    func cancelInstallation() { installTask?.cancel() }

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

    func copyPath() {
        if let previewURL {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(previewURL.path, forType: .string)
        }
    }

    private func reload() async {
        guard let search else { return }
        do {
            sources = try await search.sources()
            count = try await search.fileCount()
            watcher = FolderWatcher(paths: sources.map(\.path)) { [weak self] in
                Task { @MainActor in self?.refresh() }
            }
        } catch { notice = error.localizedDescription }
    }

    private func submitSearch() {
        queryTask?.cancel()
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let search, !typed.isEmpty else {
            hits = []; selected = nil; previewURL = nil; searching = false
            return
        }
        queryTask = Task {
            do {
                searching = false
                let exact = try await search.keyword(typed)
                try Task.checkCancellation()
                apply(exact)
                guard modelInstalled else { return }
                searching = true
                try await Task.sleep(for: .milliseconds(250))
                let blended = try await search.search(typed)
                try Task.checkCancellation()
                apply(blended)
                searching = false
                semanticStatus = nil
            } catch is CancellationError {
                return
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
