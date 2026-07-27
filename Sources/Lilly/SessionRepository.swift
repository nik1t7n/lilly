import CSQLite
import Foundation

actor SessionRepository {
    private let fileManager = FileManager.default

    func load(codexHome: String) throws -> [CodexSession] {
        let databasePath = URL(fileURLWithPath: codexHome).appendingPathComponent("state_5.sqlite").path
        var database: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let database else {
            throw LillyError.database("state_5.sqlite is unavailable")
        }
        defer { sqlite3_close(database) }

        let query = """
        SELECT id, rollout_path, created_at, updated_at, cwd, title, preview,
               tokens_used, archived, model, reasoning_effort
        FROM threads
        WHERE preview <> ''
        ORDER BY archived ASC, updated_at DESC
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw LillyError.database(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }

        var sessions: [CodexSession] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let rolloutPath = text(statement, 1)
            let attributes = try? fileManager.attributesOfItem(atPath: rolloutPath)
            let fileSize = (attributes?[.size] as? NSNumber)?.int64Value
            let modifiedAt = attributes?[.modificationDate] as? Date
            sessions.append(CodexSession(
                id: text(statement, 0),
                rolloutPath: rolloutPath,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
                updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3)),
                cwd: text(statement, 4),
                title: text(statement, 5),
                preview: text(statement, 6),
                tokensUsed: sqlite3_column_int64(statement, 7),
                archived: sqlite3_column_int(statement, 8) != 0,
                model: nullableText(statement, 9),
                reasoningEffort: nullableText(statement, 10),
                fileSize: fileSize,
                fileModifiedAt: modifiedAt
            ))
        }
        return sessions
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        guard let value = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: value)
    }

    private func nullableText(_ statement: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : text(statement, column)
    }
}
