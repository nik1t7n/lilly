import CryptoKit
import Foundation

struct HandoffArtifact: Sendable {
    let markdown: String
    let markdownURL: URL
    let manifestURL: URL
    let sourceThreadID: String
    let sourceDigest: String
    let configurationKey: String?
    let maxTokens: Int?
}

enum HandoffPhase: String, Equatable, Sendable {
    case idle
    case preparing = "Preparing evidence"
    case summarizing = "Compressing context"
    case synthesizing = "Building handoff"
    case verifying = "Verifying against repository"
    case repairing = "Repairing verified discrepancies"
    case saving = "Saving"
    case ready = "Handoff ready"
}

actor HandoffEngine {
    typealias Progress = @Sendable (_ phase: HandoffPhase, _ current: Int, _ total: Int) async -> Void

    private let appServer: CodexAppServer
    private let redactor = SecretRedactor()
    private let chunkCharacters = 120_000
    private let evidenceReducer = EvidenceReducer()

    init(appServer: CodexAppServer) {
        self.appServer = appServer
    }

    func cachedArtifact(
        report: SessionScanReport,
        sessionID: String,
        model: String,
        effort: String,
        maxTokens: Int
    ) throws -> HandoffArtifact? {
        let key = configurationKey(model: model, effort: effort)
        guard let artifact = try restoreArtifact(sessionID: sessionID),
              artifact.sourceDigest == report.fileDigest,
              artifact.configurationKey == key,
              artifact.maxTokens == maxTokens else { return nil }
        return artifact
    }

    func restoreArtifact(sessionID: String) throws -> HandoffArtifact? {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/Handoffs/\(sessionID)", isDirectory: true)
        let markdownURL = root.appendingPathComponent("handoff.md")
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: markdownURL.path),
              FileManager.default.fileExists(atPath: manifestURL.path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(Manifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.sourceThreadID == sessionID else {
            throw LillyError.verification("saved handoff belongs to another session")
        }
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)
        try verifyStructure(markdown)
        return HandoffArtifact(
            markdown: markdown,
            markdownURL: markdownURL,
            manifestURL: manifestURL,
            sourceThreadID: sessionID,
            sourceDigest: manifest.sourceDigest,
            configurationKey: manifest.configurationKey,
            maxTokens: manifest.maxTokens
        )
    }

    func generate(
        report: SessionScanReport,
        session: CodexSession,
        model: String,
        effort: String,
        language: HandoffLanguage = .english,
        maxTokens: Int = 20_000,
        progress: Progress? = nil
    ) async throws -> HandoffArtifact {
        let configurationKey = configurationKey(model: model, effort: effort, language: language)
        if let existing = try cachedArtifact(
            report: report,
            sessionID: session.id,
            model: model,
            effort: effort,
            maxTokens: maxTokens
        ) {
            await progress?(.ready, 1, 1)
            return existing
        }

        await progress?(.preparing, 0, 1)
        let savedState = try loadSummaryState(sessionID: session.id, configurationKey: configurationKey, maxTokens: maxTokens)
        let resumableState = savedState.flatMap {
            $0.scanGeneration == report.scanGeneration && $0.sourcePath == report.sourcePath ? $0 : nil
        }
        let processedRecords = resumableState?.processedRecords ?? 0
        let units = evidenceReducer.reduce(report).filter { $0.sourceLine > processedRecords }
        let chunks = chunk(units)
        guard !chunks.isEmpty || !(resumableState?.summaries.isEmpty ?? true) else {
            throw LillyError.verification("в сессии не найден смысловой контекст")
        }

        var summaries = resumableState?.summaries ?? []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            await progress?(.summarizing, index + 1, chunks.count)
            if let cached = try cachedSummary(chunk: chunk, configurationKey: configurationKey) {
                summaries.append(cached)
                continue
            }
            let thread = try await appServer.startThread(cwd: session.cwd, model: model, ephemeral: true)
            guard let threadID = thread["thread"]?["id"]?.stringValue else {
                throw LillyError.invalidResponse("thread/start не вернул id временной сессии")
            }
            let response = try await appServer.runTurn(
                threadID: threadID,
                text: summaryPrompt(chunk: chunk, language: language),
                readOnly: true,
                outputSchema: Self.summarySchema,
                model: model,
                effort: effort
            )
            guard let data = response.data(using: .utf8),
                  let summary = try? JSONDecoder().decode(ChunkSummary.self, from: data) else {
                throw LillyError.invalidResponse("пакет \(index + 1) не соответствует схеме")
            }
            try saveCachedSummary(summary, chunk: chunk, configurationKey: configurationKey)
            summaries.append(summary)
        }
        await progress?(.synthesizing, 1, 1)
        let merged = merge(summaries)
        try saveSummaryState(
            .init(
                scanGeneration: report.scanGeneration,
                sourcePath: report.sourcePath,
                processedRecords: report.totalRecords,
                summaries: [merged]
            ),
            sessionID: session.id,
            configurationKey: configurationKey,
            maxTokens: maxTokens
        )
        let mergedDigest = try digest(merged)
        var markdown: String
        if let cachedDraft = try cachedDraft(mergedDigest: mergedDigest, configurationKey: configurationKey, maxTokens: maxTokens) {
            markdown = cachedDraft
        } else {
            let synthesisThread = try await appServer.startThread(cwd: session.cwd, model: model, ephemeral: true)
            guard let synthesisThreadID = synthesisThread["thread"]?["id"]?.stringValue else {
                throw LillyError.invalidResponse("не удалось создать сессию финального синтеза")
            }
            let rawMarkdown = try await appServer.runTurn(
                threadID: synthesisThreadID,
                text: finalPrompt(merged: merged, session: session, language: language, maxTokens: maxTokens),
                readOnly: true,
                model: model,
                effort: effort
            )
            markdown = normalizeMarkdown(redactor.redact(rawMarkdown).text)
            try saveDraft(markdown, mergedDigest: mergedDigest, configurationKey: configurationKey, maxTokens: maxTokens)
        }
        try verifyStructure(markdown, maxTokens: maxTokens)

        var verification = Verification(passed: try isVerificationCached(markdown: markdown, session: session, configurationKey: configurationKey), issues: [])
        if !verification.passed {
            for attempt in 0...2 {
                await progress?(.verifying, attempt + 1, 3)
                verification = try await verifyAgainstRepository(markdown: markdown, session: session, model: model, effort: effort)
                guard !verification.passed else { break }
                guard attempt < 2 else { break }
                await progress?(.repairing, attempt + 1, 2)
                markdown = try await repair(
                    markdown: markdown,
                    issues: verification.issues,
                    session: session,
                    model: model,
                    effort: effort
                )
                try verifyStructure(markdown, maxTokens: maxTokens)
            }
        }
        guard verification.passed else {
            throw LillyError.verification(verification.issues.joined(separator: "; "))
        }
        try saveVerification(markdown: markdown, session: session, configurationKey: configurationKey)
        try saveDraft(markdown, mergedDigest: mergedDigest, configurationKey: configurationKey, maxTokens: maxTokens)

        await progress?(.saving, 1, 1)
        let artifact = try save(
            markdown: markdown,
            report: report,
            session: session,
            configurationKey: configurationKey,
            maxTokens: maxTokens
        )
        await progress?(.ready, 1, 1)
        return artifact
    }

    private func chunk(_ units: [EvidenceReducer.Unit]) -> [String] {
        var result: [String] = []
        var current = ""
        for unit in units.map(\.text) {
            if !current.isEmpty, current.count + unit.count > chunkCharacters {
                result.append(current)
                current = ""
            }
            if unit.count > chunkCharacters {
                result.append(String(unit.prefix(chunkCharacters)))
            } else {
                current += current.isEmpty ? unit : "\n\n---\n\n\(unit)"
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func configurationKey(model: String, effort: String, language: HandoffLanguage = .english) -> String {
        "\(model)|\(effort)|\(language.rawValue)|pipeline-3"
    }

    private func summaryPrompt(chunk: String, language: HandoffLanguage) -> String {
        """
        \(language.promptInstruction)

        Rules:
        - Preserve verified facts and decisions rather than raw reasoning steps.
        - Append a reference (source: line_N) to every critical item.
        - Do not declare an action complete without explicit proof.
        - Later state of the same entity replaces earlier state, but unresolved errors remain.
        - Preserve user requests, corrections, constraints, key files, verifications, and blockers.
        - Never restore redacted or deleted secrets.
        - Respond strictly with JSON adhering to the provided schema.

        Prepared Facts:
        \(chunk)
        """
    }

    private func finalPrompt(merged: ChunkSummary, session: CodexSession, language: HandoffLanguage, maxTokens: Int) -> String {
        let headers: String
        if language == .english {
            headers = """
            # Context Handoff
            ## Current Goal
            ## Exact User Requests
            ## Confirmed Decisions and Constraints
            ## What Has Been Done
            ## Current System and Repository State
            ## Important Files and Artifacts
            ## Verification Results
            ## Open Errors and Risks
            ## Open Questions
            ## Exact Next Step
            ## Sources within Original Session
            """
        } else {
            headers = """
            # Передача контекста
            ## Текущая цель
            ## Что именно попросил пользователь
            ## Подтверждённые решения и ограничения
            ## Что уже сделано
            ## Текущее состояние системы и репозитория
            ## Важные файлы и артефакты
            ## Проверки и их результат
            ## Незакрытые ошибки и риски
            ## Открытые вопросы
            ## Точный следующий шаг
            ## Источники внутри исходной сессии
            """
        }

        return """
        \(language.promptInstruction)

        Assemble the final handoff document for a new Codex session. Do not invoke tools or execute project work.
        Return Markdown only. Do not wrap the output in triple backticks.

        Required headers in this exact order:
        \(headers)

        Requirements:
        - This is an active working state, not a chronological recap.
        - Distinguish clearly between facts, findings, and unverified assumptions.
        - Do not hide contradictions or open errors.
        - Preserve source: line_N on critical facts.
        - Do not include secrets.
        - Do not exceed approximately \(maxTokens.formatted()) tokens.

        Source Session: \(session.id)
        Project Path: \(session.cwd)
        Model: \(session.model ?? "unknown")

        Merged Facts:
        \(merged.asPrompt)
        """
    }

    private func merge(_ summaries: [ChunkSummary]) -> ChunkSummary {
        .init(
            goals: unique(summaries.flatMap(\.goals)),
            requirements: unique(summaries.flatMap(\.requirements)),
            decisions: unique(summaries.flatMap(\.decisions)),
            completedWork: unique(summaries.flatMap(\.completedWork)),
            currentState: unique(summaries.flatMap(\.currentState)),
            filesAndArtifacts: unique(summaries.flatMap(\.filesAndArtifacts)),
            validations: unique(summaries.flatMap(\.validations)),
            unresolvedProblems: unique(summaries.flatMap(\.unresolvedProblems)),
            risks: unique(summaries.flatMap(\.risks)),
            openQuestions: unique(summaries.flatMap(\.openQuestions)),
            exactNextStep: String(
                (summaries.reversed().compactMap { $0.exactNextStep.nilIfEmpty }.first
                    ?? "Уточнить текущую задачу у пользователя.").prefix(4_000)
            )
        )
    }

    private func verifyAgainstRepository(
        markdown: String,
        session: CodexSession,
        model: String,
        effort: String
    ) async throws -> Verification {
        let thread = try await appServer.startThread(cwd: session.cwd, model: model, ephemeral: true)
        guard let threadID = thread["thread"]?["id"]?.stringValue else {
            throw LillyError.invalidResponse("не удалось создать проверочную сессию")
        }
        let response = try await appServer.runTurn(
            threadID: threadID,
            text: """
            Проверь handoff против текущего состояния репозитория в \(session.cwd).
            Можно только читать файлы и Git. Ничего не изменяй. Проверяй лишь утверждения о текущих файлах, ветке, коммитах, выполненных проверках и следующем шаге.
            Мелкие стилистические замечания не являются ошибкой. `passed=false` только если handoff содержит существенное ложное утверждение или теряет критичный блокер.

            HANDOFF:
            \(markdown)
            """,
            readOnly: true,
            outputSchema: Self.verificationSchema,
            model: model,
            effort: effort
        )
        guard let data = response.data(using: .utf8),
              let result = try? JSONDecoder().decode(Verification.self, from: data) else {
            throw LillyError.invalidResponse("проверка репозитория вернула невалидный JSON")
        }
        return result
    }

    private func repair(
        markdown: String,
        issues: [String],
        session: CodexSession,
        model: String,
        effort: String
    ) async throws -> String {
        let thread = try await appServer.startThread(cwd: session.cwd, model: model, ephemeral: true)
        guard let threadID = thread["thread"]?["id"]?.stringValue else {
            throw LillyError.invalidResponse("не удалось создать сессию исправления handoff")
        }
        let response = try await appServer.runTurn(
            threadID: threadID,
            text: """
            Исправь handoff по результатам независимой проверки. Можно читать репозиторий в \(session.cwd), но ничего не изменяй.
            Каждое расхождение ниже — обязательный критерий приёмки, а не совет по стилю. Перечитай названные проверкой файлы и Git.
            Явно внеси подтверждённое текущее состояние в подходящий раздел. Если расхождение касается продолжения работы, полностью замени «Точный следующий шаг» на фактически выполнимое действие со всеми указанными предусловиями.
            Сохрани обязательные заголовки, остальные подтверждённые факты и source: line_N. Не выдумывай source для сведений, прочитанных напрямую из репозитория; помечай их как repository verification.
            Верни только исправленный Markdown без тройных кавычек.

            РАСХОЖДЕНИЯ:
            \(issues.map { "- \($0)" }.joined(separator: "\n"))

            HANDOFF:
            \(markdown)
            """,
            readOnly: true,
            model: model,
            effort: effort
        )
        return normalizeMarkdown(redactor.redact(response).text)
    }

    private func cachedSummary(chunk: String, configurationKey: String) throws -> ChunkSummary? {
        let url = summaryCacheURL(chunk: chunk, configurationKey: configurationKey)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ChunkSummary.self, from: Data(contentsOf: url))
    }

    private func cachedDraft(mergedDigest: String, configurationKey: String, maxTokens: Int) throws -> String? {
        let url = draftCacheURL(mergedDigest: mergedDigest, configurationKey: configurationKey, maxTokens: maxTokens)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func saveDraft(_ markdown: String, mergedDigest: String, configurationKey: String, maxTokens: Int) throws {
        let url = draftCacheURL(mergedDigest: mergedDigest, configurationKey: configurationKey, maxTokens: maxTokens)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try markdown.write(to: url, atomically: true, encoding: .utf8)
    }

    private func draftCacheURL(mergedDigest: String, configurationKey: String, maxTokens: Int) -> URL {
        summaryCacheRoot(configurationKey: configurationKey)
            .appendingPathComponent("drafts", isDirectory: true)
            .appendingPathComponent("\(mergedDigest)-\(maxTokens).md")
    }

    private func saveCachedSummary(_ summary: ChunkSummary, chunk: String, configurationKey: String) throws {
        let url = summaryCacheURL(chunk: chunk, configurationKey: configurationKey)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(summary).write(to: url, options: .atomic)
    }

    private func summaryCacheURL(chunk: String, configurationKey: String) -> URL {
        summaryCacheRoot(configurationKey: configurationKey)
            .appendingPathComponent("chunks", isDirectory: true)
            .appendingPathComponent("\(SHA256.hash(data: Data(chunk.utf8)).hex).json")
    }

    private func summaryCacheRoot(configurationKey: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/Summaries/v\(EvidenceReducer.version)/\(safePath(configurationKey))", isDirectory: true)
    }

    private func loadSummaryState(sessionID: String, configurationKey: String, maxTokens: Int) throws -> SummaryState? {
        let url = summaryStateURL(sessionID: sessionID, configurationKey: configurationKey, maxTokens: maxTokens)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(SummaryState.self, from: Data(contentsOf: url))
    }

    private func saveSummaryState(_ state: SummaryState, sessionID: String, configurationKey: String, maxTokens: Int) throws {
        let url = summaryStateURL(sessionID: sessionID, configurationKey: configurationKey, maxTokens: maxTokens)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.pretty.encode(state).write(to: url, options: .atomic)
    }

    private func summaryStateURL(sessionID: String, configurationKey: String, maxTokens: Int) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/Handoffs/\(sessionID)", isDirectory: true)
            .appendingPathComponent("summary-state-\(SHA256.hash(data: Data("\(configurationKey)|\(maxTokens)".utf8)).hex).json")
    }

    private func digest(_ summary: ChunkSummary) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(summary)).hex
    }

    private func isVerificationCached(markdown: String, session: CodexSession, configurationKey: String) throws -> Bool {
        guard let revision = try cleanRepositoryRevision(cwd: session.cwd) else { return false }
        return FileManager.default.fileExists(atPath: verificationURL(markdown: markdown, revision: revision, configurationKey: configurationKey).path)
    }

    private func saveVerification(markdown: String, session: CodexSession, configurationKey: String) throws {
        guard let revision = try cleanRepositoryRevision(cwd: session.cwd) else { return }
        let url = verificationURL(markdown: markdown, revision: revision, configurationKey: configurationKey)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url, options: .atomic)
    }

    private func verificationURL(markdown: String, revision: String, configurationKey: String) -> URL {
        let key = SHA256.hash(data: Data("verification-v1\0\(configurationKey)\0\(revision)\0\(markdown)".utf8)).hex
        return summaryCacheRoot(configurationKey: configurationKey)
            .appendingPathComponent("verified", isDirectory: true)
            .appendingPathComponent(key)
    }

    private func cleanRepositoryRevision(cwd: String) throws -> String? {
        guard let status = try git(["status", "--porcelain=v1", "--untracked-files=all"], cwd: cwd),
              status.isEmpty,
              let revision = try git(["rev-parse", "HEAD"], cwd: cwd),
              !revision.isEmpty else { return nil }
        return revision
    }

    private func git(_ arguments: [String], cwd: String) throws -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", cwd] + arguments
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func safePath(_ value: String) -> String {
        value.replacingOccurrences(of: "/", with: "-")
    }

    private func verifyStructure(_ markdown: String, maxTokens: Int = 40_000) throws {
        let headings = [
            "# Передача контекста",
            "## Текущая цель",
            "## Что именно попросил пользователь",
            "## Подтверждённые решения и ограничения",
            "## Что уже сделано",
            "## Текущее состояние системы и репозитория",
            "## Важные файлы и артефакты",
            "## Проверки и их результат",
            "## Незакрытые ошибки и риски",
            "## Открытые вопросы",
            "## Точный следующий шаг",
            "## Источники внутри исходной сессии"
        ]
        var cursor = markdown.startIndex
        for heading in headings {
            guard let range = markdown.range(of: heading, range: cursor..<markdown.endIndex) else {
                throw LillyError.verification("отсутствует раздел «\(heading)»")
            }
            cursor = range.upperBound
        }
        guard markdown.utf8.count <= maxTokens * 5 else {
            throw LillyError.verification("handoff превышает жёсткий лимит")
        }
        guard redactor.redact(markdown).replacements == 0 else {
            throw LillyError.verification("в handoff остались возможные секреты")
        }
    }

    private func normalizeMarkdown(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```markdown\n", with: "")
            .replacingOccurrences(of: "\n```", with: "") + "\n"
    }

    private func save(
        markdown: String,
        report: SessionScanReport,
        session: CodexSession,
        configurationKey: String,
        maxTokens: Int
    ) throws -> HandoffArtifact {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/Handoffs/\(session.id)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let markdownURL = root.appendingPathComponent("handoff.md")
        let manifestURL = root.appendingPathComponent("manifest.json")
        try markdown.write(to: markdownURL, atomically: true, encoding: .utf8)
        let manifest = Manifest(
            sourceThreadID: session.id,
            sourcePath: report.sourcePath,
            sourceSize: report.sourceSize,
            sourceModifiedAt: report.sourceModifiedAt,
            sourceDigest: report.fileDigest,
            createdAt: .now,
            algorithmVersion: EvidenceReducer.version,
            configurationKey: configurationKey,
            maxTokens: maxTokens
        )
        try JSONEncoder.pretty.encode(manifest).write(to: manifestURL, options: .atomic)
        return .init(
            markdown: markdown,
            markdownURL: markdownURL,
            manifestURL: manifestURL,
            sourceThreadID: session.id,
            sourceDigest: report.fileDigest,
            configurationKey: configurationKey,
            maxTokens: maxTokens
        )
    }

    private func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        let latest = values.reversed().compactMap { value -> String? in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return String(trimmed.prefix(1_200))
        }
        .prefix(40)
        return Array(latest.reversed())
    }

    private struct ChunkSummary: Codable, Sendable {
        let goals: [String]
        let requirements: [String]
        let decisions: [String]
        let completedWork: [String]
        let currentState: [String]
        let filesAndArtifacts: [String]
        let validations: [String]
        let unresolvedProblems: [String]
        let risks: [String]
        let openQuestions: [String]
        let exactNextStep: String

        var asPrompt: String {
            [
                section("Цели", goals), section("Требования", requirements),
                section("Решения", decisions), section("Сделано", completedWork),
                section("Текущее состояние", currentState), section("Файлы", filesAndArtifacts),
                section("Проверки", validations), section("Нерешённое", unresolvedProblems),
                section("Риски", risks), section("Вопросы", openQuestions),
                "Точный следующий шаг:\n\(exactNextStep)"
            ].joined(separator: "\n\n")
        }

        private func section(_ title: String, _ values: [String]) -> String {
            "\(title):\n" + values.map { "- \($0)" }.joined(separator: "\n")
        }
    }

    private struct SummaryState: Codable, Sendable {
        let scanGeneration: String
        let sourcePath: String
        let processedRecords: Int
        let summaries: [ChunkSummary]
    }

    private struct Verification: Codable, Sendable {
        let passed: Bool
        let issues: [String]
    }

    private struct Manifest: Codable, Sendable {
        let sourceThreadID: String
        let sourcePath: String
        let sourceSize: Int64
        let sourceModifiedAt: Date
        let sourceDigest: String
        let createdAt: Date
        let algorithmVersion: Int
        let configurationKey: String?
        let maxTokens: Int?
    }

    private static let summarySchema: JSONValue = objectSchema([
        "goals": stringArray,
        "requirements": stringArray,
        "decisions": stringArray,
        "completedWork": stringArray,
        "currentState": stringArray,
        "filesAndArtifacts": stringArray,
        "validations": stringArray,
        "unresolvedProblems": stringArray,
        "risks": stringArray,
        "openQuestions": stringArray,
        "exactNextStep": .object(["type": .string("string")])
    ])

    private static let verificationSchema: JSONValue = objectSchema([
        "passed": .object(["type": .string("boolean")]),
        "issues": stringArray
    ])

    private static let stringArray: JSONValue = .object([
        "type": .string("array"),
        "items": .object(["type": .string("string")])
    ])

    private static func objectSchema(_ properties: [String: JSONValue]) -> JSONValue {
        .object([
            "type": .string("object"),
            "additionalProperties": .bool(false),
            "required": .array(properties.keys.sorted().map(JSONValue.string)),
            "properties": .object(properties)
        ])
    }
}

struct EvidenceReducer: Sendable {
    struct Unit: Sendable {
        let sourceLine: Int
        let text: String
    }

    static let version = 3
    private let userBudget = 240_000
    private let assistantBudget = 120_000
    private let toolBudget = 180_000

    func reduce(_ report: SessionScanReport) -> [Unit] {
        let user = report.messages
            .filter { $0.role == "user" }
            .map { messageCandidate($0, limit: 8_000, baseScore: 30_000) }
        let assistant = report.messages
            .filter { $0.role == "assistant" }
            .map { messageCandidate($0, limit: 5_000, baseScore: 10_000) }

        var latestTools: [String: Candidate] = [:]
        for tool in report.tools {
            let candidate = toolCandidate(tool)
            let key = toolEntityKey(tool)
            if candidate.sourceLine >= (latestTools[key]?.sourceLine ?? -1) {
                latestTools[key] = candidate
            }
        }

        return (
            select(user, budget: userBudget)
            + select(assistant, budget: assistantBudget)
            + select(Array(latestTools.values), budget: toolBudget)
        )
        .sorted { $0.sourceLine < $1.sourceLine }
        .map { Unit(sourceLine: $0.sourceLine, text: $0.text) }
    }

    private func messageCandidate(
        _ message: SessionScanReport.Message,
        limit: Int,
        baseScore: Int
    ) -> Candidate {
        let text = clipped(message.text, limit: limit)
        let sourceLine = lineNumber(message.source)
        let keywords = relevanceScore(text)
        return Candidate(
            sourceLine: sourceLine,
            score: baseScore + keywords + min(sourceLine / 10, 20_000),
            text: """
            kind: message
            role: \(message.role)
            source: \(message.source)
            timestamp: \(message.timestamp?.ISO8601Format() ?? "unknown")
            text:
            \(text)
            """
        )
    }

    private func toolCandidate(_ tool: SessionScanReport.ToolCard) -> Candidate {
        let sourceLine = lineNumber(tool.source)
        let evidence = ([tool.outcome].compactMap { $0 } + tool.importantLines).joined(separator: "\n")
        var score = 5_000 + min(sourceLine / 10, 20_000) + relevanceScore(evidence)
        if !tool.affectedFiles.isEmpty { score += 20_000 }
        let lower = evidence.lowercased()
        if lower.contains("error") || lower.contains("failed") || lower.contains("fatal") { score += 25_000 }
        if lower.contains("passed") || lower.contains("build complete") || lower.contains("exit code: 0") { score += 12_000 }

        return Candidate(
            sourceLine: sourceLine,
            score: score,
            text: """
            kind: tool_evidence
            name: \(tool.name)
            source: \(tool.source)
            timestamp: \(tool.timestamp?.ISO8601Format() ?? "unknown")
            command: \(clipped(tool.command ?? "not retained", limit: 1_200))
            cwd: \(tool.workingDirectory ?? "unknown")
            outcome: \(clipped(tool.outcome ?? "unknown", limit: 1_000))
            affected_files: \(tool.affectedFiles.prefix(20).joined(separator: ", "))
            important_lines:
            \(clipped(tool.importantLines.prefix(16).map { "- \($0)" }.joined(separator: "\n"), limit: 2_400))
            """
        )
    }

    private func select(_ candidates: [Candidate], budget: Int) -> [Candidate] {
        var remaining = budget
        var selected: [Candidate] = []
        for candidate in candidates.sorted(by: {
            $0.score == $1.score ? $0.sourceLine > $1.sourceLine : $0.score > $1.score
        }) {
            guard remaining > 500 else { break }
            if candidate.text.count <= remaining {
                selected.append(candidate)
                remaining -= candidate.text.count
            } else {
                selected.append(.init(
                    sourceLine: candidate.sourceLine,
                    score: candidate.score,
                    text: clipped(candidate.text, limit: remaining)
                ))
                remaining = 0
            }
        }
        return selected
    }

    private func toolEntityKey(_ tool: SessionScanReport.ToolCard) -> String {
        if let file = tool.affectedFiles.first {
            return "file:\(file.lowercased())"
        }
        let command = (tool.command ?? "")
            .split(separator: "\n", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        let normalized = command
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .lowercased()
        return "\(tool.name.lowercased())|\(tool.workingDirectory ?? "")|\(normalized.prefix(180))"
    }

    private func relevanceScore(_ text: String) -> Int {
        let lower = text.lowercased()
        let terms = [
            "решен", "decision", "требован", "requirement", "огранич", "constraint",
            "готов", "done", "implemented", "провер", "test", "passed", "failed",
            "ошиб", "error", "risk", "риск", "block", "следующ", "next step",
            "commit", "branch", "deploy", "production", "current state", "текущее состояние"
        ]
        return terms.reduce(0) { $0 + (lower.contains($1) ? 2_000 : 0) }
    }

    private func clipped(_ text: String, limit: Int) -> String {
        guard limit > 0, text.count > limit else { return text }
        let headCount = max(Int(Double(limit) * 0.7) - 40, 0)
        let tailCount = max(limit - headCount - 40, 0)
        return "\(text.prefix(headCount))\n[…deterministically omitted…]\n\(text.suffix(tailCount))"
    }

    private func lineNumber(_ source: String) -> Int {
        Int(source.drop(while: { !$0.isNumber })) ?? 0
    }

    private struct Candidate: Sendable {
        let sourceLine: Int
        let score: Int
        let text: String
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
