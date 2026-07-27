import Foundation

struct RolloverReceipt: Codable, Sendable {
    let sourceThreadID: String
    let newThreadID: String
    let handoffPath: String
    let createdAt: Date
    var sourceArchivedAt: Date?
}

enum RolloverPhase: String, Sendable {
    case idle
    case creating = "Creating new session"
    case sending = "Transferring context"
    case checking = "Checking new session"
    case ready = "New session ready"
    case archiving = "Archiving old session"
}

actor RolloverCoordinator {
    private let appServer: CodexAppServer

    init(appServer: CodexAppServer) {
        self.appServer = appServer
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

        await progress(.creating)
        let response = try await appServer.startThread(cwd: source.cwd, model: source.model, ephemeral: false)
        guard let newThreadID = response["thread"]?["id"]?.stringValue else {
            throw LillyError.invalidResponse("new session did not return an identifier")
        }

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
            createdAt: .now,
            sourceArchivedAt: nil
        )
        try save(receipt, nextTo: artifact.markdownURL)
        await progress(.ready)
        return receipt
    }

    func archiveSource(_ receipt: RolloverReceipt, artifact: HandoffArtifact) async throws -> RolloverReceipt {
        _ = try await appServer.readThread(threadID: receipt.newThreadID, includeTurns: false)
        try await appServer.archive(threadID: receipt.sourceThreadID)
        var updated = receipt
        updated.sourceArchivedAt = .now
        try save(updated, nextTo: artifact.markdownURL)
        return updated
    }

    func unarchiveSource(_ receipt: RolloverReceipt, artifact: HandoffArtifact) async throws -> RolloverReceipt {
        try await appServer.unarchive(threadID: receipt.sourceThreadID)
        var updated = receipt
        updated.sourceArchivedAt = nil
        try save(updated, nextTo: artifact.markdownURL)
        return updated
    }

    private func save(_ receipt: RolloverReceipt, nextTo handoffURL: URL) throws {
        let url = handoffURL.deletingLastPathComponent().appendingPathComponent("rollover.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(receipt).write(to: url, options: .atomic)
    }
}
