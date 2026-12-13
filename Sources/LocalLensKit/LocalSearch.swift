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

public struct IndexProgress: Sendable {
    public let processed: Int
    public let total: Int
    public let embedding: Bool
}

public struct LibraryCounts: Sendable {
    public let total: Int
    public let documents: Int
    public let pdf: Int
    public let images: Int
    public let audio: Int
    public let video: Int
    public let code: Int
    public let data: Int

    public init(total: Int = 0, documents: Int = 0, pdf: Int = 0, images: Int = 0,
                audio: Int = 0, video: Int = 0, code: Int = 0, data: Int = 0) {
        self.total = total
        self.documents = documents
        self.pdf = pdf
        self.images = images
        self.audio = audio
        self.video = video
        self.code = code
        self.data = data
    }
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
    private let databaseURL: URL
    private static let vectorWidth = 384
    private static let model = "BAAI/bge-small-en-v1.5"
    private static let space = "\(model)@\(LocalLensPaths.revision):384:256:plain-v1"

    public init(database: URL, worker: (any TextEmbedding)? = nil) throws {
        self.database = try Database(url: database)
        self.worker = worker
        databaseURL = database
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

    public func counts() throws -> LibraryCounts {
        let rows = try database.rows("SELECT extension, count(*) FROM files GROUP BY extension") {
            (Database.string($0, 0), Int(sqlite3_column_int64($0, 1)))
        }
        var total = 0, documents = 0, pdf = 0, images = 0, audio = 0, video = 0, code = 0, data = 0
        for (ext, count) in rows {
            total += count
            if ext == "pdf" { pdf += count }
            if ["txt", "md", "markdown", "pdf", "rtf", "doc", "docx"].contains(ext) { documents += count }
            if Documents.imageExtensions.contains(ext) { images += count }
            if Documents.audioExtensions.contains(ext) { audio += count }
            if Documents.videoExtensions.contains(ext) { video += count }
            if Documents.codeExtensions.contains(ext) { code += count }
            if ["csv", "tsv", "json", "yaml", "yml"].contains(ext) { data += count }
        }
        return LibraryCounts(total: total, documents: documents, pdf: pdf, images: images,
                             audio: audio, video: video, code: code, data: data)
    }

    public func recentCount(days: Int = 7) throws -> Int {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .distantPast
        return try database.rows("SELECT count(*) FROM files WHERE modified >= ?",
                                 [.real(since.timeIntervalSinceReferenceDate)]) {
            Int(sqlite3_column_int64($0, 0))
        }.first ?? 0
    }

    public func transcript(for hit: SearchHit) throws -> [MediaCue] {
        try withSelectedSource(for: hit) { root in
            let descriptor = try Documents.openFile(hit.url, root: root)
            Darwin.close(descriptor)
            return Documents.mediaCues(for: hit.url, root: root)
        }
    }

    public func answer(_ question: String, in hit: SearchHit, useSemanticRanking: Bool = false) async throws -> [DocumentPassage] {
        _ = try verifiedURL(for: hit)
        guard hit.url.pathExtension.lowercased() == "pdf" else { return [] }
        let question = String(question.prefix(500))
        let terms = DocumentInsights.terms(question)
        guard !terms.isEmpty else { return [] }
        let entries = try database.rows("""
            SELECT chunks.page, chunks.text, vectors.data
            FROM files JOIN chunks ON chunks.file = files.id
            LEFT JOIN vectors ON vectors.chunk = chunks.id AND vectors.space = ?
            WHERE files.path = ? AND files.source = ? AND chunks.page IS NOT NULL
            ORDER BY chunks.page, chunks.id LIMIT 1200
            """, [.text(Self.space), .text(hit.path), .text(hit.source)]) {
                (Int(sqlite3_column_int($0, 0)), Database.string($0, 1), Database.data($0, 2))
            }
        let queryVector: [Float]?
        if useSemanticRanking, let worker, entries.contains(where: { $0.2 != nil }),
           let reply = try? await worker.embed([question], input: .query) {
            queryVector = try? Self.vectors(from: reply, count: 1).first
        } else {
            queryVector = nil
        }
        try Task.checkCancellation()

        var ranked: [(passage: DocumentPassage, score: Double)] = []
        for (page, text, vector) in entries {
            try Task.checkCancellation()
            var semanticScore: Double = 0
            if let queryVector, let vector, vector.count == Self.vectorWidth * MemoryLayout<Float>.stride {
                semanticScore = vector.withUnsafeBytes { bytes in
                    let score = queryVector.indices.reduce(Float(0)) { result, index in
                        result + queryVector[index] * bytes.loadUnaligned(fromByteOffset: index * MemoryLayout<Float>.stride,
                                                                         as: Float.self)
                    }
                    return score.isFinite ? max(0, Double(score)) : 0
                }
            }
            for excerpt in DocumentInsights.excerpts(from: text) {
                let words = DocumentInsights.terms(excerpt)
                let overlap = words.intersection(terms).count
                guard overlap > 0 else { continue }
                let coverage = Double(overlap) / Double(terms.count)
                guard coverage >= 0.25 || overlap >= 2 else { continue }
                ranked.append((DocumentPassage(page: page, text: excerpt), coverage + semanticScore * 0.35))
            }
        }
        // Check access again after yielding to the inference worker.
        _ = try verifiedURL(for: hit)
        let ordered = ranked.sorted {
            $0.score == $1.score ? $0.passage.page < $1.passage.page : $0.score > $1.score
        }
        guard let best = ordered.first else { return [] }
        var seen: Set<String> = []
        return Array(ordered.filter { entry in
            entry.score >= best.score * 0.7 && seen.insert(entry.passage.text).inserted
        }.prefix(3).map(\.passage))
    }

    public func storageBytes() throws -> Int64 {
        let size = try databaseURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let wal = URL(filePath: databaseURL.path + "-wal")
        let walSize = (try? wal.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Int64(size) + Int64(walSize)
    }

    public func clearEmbeddings() throws {
        try database.run("DELETE FROM vectors")
        try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    public func related(toPath path: String, page: Int? = nil, limit: Int = 12) throws -> [SearchHit] {
        guard limit > 0 else { return [] }
        let path = try Documents.canonicalPath(URL(filePath: path))
        let entries = try database.rows("""
            SELECT vectors.data FROM vectors
            JOIN chunks ON chunks.id=vectors.chunk JOIN files ON files.id=chunks.file
            WHERE vectors.space = ? AND files.path = ?
            ORDER BY (chunks.page IS ?) DESC, chunks.id
            LIMIT 4
            """, [.text(Self.space), .text(path), page.map { .integer(Int64($0)) } ?? .null]) {
                Database.data($0, 0)
            }.compactMap { $0 }
        var centroid = [Float](repeating: 0, count: Self.vectorWidth)
        for vector in entries where vector.count == Self.vectorWidth * MemoryLayout<Float>.stride {
            for index in centroid.indices {
                centroid[index] += vector.withUnsafeBytes {
                    $0.loadUnaligned(fromByteOffset: index * MemoryLayout<Float>.stride, as: Float.self)
                }
            }
        }
        let scale = sqrt(centroid.reduce(0) { $0 + $1 * $1 })
        guard scale.isFinite, scale > 0 else { return [] }
        var excluded = QueryPredicate()
        excluded.add("files.path <> ?", [.text(path)])
        return try semantic(centroid.map { $0 / scale }, limit: min(limit, 100), scope: excluded)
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

    public func index(_ source: Source, semantic: Bool = true, parallelFiles: Int = 1,
                      progress: (@Sendable (IndexProgress) -> Void)? = nil) async throws -> IndexReport {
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
        let pending = candidates.filter { known[$0.url.path] != $0.fingerprint }
        progress?(IndexProgress(processed: 0, total: pending.count, embedding: false))
        var updated = 0
        var unavailable = 0
        try database.transaction {
            for (path, _) in indexed where !paths.contains(path) {
                try database.run("DELETE FROM files WHERE path=? AND source=?", [.text(path), .text(source.path)])
            }
        }
        let parallelism = min(max(1, parallelFiles), 6, ProcessInfo.processInfo.activeProcessorCount)
        var processed = 0
        for offset in stride(from: 0, to: pending.count, by: parallelism) {
            try Task.checkCancellation()
            let batch = pending[offset..<min(offset + parallelism, pending.count)]
            let extracted = await withTaskGroup(of: (DocumentCandidate, [DocumentChunk]?).self) { group in
                for candidate in batch {
                    group.addTask(priority: .utility) {
                        (candidate, try? Documents.read(candidate, root: root))
                    }
                }
                var results: [(DocumentCandidate, [DocumentChunk]?)] = []
                for await result in group { results.append(result) }
                return results.sorted { $0.0.url.path < $1.0.url.path }
            }
            try Task.checkCancellation()
            for (candidate, chunks) in extracted {
                if let chunks {
                    try replace(candidate, source: source, chunks: chunks)
                    updated += 1
                } else {
                    unavailable += 1
                }
                processed += 1
                if processed == 1 || processed == pending.count || processed.isMultiple(of: 12) {
                    progress?(IndexProgress(processed: processed, total: pending.count, embedding: false))
                }
            }
        }
        if semantic {
            progress?(IndexProgress(processed: pending.count, total: pending.count, embedding: true))
        }
        let issue = semantic ? try await indexVectors(source) : nil
        return IndexReport(files: candidates.count, updated: updated, unavailable: unavailable, semanticIssue: issue)
    }

    public func keyword(_ query: String, limit: Int = 30, scope: SearchScope = SearchScope()) throws -> [SearchHit] {
        try keyword(ParsedSearch(query, scope: scope), limit: limit)
    }

    private func keyword(_ query: ParsedSearch, limit: Int) throws -> [SearchHit] {
        guard limit > 0 else { return [] }
        if query.lexical.isEmpty {
            guard query.hasFilters else { return [] }
            return try database.rows("""
                SELECT files.path, files.source, NULL, '' FROM files
                WHERE \(query.scope.sql)
                ORDER BY files.modified DESC, files.path LIMIT ?
                """, query.scope.values + [.integer(Int64(min(limit, 100)))]) {
                    Self.hit($0, match: "File")
                }
        }
        let hits = try database.rows("""
            SELECT files.path, files.source, chunks.page, snippet(keyword, 1, '', '', '…', 23)
            FROM keyword JOIN chunks ON chunks.id=keyword.rowid JOIN files ON files.id=chunks.file
            WHERE keyword MATCH ? AND \(query.scope.sql)
            ORDER BY bm25(keyword, 4, 1), files.path, coalesce(chunks.page, 0)
            LIMIT ?
            """, [.text(query.lexical)] + query.scope.values + [.integer(Int64(min(limit, 100) * 12))]) {
                Self.hit($0, match: "Keyword", markImageText: true)
            }
        var seen: Set<String> = []
        return Array(hits.filter { seen.insert($0.id).inserted }.prefix(min(limit, 100)))
    }

    public func search(_ query: String, limit: Int = 30, semanticOnly: Bool = false,
                       scope: SearchScope = SearchScope()) async throws -> [SearchHit] {
        let parsed = try ParsedSearch(query, scope: scope)
        guard !parsed.text.isEmpty, limit > 0 else { return try keyword(parsed, limit: limit) }
        guard let worker else { throw SearchFailure("Semantic search is unavailable.") }
        let result = try await worker.embed([parsed.text], input: .query)
        let vector = try Self.vectors(from: result, count: 1)[0]
        let meanings = try semantic(vector, limit: min(limit, 100), scope: parsed.scope)
        if semanticOnly { return meanings }
        let lexical = try keyword(parsed, limit: limit)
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
        try withSelectedSource(for: hit) { root in
            let file = try Documents.openFile(hit.url, root: root)
            Darwin.close(file)
            return hit.url
        }
    }

    public func previewData(for hit: SearchHit) async throws -> Data {
        let source = Source(path: hit.source)
        let root = try openedSource(source)
        let read = Task.detached(priority: .utility) {
            let accessed = root.startAccessingSecurityScopedResource()
            defer { if accessed { root.stopAccessingSecurityScopedResource() } }
            return try Documents.readData(hit.url, root: root)
        }
        let data = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
        try Task.checkCancellation()
        _ = try openedSource(source)
        return data
    }

    private func withSelectedSource<T>(for hit: SearchHit, operation: (URL) throws -> T) throws -> T {
        let root = try openedSource(Source(path: hit.source))
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }
        return try operation(root)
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
            try database.run("INSERT INTO files(source, path, fingerprint, extension, modified) VALUES (?, ?, ?, ?, ?)",
                             [.text(source.path), .text(candidate.url.path), .text(candidate.fingerprint),
                              .text(candidate.url.pathExtension.lowercased()), .real(candidate.modified.timeIntervalSinceReferenceDate)])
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

    private func semantic(_ query: [Float], limit: Int, scope: QueryPredicate) throws -> [SearchHit] {
        var best: [String: (hit: SearchHit, score: Float)] = [:]
        var candidate = [Float](repeating: 0, count: Self.vectorWidth)
        try database.forEach("""
            SELECT files.path, files.source, chunks.page, substr(chunks.text, 1, 240), vectors.data
            FROM vectors JOIN chunks ON chunks.id=vectors.chunk JOIN files ON files.id=chunks.file
            WHERE vectors.space=? AND \(scope.sql) ORDER BY chunks.id
            """, [.text(Self.space)] + scope.values) { row in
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
