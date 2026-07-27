import Foundation

struct HandoffArtifact: Sendable {
    let markdown: String
    let markdownURL: URL
    let manifestURL: URL
    let sourceThreadID: String
    let sourceDigest: String
}

enum HandoffPhase: String, Sendable {
    case idle
    case preparing = "Preparing evidence"
    case summarizing = "Compressing context"
    case synthesizing = "Building handoff"
    case verifying = "Verifying against repository"
    case saving = "Saving"
    case ready = "Handoff ready"
}

actor HandoffEngine {
    typealias Progress = @Sendable (_ phase: HandoffPhase, _ current: Int, _ total: Int) async -> Void

    private let appServer: CodexAppServer
    private let redactor = SecretRedactor()
    private let chunkCharacters = 120_000

    init(appServer: CodexAppServer) {
        self.appServer = appServer
    }

    func generate(
        report: SessionScanReport,
        session: CodexSession,
        progress: Progress? = nil
    ) async throws -> HandoffArtifact {
        await progress?(.preparing, 0, 1)
        let units = evidenceUnits(report: report)
        let chunks = chunk(units)
        guard !chunks.isEmpty else { throw LillyError.verification("в сессии не найден смысловой контекст") }

        var summaries: [ChunkSummary] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            await progress?(.summarizing, index + 1, chunks.count)
            let thread = try await appServer.startThread(cwd: session.cwd, model: session.model, ephemeral: true)
            guard let threadID = thread["thread"]?["id"]?.stringValue else {
                throw LillyError.invalidResponse("thread/start не вернул id временной сессии")
            }
            let response = try await appServer.runTurn(
                threadID: threadID,
                text: summaryPrompt(chunk: chunk, index: index, total: chunks.count),
                readOnly: true,
                outputSchema: Self.summarySchema
            )
            guard let data = response.data(using: .utf8),
                  let summary = try? JSONDecoder().decode(ChunkSummary.self, from: data) else {
                throw LillyError.invalidResponse("пакет \(index + 1) не соответствует схеме")
            }
            summaries.append(summary)
        }

        await progress?(.synthesizing, 1, 1)
        let merged = merge(summaries)
        let synthesisThread = try await appServer.startThread(cwd: session.cwd, model: session.model, ephemeral: true)
        guard let synthesisThreadID = synthesisThread["thread"]?["id"]?.stringValue else {
            throw LillyError.invalidResponse("не удалось создать сессию финального синтеза")
        }
        let rawMarkdown = try await appServer.runTurn(
            threadID: synthesisThreadID,
            text: finalPrompt(merged: merged, session: session),
            readOnly: true
        )
        let sanitized = redactor.redact(rawMarkdown).text
        let markdown = normalizeMarkdown(sanitized)
        try verifyStructure(markdown)

        await progress?(.verifying, 1, 1)
        try await verifyAgainstRepository(markdown: markdown, session: session)

        await progress?(.saving, 1, 1)
        let artifact = try save(markdown: markdown, report: report, session: session)
        await progress?(.ready, 1, 1)
        return artifact
    }

    private func evidenceUnits(report: SessionScanReport) -> [String] {
        let messages = report.messages.map { message in
            """
            kind: message
            role: \(message.role)
            source: \(message.source)
            timestamp: \(message.timestamp?.ISO8601Format() ?? "unknown")
            text:
            \(message.text)
            """
        }
        let tools = report.tools.map { tool in
            """
            kind: tool_evidence
            name: \(tool.name)
            source: \(tool.source)
            timestamp: \(tool.timestamp?.ISO8601Format() ?? "unknown")
            command: \(tool.command ?? "not retained")
            cwd: \(tool.workingDirectory ?? "unknown")
            outcome: \(tool.outcome ?? "unknown")
            affected_files: \(tool.affectedFiles.joined(separator: ", "))
            important_lines:
            \(tool.importantLines.map { "- \($0)" }.joined(separator: "\n"))
            """
        }
        return (messages + tools).sorted { sourceNumber($0) < sourceNumber($1) }
    }

    private func chunk(_ units: [String]) -> [String] {
        var result: [String] = []
        var current = ""
        for unit in units {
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

    private func summaryPrompt(chunk: String, index: Int, total: Int) -> String {
        """
        Ты сжимаешь подготовленный фрагмент истории Codex для безопасной передачи работы в новую сессию.
        Это пакет \(index + 1) из \(total). Не вызывай инструменты и не выполняй работу проекта.

        Правила:
        - сохраняй подтверждённые факты, а не ход рассуждений;
        - каждый важный пункт заканчивай ссылкой source: line_N;
        - не объявляй действие выполненным без доказательства;
        - позднее состояние того же объекта заменяет раннее, но последняя нерешённая ошибка остаётся;
        - сохраняй запросы и коррекции пользователя, решения, ограничения, файлы, проверки и блокеры;
        - не восстанавливай скрытые или удалённые секреты;
        - отвечай только JSON по заданной схеме.

        Подготовленные факты:
        \(chunk)
        """
    }

    private func finalPrompt(merged: ChunkSummary, session: CodexSession) -> String {
        """
        Собери итоговый handoff для новой сессии Codex. Не вызывай инструменты и не выполняй задачу.
        Верни только Markdown, не оборачивай его в тройные кавычки.

        Обязательные заголовки в этом порядке:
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

        Требования:
        - это рабочее состояние, а не хронологический пересказ;
        - различай факт, вывод и неподтверждённое предположение;
        - не скрывай противоречия и незакрытые ошибки;
        - сохрани source: line_N у критичных фактов;
        - не включай секреты;
        - не превышай примерно 20 тысяч токенов.

        Исходная сессия: \(session.id)
        Проект: \(session.cwd)
        Модель: \(session.model ?? "unknown")

        Объединённые факты:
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
            exactNextStep: summaries.reversed().compactMap { $0.exactNextStep.nilIfEmpty }.first ?? "Уточнить текущую задачу у пользователя."
        )
    }

    private func verifyAgainstRepository(markdown: String, session: CodexSession) async throws {
        let thread = try await appServer.startThread(cwd: session.cwd, model: session.model, ephemeral: true)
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
            outputSchema: Self.verificationSchema
        )
        guard let data = response.data(using: .utf8),
              let result = try? JSONDecoder().decode(Verification.self, from: data) else {
            throw LillyError.invalidResponse("проверка репозитория вернула невалидный JSON")
        }
        guard result.passed else { throw LillyError.verification(result.issues.joined(separator: "; ")) }
    }

    private func verifyStructure(_ markdown: String) throws {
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
        guard markdown.utf8.count <= 200_000 else {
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

    private func save(markdown: String, report: SessionScanReport, session: CodexSession) throws -> HandoffArtifact {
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
            algorithmVersion: 1
        )
        try JSONEncoder.pretty.encode(manifest).write(to: manifestURL, options: .atomic)
        return .init(
            markdown: markdown,
            markdownURL: markdownURL,
            manifestURL: manifestURL,
            sourceThreadID: session.id,
            sourceDigest: report.fileDigest
        )
    }

    private func sourceNumber(_ unit: String) -> Int {
        guard let range = unit.range(of: #"line_\d+"#, options: .regularExpression) else { return .max }
        return Int(unit[range].dropFirst(5)) ?? .max
    }

    private func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted }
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
