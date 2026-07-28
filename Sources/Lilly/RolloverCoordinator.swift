import Foundation

struct RolloverReceipt: Codable, Sendable {
    let sourceThreadID: String
    let newThreadID: String
    let handoffPath: String
    let createdAt: Date
}

enum RolloverPhase: String, Codable, Equatable, Sendable {
    case idle
    case creating = "Creating new session"
    case sending = "Transferring context"
    case checking = "Checking new session"
    case ready = "New session ready"
}

actor RolloverCoordinator {
    private let appServer: CodexAppServer

    init(appServer: CodexAppServer) {
        self.appServer = appServer
    }

    func restoreReceipt(nextTo handoffURL: URL) throws -> RolloverReceipt? {
        let url = handoffURL.deletingLastPathComponent().appendingPathComponent("rollover.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RolloverReceipt.self, from: Data(contentsOf: url))
    }

    func create(
        source: CodexSession,
        artifact: HandoffArtifact,
        editedMarkdown: String,
        currentTask: String,
        progress: @Sendable (RolloverPhase) async -> Void
    ) async throws -> RolloverReceipt {
        guard artifact.sourceThreadID == source.id else {
            throw LillyError.verification("handoff belongs to another session")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: source.rolloutPath)
        let currentSize = (attributes[.size] as? NSNumber)?.int64Value
        guard currentSize == source.fileSize else { throw LillyError.fileChanged }
        guard !currentTask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LillyError.verification("current task is missing")
        }

        var journal = try restoreJournal(nextTo: artifact.markdownURL)
        if journal?.sourceThreadID != source.id || journal?.sourceDigest != artifact.sourceDigest {
            journal = nil
        }
        var state = journal ?? RolloverJournal(
            sourceThreadID: source.id,
            sourceDigest: artifact.sourceDigest,
            newThreadID: nil,
            phase: .creating,
            updatedAt: .now
        )

        let newThreadID: String
        if let existing = state.newThreadID {
            newThreadID = existing
        } else {
            await progress(.creating)
            let response = try await appServer.startThread(cwd: source.cwd, model: source.model, ephemeral: false)
            guard let created = response["thread"]?["id"]?.stringValue else {
                throw LillyError.invalidResponse("new session did not return an identifier")
            }
            newThreadID = created
            state.newThreadID = created
            state.phase = .sending
            state.updatedAt = .now
            try save(state, nextTo: artifact.markdownURL)
        }

        let existing = try await appServer.readThread(threadID: newThreadID, includeTurns: true)
        if existing["thread"]?["turns"]?.arrayValue?.isEmpty ?? true {
            await progress(.sending)
            _ = try await appServer.runTurn(
                threadID: newThreadID,
                text: """
                Ниже проверенный handoff из предыдущей сессии и точная текущая задача.
                Прими контекст и кратко подтверди готовность продолжить. Сейчас не вызывай инструменты и не изменяй файлы: пользователь откроет новую сессию и отдельно даст команду продолжать.

                ТЕКУЩАЯ ЗАДАЧА:
                \(currentTask)

                HANDOFF:
                \(editedMarkdown)
                """
            )
        }
        state.phase = .checking
        state.updatedAt = .now
        try save(state, nextTo: artifact.markdownURL)

        await progress(.checking)
        let readBack = try await appServer.readThread(threadID: newThreadID, includeTurns: true)
        guard readBack["thread"]?["id"]?.stringValue == newThreadID,
              !(readBack["thread"]?["turns"]?.arrayValue?.isEmpty ?? true) else {
            throw LillyError.verification("new session cannot be read after creation")
        }

        let receipt = RolloverReceipt(
            sourceThreadID: source.id,
            newThreadID: newThreadID,
            handoffPath: artifact.markdownURL.path,
            createdAt: .now
        )
        try save(receipt, nextTo: artifact.markdownURL)
        state.phase = .ready
        state.updatedAt = .now
        try save(state, nextTo: artifact.markdownURL)
        await progress(.ready)
        return receipt
    }

    private func save(_ receipt: RolloverReceipt, nextTo handoffURL: URL) throws {
        let url = handoffURL.deletingLastPathComponent().appendingPathComponent("rollover.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(receipt).write(to: url, options: .atomic)
    }

    private func restoreJournal(nextTo handoffURL: URL) throws -> RolloverJournal? {
        let url = journalURL(nextTo: handoffURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RolloverJournal.self, from: Data(contentsOf: url))
    }

    private func save(_ journal: RolloverJournal, nextTo handoffURL: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(journal).write(to: journalURL(nextTo: handoffURL), options: .atomic)
    }

    private func journalURL(nextTo handoffURL: URL) -> URL {
        handoffURL.deletingLastPathComponent().appendingPathComponent("rollover-state.json")
    }
}

private struct RolloverJournal: Codable, Sendable {
    let sourceThreadID: String
    let sourceDigest: String
    var newThreadID: String?
    var phase: RolloverPhase
    var updatedAt: Date
}
