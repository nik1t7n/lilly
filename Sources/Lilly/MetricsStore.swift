import CSQLite
import Foundation

actor MetricsStore {
    private let databasePath: String
    private var lastRecordedBytes: [String: Int64] = [:]

    init() {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        databasePath = root.appendingPathComponent("lilly.sqlite").path
    }

    func record(_ sessions: [CodexSession]) throws {
        let database = try open()
        defer { sqlite3_close(database) }
        try execute(database, """
        CREATE TABLE IF NOT EXISTS size_snapshots (
            thread_id TEXT NOT NULL,
            recorded_minute INTEGER NOT NULL,
            bytes INTEGER NOT NULL,
            PRIMARY KEY (thread_id, recorded_minute)
        );
        CREATE INDEX IF NOT EXISTS size_snapshots_thread_time
        ON size_snapshots(thread_id, recorded_minute DESC);
        """)

        let minute = Int64(Date().timeIntervalSince1970) / 60
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "INSERT OR REPLACE INTO size_snapshots(thread_id, recorded_minute, bytes) VALUES(?, ?, ?)",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else { throw error(database) }
        defer { sqlite3_finalize(statement) }

        try execute(database, "BEGIN IMMEDIATE")
        do {
            for session in sessions where !session.archived {
                guard let bytes = session.fileSize, lastRecordedBytes[session.id] != bytes else { continue }
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                sqlite3_bind_text(statement, 1, session.id, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int64(statement, 2, minute)
                sqlite3_bind_int64(statement, 3, bytes)
                guard sqlite3_step(statement) == SQLITE_DONE else { throw error(database) }
                lastRecordedBytes[session.id] = bytes
            }
            try execute(database, "COMMIT")
        } catch {
            try? execute(database, "ROLLBACK")
            throw error
        }
    }

    func history(threadID: String, days: Int = 7) throws -> [SizeSnapshot] {
        let database = try open()
        defer { sqlite3_close(database) }
        let cutoff = Int64(Date().addingTimeInterval(TimeInterval(-days * 86_400)).timeIntervalSince1970) / 60
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "SELECT recorded_minute, bytes FROM size_snapshots WHERE thread_id = ? AND recorded_minute >= ? ORDER BY recorded_minute",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else { throw error(database) }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, threadID, -1, SQLITE_TRANSIENT)
        sqlite3_bind_int64(statement, 2, cutoff)

        var result: [SizeSnapshot] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let minute = sqlite3_column_int64(statement, 0)
            result.append(SizeSnapshot(
                id: minute,
                threadID: threadID,
                recordedAt: Date(timeIntervalSince1970: TimeInterval(minute * 60)),
                bytes: sqlite3_column_int64(statement, 1)
            ))
        }
        return result
    }

    private func open() throws -> OpaquePointer {
        var database: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let database else { throw LillyError.database("could not open lilly.sqlite") }
        sqlite3_busy_timeout(database, 2_000)
        return database
    }

    private func execute(_ database: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw error(database) }
    }

    private func error(_ database: OpaquePointer) -> LillyError {
        LillyError.database(String(cString: sqlite3_errmsg(database)))
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
