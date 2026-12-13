import Foundation
import SQLite3

final class Database {
    enum Value {
        case text(String), integer(Int64), real(Double), blob(Data), null
    }

    private var connection: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
                == SQLITE_OK else {
            let error = failure
            sqlite3_close(connection)
            throw error
        }
        do {
            guard chmod(url.path, 0o600) == 0 else {
                throw CocoaError(.fileWriteNoPermission)
            }
            sqlite3_busy_timeout(connection, 5000)
            try execute("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;")
            try transaction {
                let version = try rows("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first ?? 0
                switch version {
                case 0:
                    try execute("""
                        CREATE TABLE sources (path TEXT PRIMARY KEY, bookmark BLOB);
                        CREATE TABLE files (
                            id INTEGER PRIMARY KEY,
                            source TEXT NOT NULL REFERENCES sources(path) ON DELETE CASCADE,
                            path TEXT NOT NULL UNIQUE,
                            fingerprint TEXT NOT NULL,
                            extension TEXT NOT NULL,
                            modified REAL NOT NULL
                        );
                        CREATE INDEX files_source ON files(source);
                        CREATE TABLE chunks (
                            id INTEGER PRIMARY KEY,
                            file INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                            page INTEGER,
                            text TEXT NOT NULL
                        );
                        CREATE INDEX chunks_file ON chunks(file);
                        CREATE VIRTUAL TABLE keyword USING fts5(name, text, tokenize='unicode61');
                        INSERT INTO keyword(keyword, rank) VALUES('secure-delete', 1);
                        CREATE TRIGGER chunk_delete AFTER DELETE ON chunks BEGIN
                            DELETE FROM keyword WHERE rowid = old.id;
                        END;
                        CREATE TABLE vectors (
                            chunk INTEGER NOT NULL REFERENCES chunks(id) ON DELETE CASCADE,
                            space TEXT NOT NULL,
                            data BLOB NOT NULL,
                            PRIMARY KEY (chunk, space)
                        );
                        CREATE INDEX vectors_space ON vectors(space);
                        PRAGMA user_version=2;
                        """)
                case 1:
                    try execute("""
                        ALTER TABLE files ADD COLUMN extension TEXT NOT NULL DEFAULT '';
                        ALTER TABLE files ADD COLUMN modified REAL NOT NULL DEFAULT 0;
                        UPDATE files SET modified=CAST(substr(fingerprint, instr(fingerprint, ':') + 1) AS REAL);
                        """)
                    let existing = try rows("SELECT id, path FROM files") {
                        (sqlite3_column_int64($0, 0), Self.string($0, 1))
                    }
                    for (id, path) in existing {
                        let suffix = URL(filePath: path).pathExtension.lowercased()
                        try run("UPDATE files SET extension=? WHERE id=?", [.text(suffix), .integer(id)])
                    }
                    try execute("PRAGMA user_version=2;")
                case 2: break
                default: throw SearchFailure("This index was created by a newer version of LocalLens.")
                }
            }
        } catch {
            sqlite3_close(connection)
            throw error
        }
    }

    deinit { sqlite3_close(connection) }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw failure }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        _ = try rows(sql, values) { _ in true }
    }

    func rows<T>(_ sql: String, _ values: [Value] = [], transform: (OpaquePointer) -> T) throws -> [T] {
        var result: [T] = []
        try forEach(sql, values) { result.append(transform($0)) }
        return result
    }

    func forEach(_ sql: String, _ values: [Value], visit: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw failure
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .text(let string):
                status = string.withCString { sqlite3_bind_text(statement, index, $0, Int32(string.utf8.count), Self.transient) }
            case .integer(let integer):
                status = sqlite3_bind_int64(statement, index, integer)
            case .real(let number):
                status = sqlite3_bind_double(statement, index, number)
            case .blob(let data):
                status = data.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), Self.transient)
                }
            case .null: status = sqlite3_bind_null(statement, index)
            }
            guard status == SQLITE_OK else { throw failure }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: visit(statement)
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }

    var lastID: Int64 { sqlite3_last_insert_rowid(connection) }

    private var failure: SearchFailure {
        SearchFailure(String(cString: sqlite3_errmsg(connection)))
    }

    static func string(_ row: OpaquePointer, _ column: Int32) -> String {
        guard let bytes = sqlite3_column_text(row, column) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(row, column))),
                      as: UTF8.self)
    }

    static func data(_ row: OpaquePointer, _ column: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(row, column) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, column)))
    }
}
