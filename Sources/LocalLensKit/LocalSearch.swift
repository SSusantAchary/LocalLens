import Accelerate
import Darwin
import Foundation
import MLXOneWorkerClient
import SQLite3

public struct SearchFailure: LocalizedError, Sendable {
    private let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Source: Identifiable, Codable, Sendable {
    public let path: String
    public var id: String { path }
    public var url: URL { URL(filePath: path, directoryHint: .isDirectory) }
}

public struct SearchHit: Identifiable, Codable, Sendable {
    public let path: String
    public let source: String
    public let page: Int?
    public let excerpt: String
    public let match: String
    public var id: String { path }
    public var url: URL { URL(filePath: path) }
    public var name: String { url.lastPathComponent }
    public var isImage: Bool { Documents.imageExtensions.contains(url.pathExtension.lowercased()) }
}

public struct IndexReport: Codable, Sendable {
    public let files: Int
    public let updated: Int
    public let unavailable: Int
    public let semanticIssue: String?
}

public enum LocalLensPaths {
    public static let revision = "5c38ec7c405ec4b44b94cc5a9bb96e735b38267a"
    public static var support: URL {
        ProcessInfo.processInfo.environment["LOCALLENS_DATA"].map { URL(filePath: $0) }
        ?? URL.applicationSupportDirectory.appending(path: "LocalLens", directoryHint: .isDirectory)
    }
    public static var database: URL { support.appending(path: "index/index.sqlite") }
    public static var checkpoint: URL {
        ProcessInfo.processInfo.environment["LOCALLENS_MODEL"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        ?? support.appending(path: "models/\(revision)", directoryHint: .isDirectory)
    }
}

public actor LocalSearch {
    private let database: Database
    private let worker: (any TextEmbedding)?
    private let lockURL: URL
    private static let vectorWidth = 384
    private static let model = "BAAI/bge-small-en-v1.5"
    private static let space = "\(model)@\(LocalLensPaths.revision):384:256:plain-v1"

    public init(database: URL, worker: (any TextEmbedding)? = nil) throws {
        self.database = try Database(url: database)
        self.worker = worker
        lockURL = database.appendingPathExtension("index-lock")
    }

    public func sources() throws -> [Source] {
        try database.rows("SELECT path FROM sources ORDER BY path") { Source(path: Database.string($0, 0)) }
    }

    public func addSource(_ url: URL) throws -> Source {
        let root = try Documents.canonicalDirectory(url)
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard values.isDirectory == true, values.isPackage != true, root.path != "/" else {
            throw SearchFailure("Choose an accessible folder.")
        }
        let bookmark = try? root.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                              includingResourceValuesForKeys: nil, relativeTo: nil)
        try database.transaction {
            guard try sources().allSatisfy({ source in
                root.path == source.path || (!root.path.hasPrefix(source.path + "/") && !source.path.hasPrefix(root.path + "/"))
            }) else { throw SearchFailure("That folder overlaps an existing source.") }
            try database.run("INSERT INTO sources(path, bookmark) VALUES (?, ?) ON CONFLICT(path) DO UPDATE SET bookmark=coalesce(excluded.bookmark, sources.bookmark)",
                             [.text(root.path), bookmark.map(Database.Value.blob) ?? .null])
        }
        return Source(path: root.path)
    }

    public func removeSource(_ source: Source) throws {
        try database.run("DELETE FROM sources WHERE path=?", [.text(source.path)])
        try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    public func fileCount() throws -> Int {
        try database.rows("SELECT count(*) FROM files") { Int(sqlite3_column_int64($0, 0)) }.first ?? 0
    }

    public static func handlesChange(at path: String, in roots: [String]) -> Bool {
        for root in roots {
            if path == root { return true }
            let prefix = root + "/"
            guard path.hasPrefix(prefix) else { continue }
            let components = path.dropFirst(prefix.count).split(separator: "/")
            return components.allSatisfy { !$0.hasPrefix(".") && !Documents.excluded.contains(String($0)) }
        }
        return false
    }

    public func index(_ source: Source, semantic: Bool = true) async throws -> IndexReport {
        let lock = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw SearchFailure("The index lock cannot be opened.") }
        defer { Darwin.close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw SearchFailure("An indexing scan is already running.") }
        guard try sources().contains(where: { $0.path == source.path }) else {
            throw SearchFailure("The folder is no longer an indexed source.")
        }
        let root = try openedSource(source)
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }
        let scan = Task.detached(priority: .utility) { try Documents.scan(root) }
        let candidates = try await withTaskCancellationHandler { try await scan.value } onCancel: { scan.cancel() }
        let indexed = try database.rows("SELECT path, fingerprint FROM files WHERE source=?", [.text(source.path)]) {
            (Database.string($0, 0), Database.string($0, 1))
        }
        let known = Dictionary(uniqueKeysWithValues: indexed)
        let paths = Set(candidates.map(\.url.path))
        var updated = 0
        var unavailable = 0
        try database.transaction {
            for (path, _) in indexed where !paths.contains(path) {
                try database.run("DELETE FROM files WHERE path=? AND source=?", [.text(path), .text(source.path)])
            }
        }
        for candidate in candidates where known[candidate.url.path] != candidate.fingerprint {
            try Task.checkCancellation()
            let chunks: [DocumentChunk]
            do {
                let extraction = Task.detached(priority: .utility) { try Documents.read(candidate, root: root) }
                chunks = try await extraction.value
            } catch {
                unavailable += 1
                continue
            }
            try Task.checkCancellation()
            try replace(candidate, source: source, chunks: chunks)
            updated += 1
        }
        let issue = semantic ? try await indexVectors(source) : nil
        return IndexReport(files: candidates.count, updated: updated, unavailable: unavailable, semanticIssue: issue)
    }

    public func keyword(_ query: String, limit: Int = 30) throws -> [SearchHit] {
        let bounded = String(query.prefix(500))
        let terms = bounded.split { !$0.isLetter && !$0.isNumber }.prefix(16)
        guard !terms.isEmpty, limit > 0 else { return [] }
        let expression = terms.enumerated().map { index, term in
            "\"\(term)\"" + (index == terms.count - 1 && term.count >= 2 ? "*" : "")
        }.joined(separator: " AND ")
        let hits = try database.rows("""
            SELECT files.path, files.source, chunks.page, snippet(keyword, 1, '', '', '…', 23)
            FROM keyword JOIN chunks ON chunks.id=keyword.rowid JOIN files ON files.id=chunks.file
            WHERE keyword MATCH ?
            ORDER BY bm25(keyword, 4, 1), files.path, coalesce(chunks.page, 0)
            LIMIT ?
            """, [.text(expression), .integer(Int64(min(limit, 100) * 12))]) {
                Self.hit($0, match: "Keyword", markImageText: true)
            }
        var seen: Set<String> = []
        return Array(hits.filter { seen.insert($0.id).inserted }.prefix(min(limit, 100)))
    }

    public func search(_ query: String, limit: Int = 30, semanticOnly: Bool = false) async throws -> [SearchHit] {
        guard let worker else { throw SearchFailure("Semantic search is unavailable.") }
        let query = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !query.isEmpty, limit > 0 else { return [] }
        let result = try await worker.embed([query], input: .query)
        let vector = try Self.vectors(from: result, count: 1)[0]
        let meanings = try semantic(vector, limit: min(limit, 100))
        if semanticOnly { return meanings }
        let lexical = try keyword(query, limit: limit)
        var ranks: [String: (hit: SearchHit, score: Double)] = [:]
        for (index, hit) in lexical.enumerated() {
            ranks[hit.id] = (hit, 1.15 / Double(index + 21))
        }
        for (index, hit) in meanings.enumerated() {
            let score = 1.0 / Double(index + 21)
            if let existing = ranks[hit.id] {
                let best = existing.hit.page == nil && hit.page != nil ? hit : existing.hit
                ranks[hit.id] = (SearchHit(path: best.path, source: best.source, page: best.page, excerpt: best.excerpt,
                                           match: "Keyword and meaning"), existing.score + score)
            } else {
                ranks[hit.id] = (hit, score)
            }
        }
        return ranks.values.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.hit.path < rhs.hit.path : lhs.score > rhs.score
        }.prefix(min(limit, 100)).map(\.hit)
    }

    public func verifiedURL(for hit: SearchHit) throws -> URL {
        let root = try openedSource(Source(path: hit.source))
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }
        let file = try Documents.openFile(hit.url, root: root)
        Darwin.close(file)
        return hit.url
    }

    private func openedSource(_ source: Source) throws -> URL {
        let records = try database.rows("SELECT bookmark FROM sources WHERE path=?", [.text(source.path)]) {
            Database.data($0, 0)
        }
        guard let entry = records.first else { throw SearchFailure("The folder is no longer an indexed source.") }
        if let bookmark = entry {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale), !stale {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                guard try Documents.canonicalDirectory(url).path == source.path else {
                    throw SearchFailure("Choose this folder again to restore access.")
                }
                // Keep the bookmark URL when it uses the same filesystem spelling.
                if url.path == source.path { return url }
            }
        }
        guard try Documents.canonicalDirectory(source.url).path == source.path else {
            throw SearchFailure("Choose this folder again to restore access.")
        }
        return source.url
    }

    private func replace(_ candidate: DocumentCandidate, source: Source, chunks: [DocumentChunk]) throws {
        try database.transaction {
            try database.run("DELETE FROM files WHERE path=? AND source=?", [.text(candidate.url.path), .text(source.path)])
            try database.run("INSERT INTO files(source, path, fingerprint) VALUES (?, ?, ?)",
                             [.text(source.path), .text(candidate.url.path), .text(candidate.fingerprint)])
            let fileID = database.lastID
            for (index, chunk) in ([DocumentChunk(page: nil, text: "")] + chunks).enumerated() {
                try database.run("INSERT INTO chunks(file, page, text) VALUES (?, ?, ?)",
                                 [.integer(fileID), chunk.page.map { .integer(Int64($0)) } ?? .null, .text(chunk.text)])
                let name = index == 0 ? candidate.url.lastPathComponent : ""
                try database.run("INSERT INTO keyword(rowid, name, text) VALUES (?, ?, ?)",
                                 [.integer(database.lastID), .text(name), .text(chunk.text)])
            }
        }
    }

    private func indexVectors(_ source: Source) async throws -> String? {
        guard let worker else { return "Semantic search is unavailable." }
        while true {
            try Task.checkCancellation()
            let entries = try database.rows("""
                SELECT chunks.id, chunks.text FROM chunks JOIN files ON files.id=chunks.file
                WHERE files.source=? AND chunks.text<>'' AND NOT EXISTS(
                    SELECT 1 FROM vectors WHERE vectors.chunk=chunks.id AND vectors.space=?
                ) ORDER BY chunks.id LIMIT 8
                """, [.text(source.path), .text(Self.space)]) {
                (sqlite3_column_int64($0, 0), Database.string($0, 1))
            }
            if entries.isEmpty { return nil }
            let vectors: [[Float]]
            do {
                let result = try await worker.embed(entries.map(\.1), input: .document)
                vectors = try Self.vectors(from: result, count: entries.count)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return error.localizedDescription
            }
            try database.transaction {
                for (entry, vector) in zip(entries, vectors) {
                    let data = vector.withUnsafeBufferPointer { Data(buffer: $0) }
                    try database.run("""
                        INSERT OR REPLACE INTO vectors(chunk, space, data)
                        SELECT id, ?, ? FROM chunks WHERE id=? AND text=?
                        """, [.text(Self.space), .blob(data), .integer(entry.0), .text(entry.1)])
                }
            }
        }
    }

    private func semantic(_ query: [Float], limit: Int) throws -> [SearchHit] {
        var best: [String: (hit: SearchHit, score: Float)] = [:]
        var candidate = [Float](repeating: 0, count: Self.vectorWidth)
        try database.forEach("""
            SELECT files.path, files.source, chunks.page, substr(chunks.text, 1, 240), vectors.data
            FROM vectors JOIN chunks ON chunks.id=vectors.chunk JOIN files ON files.id=chunks.file
            WHERE vectors.space=? ORDER BY chunks.id
            """, [.text(Self.space)]) { row in
            guard let blob = sqlite3_column_blob(row, 4),
                  sqlite3_column_bytes(row, 4) == Self.vectorWidth * MemoryLayout<Float>.stride else { return }
            candidate.withUnsafeMutableBytes { bytes in
                bytes.copyMemory(from: UnsafeRawBufferPointer(start: blob, count: bytes.count))
            }
            var score: Float = 0
            vDSP_dotpr(query, 1, candidate, 1, &score, vDSP_Length(Self.vectorWidth))
            guard score.isFinite else { return }
            let hit = Self.hit(row, match: "Meaning")
            if let previous = best[hit.path], previous.score >= score { return }
            best[hit.path] = (hit, score)
        }
        return best.values.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.hit.path < rhs.hit.path : lhs.score > rhs.score
        }.prefix(limit).map(\.hit)
    }

    private static func vectors(from result: WorkerResult, count: Int) throws -> [[Float]] {
        guard result.model == model, result.revision == LocalLensPaths.revision, result.dimensions == vectorWidth,
              let vectors = result.vectors, vectors.count == count, vectors.allSatisfy({ vector in
                  vector.count == vectorWidth && vector.allSatisfy(\.isFinite)
                  && abs(vector.reduce(0) { $0 + $1 * $1 } - 1) < 1e-3
              }) else { throw SearchFailure("The worker returned an incompatible embedding.") }
        return vectors
    }

    private static func hit(_ row: OpaquePointer, match: String, markImageText: Bool = false) -> SearchHit {
        let path = Database.string(row, 0)
        let excerpt = Database.string(row, 3)
        let imageText = markImageText && !excerpt.isEmpty
            && Documents.imageExtensions.contains(URL(filePath: path).pathExtension.lowercased())
        return SearchHit(path: path, source: Database.string(row, 1),
                  page: sqlite3_column_type(row, 2) == SQLITE_NULL ? nil : Int(sqlite3_column_int(row, 2)),
                  excerpt: excerpt, match: imageText ? "Image text" : match)
    }
}
