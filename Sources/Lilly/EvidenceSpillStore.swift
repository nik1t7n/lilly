import CSQLite
import Foundation

final class EvidenceSpillStore: @unchecked Sendable {
    private let database: OpaquePointer
    private var insertStatement: OpaquePointer?
    private var insertedCount = 0
    let path: String

    init(path existingPath: String? = nil, root customRoot: URL? = nil) throws {
        let root = customRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/Scans", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        path = existingPath ?? root.appendingPathComponent("\(UUID().uuidString).sqlite").path
        var opened: OpaquePointer?
        guard sqlite3_open_v2(path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let opened else { throw LillyError.database("could not create scan spill database") }
        database = opened
        guard sqlite3_exec(database, """
        PRAGMA journal_mode=OFF;
        PRAGMA synchronous=OFF;
        PRAGMA locking_mode=EXCLUSIVE;
        PRAGMA cache_size=-1024;
        PRAGMA mmap_size=0;
        PRAGMA temp_store=FILE;
        CREATE TABLE IF NOT EXISTS evidence (
            kind TEXT NOT NULL,
            score INTEGER NOT NULL,
            source_line INTEGER NOT NULL,
            payload BLOB NOT NULL
        );
        CREATE INDEX IF NOT EXISTS evidence_rank ON evidence(kind, score DESC, source_line DESC);
        CREATE UNIQUE INDEX IF NOT EXISTS evidence_identity ON evidence(kind, source_line);
        BEGIN IMMEDIATE;
        """, nil, nil, nil) == SQLITE_OK else { throw error() }
        guard sqlite3_prepare_v2(
            database,
            "INSERT OR REPLACE INTO evidence(kind, score, source_line, payload) VALUES(?, ?, ?, ?)",
            -1,
            &insertStatement,
            nil
        ) == SQLITE_OK else { throw error() }
    }

    deinit {
        sqlite3_finalize(insertStatement)
        sqlite3_close(database)
    }

    func insert<T: Encodable>(_ value: T, kind: String, score: Int, sourceLine: Int) throws {
        guard let insertStatement else { throw LillyError.database("scan spill statement is unavailable") }
        let data = try JSONEncoder().encode(value)
        sqlite3_reset(insertStatement)
        sqlite3_clear_bindings(insertStatement)
        sqlite3_bind_text(insertStatement, 1, kind, -1, LILLY_SQLITE_TRANSIENT)
        sqlite3_bind_int(insertStatement, 2, Int32(score))
        sqlite3_bind_int64(insertStatement, 3, Int64(sourceLine))
        _ = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(insertStatement, 4, bytes.baseAddress, Int32(bytes.count), LILLY_SQLITE_TRANSIENT)
        }
        guard sqlite3_step(insertStatement) == SQLITE_DONE else { throw error() }
        insertedCount += 1
        if insertedCount.isMultiple(of: 256) {
            guard sqlite3_exec(database, "COMMIT; BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw error() }
            sqlite3_db_release_memory(database)
        }
    }

    func finish() throws {
        guard sqlite3_exec(database, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    func top<T: Decodable>(_ type: T.Type, kind: String, limit: Int) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "SELECT payload FROM evidence WHERE kind = ? ORDER BY score DESC, source_line DESC LIMIT ?",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else { throw error() }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, kind, -1, LILLY_SQLITE_TRANSIENT)
        sqlite3_bind_int(statement, 2, Int32(limit))
        var result: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(statement, 0) else { continue }
            let count = Int(sqlite3_column_bytes(statement, 0))
            let data = Data(bytes: bytes, count: count)
            if let value = try? JSONDecoder().decode(T.self, from: data) { result.append(value) }
        }
        return result
    }

    private func error() -> LillyError {
        LillyError.database(String(cString: sqlite3_errmsg(database)))
    }

}

private let LILLY_SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
