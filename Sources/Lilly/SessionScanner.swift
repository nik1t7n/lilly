import CryptoKit
import Foundation

enum SessionPathPolicy {
    static func validatedPath(_ path: String, codexHome: String) throws -> String {
        let candidate = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        guard candidate.pathExtension == "jsonl" else { throw LillyError.unsafeSessionPath }

        let home = URL(fileURLWithPath: codexHome, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let allowedRoots = ["sessions", "archived_sessions"].map {
            home.appendingPathComponent($0, isDirectory: true).path + "/"
        }
        guard allowedRoots.contains(where: { candidate.path.hasPrefix($0) }) else {
            throw LillyError.unsafeSessionPath
        }
        return candidate.path
    }
}

struct SessionScanReport: Sendable {
    struct Category: Identifiable, Hashable, Codable, Sendable {
        var id: String { name }
        let name: String
        var records: Int
        var bytes: Int64
    }

    struct Message: Identifiable, Hashable, Codable, Sendable {
        let id: String
        let timestamp: Date?
        let role: String
        let text: String
        let source: String
    }

    struct ToolCard: Identifiable, Hashable, Codable, Sendable {
        let id: String
        let timestamp: Date?
        let name: String
        let command: String?
        let workingDirectory: String?
        let outcome: String?
        let importantLines: [String]
        let affectedFiles: [String]
        let source: String
    }

    let sourcePath: String
    let sourceSize: Int64
    let sourceInode: UInt64
    let sourceModifiedAt: Date
    let scannedAt: Date
    let totalRecords: Int
    let oversizedRecords: Int
    let redactions: Int
    let categories: [Category]
    let messages: [Message]
    let tools: [ToolCard]
    let evidenceStorePath: String
    let fileDigest: String
    let scanGeneration: String
    let statistics: SessionStatistics
}

actor SessionScanner {
    typealias Progress = @Sendable (_ fraction: Double, _ records: Int) async -> Void

    private let blockSize = 524_288
    private let maxJSONLineBytes = 262_144
    private let oversizedFragmentBytes = 16_384
    private let maxRetainedText = 8_000
    private let redactor = SecretRedactor()
    private let isoDate = ISO8601DateFormatter()
    private let cacheRoot: URL

    init(cacheRoot: URL? = nil) {
        self.cacheRoot = cacheRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lilly/ScanState", isDirectory: true)
    }

    func scan(path: String, progress: Progress? = nil) async throws -> SessionScanReport {
        let url = URL(fileURLWithPath: path)
        let initial = try snapshot(url)
        let saved = try? loadCheckpoint(path: path)
        let checkpoint = try saved.flatMap { try canResume($0, url: url, snapshot: initial) ? $0 : nil }
        if let checkpoint,
           checkpoint.sourceSize == initial.size,
           checkpoint.sourceModifiedAt == initial.modifiedAt {
            await progress?(1, checkpoint.totalRecords)
            return checkpoint.report(scannedAt: .now)
        }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let spill = try checkpoint.map { try EvidenceSpillStore(path: $0.evidenceStorePath) }
            ?? EvidenceSpillStore(root: cacheRoot.appendingPathComponent("Evidence", isDirectory: true))

        var buffer = Data()
        var skippingOversizedLine = false
        var oversizedBytes: Int64 = 0
        var oversizedPrefix = Data()
        var oversizedTail = ByteRingBuffer(capacity: oversizedFragmentBytes)
        let startOffset = checkpoint?.sourceSize ?? 0
        try handle.seek(toOffset: UInt64(startOffset))
        var processedBytes = startOffset
        var totalRecords = checkpoint?.totalRecords ?? 0
        var oversizedRecords = checkpoint?.oversizedRecords ?? 0
        let state = checkpoint.map(ScanAccumulator.init) ?? ScanAccumulator()
        var appendedDigest = SHA256()
        var lastProgressAt = startOffset

        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: blockSize) ?? Data()
            guard !chunk.isEmpty else { break }
            appendedDigest.update(data: chunk)
            processedBytes += Int64(chunk.count)

            for byte in chunk {
                if skippingOversizedLine {
                    oversizedBytes += 1
                    if byte == 0x0A {
                        totalRecords += 1
                        oversizedRecords += 1
                        try consumeOversized(
                            prefix: oversizedPrefix,
                            tail: oversizedTail.data,
                            bytes: oversizedBytes,
                            recordNumber: totalRecords,
                            state: state,
                            spill: spill
                        )
                        oversizedBytes = 0
                        oversizedPrefix.removeAll(keepingCapacity: true)
                        oversizedTail.reset()
                        skippingOversizedLine = false
                    } else {
                        oversizedTail.append(byte)
                    }
                    continue
                }

                if byte == 0x0A {
                    totalRecords += 1
                    if !buffer.isEmpty {
                        try autoreleasepool {
                            try consume(
                                buffer,
                                recordBytes: Int64(buffer.count + 1),
                                recordNumber: totalRecords,
                                state: state,
                                spill: spill,
                            )
                        }
                    }
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    buffer.append(byte)
                    if buffer.count > maxJSONLineBytes {
                        oversizedBytes = Int64(buffer.count)
                        oversizedPrefix = Data(buffer.prefix(oversizedFragmentBytes))
                        oversizedTail.reset(with: buffer.suffix(oversizedFragmentBytes))
                        buffer.removeAll(keepingCapacity: false)
                        skippingOversizedLine = true
                    }
                }
            }

            if processedBytes - lastProgressAt >= 67_108_864 {
                lastProgressAt = processedBytes
                await progress?(min(Double(processedBytes) / Double(max(initial.size, 1)), 1), totalRecords)
            }
        }

        if skippingOversizedLine {
            totalRecords += 1
            oversizedRecords += 1
            try consumeOversized(
                prefix: oversizedPrefix,
                tail: oversizedTail.data,
                bytes: oversizedBytes,
                recordNumber: totalRecords,
                state: state,
                spill: spill
            )
        } else if !buffer.isEmpty {
            totalRecords += 1
            try autoreleasepool {
                try consume(
                    buffer,
                    recordBytes: Int64(buffer.count),
                    recordNumber: totalRecords,
                    state: state,
                    spill: spill,
                )
            }
        }

        let final = try snapshot(url)
        guard initial.inode == final.inode,
              initial.size == final.size,
              initial.modifiedAt == final.modifiedAt else { throw LillyError.fileChanged }

        try spill.finish()
        let spilledMessages = try spill.top(SessionScanReport.Message.self, kind: "message", limit: 100)
        let spilledTools = try spill.top(SessionScanReport.ToolCard.self, kind: "tool", limit: 100)
        await progress?(1, totalRecords)
        let appendedHash = appendedDigest.finalize().hex
        let fileDigest = checkpoint.map {
            SHA256.hash(data: Data("incremental-v3\0\($0.fileDigest)\0\(appendedHash)\0\(initial.size)".utf8)).hex
        } ?? appendedHash
        let retainedMessages = deduplicate(state.messages.values + spilledMessages + [state.latestCompacted].compactMap { $0 })
        let retainedTools = deduplicateTools(state.tools.values + spilledTools)
        let report = SessionScanReport(
            sourcePath: path,
            sourceSize: initial.size,
            sourceInode: initial.inode,
            sourceModifiedAt: initial.modifiedAt,
            scannedAt: .now,
            totalRecords: totalRecords,
            oversizedRecords: oversizedRecords,
            redactions: state.redactions,
            categories: state.categories.values.sorted { $0.bytes > $1.bytes },
            messages: retainedMessages,
            tools: retainedTools,
            evidenceStorePath: spill.path,
            fileDigest: fileDigest,
            scanGeneration: checkpoint?.scanGeneration ?? UUID().uuidString,
            statistics: state.statistics
        )
        try saveCheckpoint(.init(report: report, state: state, retainedMessages: retainedMessages, retainedTools: retainedTools), url: url)
        return report
    }

    private func consume(
        _ line: Data,
        recordBytes: Int64,
        recordNumber: Int,
        state: ScanAccumulator,
        spill: EvidenceSpillStore,
    ) throws {
        state.observedBytes += recordBytes
        let prefix = String(decoding: line.prefix(768), as: UTF8.self)
        if prefix.contains("\"type\":\"compacted\"") {
            addCategory("compacted", bytes: recordBytes, into: &state.categories)
            let timestamp = decodedTimestamp(line)
            state.statistics.compactions += 1
            appendStory(
                .init(
                    id: "compacted_\(recordNumber)",
                    timestamp: timestamp,
                    kind: .compaction,
                    title: "Context compacted",
                    detail: "Codex recorded a context compaction."
                ),
                state: state
            )
            let fragment = redactor.redact(String(decoding: line.prefix(maxRetainedText), as: UTF8.self))
            state.redactions += fragment.replacements
            state.latestCompacted = SessionScanReport.Message(
                id: "compacted_\(recordNumber)",
                timestamp: nil,
                role: "assistant",
                text: fragment.text,
                source: "line_\(recordNumber)"
            )
            return
        }
        if prefix.contains("\"type\":\"response_item\"") && prefix.contains("\"type\":\"reasoning\"") {
            addCategory("response_item/reasoning", bytes: recordBytes, into: &state.categories)
            return
        }
        if prefix.contains("\"type\":\"event_msg\"") && prefix.contains("\"type\":\"token_count\"") {
            addCategory("event_msg/token_count", bytes: recordBytes, into: &state.categories)
            consumeTokenCount(line, recordNumber: recordNumber, state: state)
            return
        }
        if prefix.contains("\"type\":\"event_msg\"") {
            let payloadType = nestedType(in: prefix) ?? "unknown"
            addCategory("event_msg/\(payloadType)", bytes: recordBytes, into: &state.categories)
            consumeEvent(line, payloadType: payloadType, recordNumber: recordNumber, state: state)
            return
        }
        if prefix.contains("\"type\":\"turn_context\"") {
            addCategory("turn_context", bytes: recordBytes, into: &state.categories)
            consumeTurnContext(line, recordNumber: recordNumber, state: state)
            return
        }
        if prefix.contains("\"type\":\"session_meta\"") {
            addCategory("session_meta", bytes: recordBytes, into: &state.categories)
            consumeSessionMeta(line, recordNumber: recordNumber, state: state)
            return
        }
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            addCategory("invalid_json", bytes: Int64(line.count + 1), into: &state.categories)
            return
        }
        let outerType = json["type"] as? String ?? "unknown"
        let payload = json["payload"] as? [String: Any] ?? [:]
        let payloadType = payload["type"] as? String
        let category = payloadType.map { "\(outerType)/\($0)" } ?? outerType
        addCategory(category, bytes: recordBytes, into: &state.categories)

        let timestamp = (json["timestamp"] as? String).flatMap(isoDate.date(from:))
        let source = "line_\(recordNumber)"

        if outerType == "response_item", payloadType == "message",
           let role = payload["role"] as? String, role == "user" || role == "assistant",
           let text = messageText(payload), !text.isEmpty {
            let cleaned = redactor.redact(String(text.prefix(maxRetainedText)))
            state.redactions += cleaned.replacements
            let message = SessionScanReport.Message(
                id: (payload["id"] as? String) ?? source,
                timestamp: timestamp,
                role: role,
                text: cleaned.text,
                source: source
            )
            if let evicted = state.messages.append(message) {
                try spillIfImportant(evicted, into: spill)
            }
            return
        }

        if outerType == "response_item", payloadType == "custom_tool_call" || payloadType == "function_call" {
            guard let callID = (payload["call_id"] ?? payload["id"]) as? String else { return }
            let name = payload["name"] as? String ?? payloadType ?? "tool"
            let rawInput = ((payload["input"] ?? payload["arguments"]) as? String)
                .map { String($0.prefix(maxRetainedText)) }
            if state.toolCalls.count < 4_096 {
                state.toolCalls[callID] = ToolCall(name: name, timestamp: timestamp, input: rawInput, source: source)
            }
            recordToolCall(name: name, input: rawInput ?? "", state: state)
            return
        }

        if outerType == "response_item", payloadType == "custom_tool_call_output" || payloadType == "function_call_output" {
            guard let callID = payload["call_id"] as? String else { return }
            let call = state.toolCalls.removeValue(forKey: callID)
            let output = toolOutput(payload)
            if let call {
                recordToolOutput(
                    name: call.name,
                    output: output,
                    bytes: rawToolOutputBytes(payload),
                    timestamp: timestamp,
                    recordNumber: recordNumber,
                    state: state
                )
            }
            let cleaned = redactor.redact(String(output.prefix(maxRetainedText)))
            state.redactions += cleaned.replacements
            let tool = card(callID: callID, call: call, output: cleaned.text, source: source, timestamp: timestamp)
            if let evicted = state.tools.append(tool) {
                try spillIfImportant(evicted, into: spill)
            }
        }
    }

    private func consumeTokenCount(_ line: Data, recordNumber: Int, state: ScanAccumulator) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let info = payload["info"] as? [String: Any],
              let cumulativeObject = info["total_token_usage"] as? [String: Any] else { return }
        let cumulative = tokenUsage(cumulativeObject)
        let last = (info["last_token_usage"] as? [String: Any]).map(tokenUsage)
        let delta: TokenUsage
        if let previous = state.previousCumulativeUsage {
            let candidate = cumulative - previous
            if candidate.isNonNegative {
                guard candidate.total > 0 else {
                    state.previousCumulativeUsage = cumulative
                    return
                }
                delta = candidate
            } else if let last, last.total > 0 {
                delta = last
            } else {
                state.previousCumulativeUsage = cumulative
                return
            }
        } else if let last, last.total > 0 {
            delta = last
        } else {
            delta = cumulative
        }
        state.previousCumulativeUsage = cumulative
        guard delta.total > 0 else { return }

        let timestamp = (json["timestamp"] as? String).flatMap(isoDate.date(from:))
        let contextWindow = number(info["model_context_window"])
        let ratio = contextWindow > 0 ? Double(delta.input) / Double(contextWindow) : 0
        state.requestSequence += 1
        let price = OpenAIPricingCatalog.price(
            model: state.currentModel,
            serviceTier: state.currentServiceTier,
            usage: delta
        )
        let point = StatisticsRequestPoint(
            firstSequence: state.requestSequence,
            lastSequence: state.requestSequence,
            timestamp: timestamp,
            requestCount: 1,
            model: state.currentModel,
            effort: state.currentEffort,
            serviceTier: state.currentServiceTier,
            usage: delta,
            contextWindow: contextWindow,
            peakContextRatio: ratio,
            apiCost: price?.cost,
            sourceBytes: state.observedBytes
        )

        var statistics = state.statistics
        statistics.usage = statistics.usage + delta
        statistics.requestCount += 1
        statistics.peakContextRatio = max(statistics.peakContextRatio, ratio)
        if ratio >= statistics.peakContextRatio {
            statistics.peakContextTokens = delta.input
            statistics.peakContextWindow = contextWindow
        }
        if let price {
            statistics.pricedRequestCount += 1
            statistics.apiCost += price.cost
            statistics.cacheSavings += price.noCacheCost - price.cost
            statistics.longContextPremium += max(0, price.cost - price.shortContextCost)
            if price.isLongContext { statistics.longContextRequests += 1 }
        } else {
            statistics.unpricedRequestCount += 1
        }

        var model = statistics.modelUsage[state.currentModel]
            ?? .init(model: state.currentModel)
        model.requests += 1
        model.usage = model.usage + delta
        if let price {
            model.pricedRequests += 1
            model.apiCost += price.cost
            model.cacheSavings += price.noCacheCost - price.cost
            model.longContextPremium += max(0, price.cost - price.shortContextCost)
        } else {
            model.unpricedRequests += 1
        }
        statistics.modelUsage[state.currentModel] = model
        statistics.requestPoints.append(point)
        compactRequestPoints(&statistics.requestPoints)
        if statistics.maxRequest == nil || delta.total > statistics.maxRequest?.usage.total ?? 0 {
            statistics.maxRequest = point
        }
        state.statistics = statistics
    }

    private func consumeTurnContext(_ line: Data, recordNumber: Int, state: ScanAccumulator) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = json["payload"] as? [String: Any] else { return }
        let timestamp = (json["timestamp"] as? String).flatMap(isoDate.date(from:))
        let model = payload["model"] as? String ?? state.currentModel
        let effort = payload["effort"] as? String
            ?? (payload["reasoning_effort"] as? String)
            ?? state.currentEffort
        if state.currentModel != "Unknown", model != state.currentModel {
            state.statistics.modelSwitches += 1
            appendStory(
                .init(
                    id: "model_\(recordNumber)",
                    timestamp: timestamp,
                    kind: .model,
                    title: "Model changed to \(model)",
                    detail: "Reasoning effort: \(effort)."
                ),
                state: state
            )
        }
        state.currentModel = model
        state.currentEffort = effort
    }

    private func consumeSessionMeta(_ line: Data, recordNumber: Int, state: ScanAccumulator) {
        guard state.statistics.forkedFromID == nil,
              let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let parent = payload["forked_from_id"] as? String, !parent.isEmpty else { return }
        state.statistics.forkedFromID = parent
        appendStory(
            .init(
                id: "fork_\(recordNumber)",
                timestamp: (json["timestamp"] as? String).flatMap(isoDate.date(from:)),
                kind: .fork,
                title: "Inherited history detected",
                detail: "This rollout was forked from \(parent)."
            ),
            state: state
        )
    }

    private func consumeEvent(
        _ line: Data,
        payloadType: String,
        recordNumber: Int,
        state: ScanAccumulator
    ) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = json["payload"] as? [String: Any] else { return }
        let timestamp = (json["timestamp"] as? String).flatMap(isoDate.date(from:))
        switch payloadType {
        case "task_complete":
            let turnID = payload["turn_id"] as? String ?? "turn_\(recordNumber)"
            let duration = optionalNumber(payload["duration_ms"])
            let ttft = optionalNumber(payload["time_to_first_token_ms"])
            let growth = state.lastCompletedTurnBytes.map { max(0, state.observedBytes - $0) }
            state.lastCompletedTurnBytes = state.observedBytes
            let turn = StatisticsTurnPoint(
                turnID: turnID,
                timestamp: timestamp,
                durationMS: duration,
                timeToFirstTokenMS: ttft,
                sourceBytes: state.observedBytes,
                growthBytes: growth
            )
            state.statistics.completedTurns += 1
            if let duration { state.statistics.totalTurnDurationMS += duration }
            if let ttft {
                state.statistics.totalTimeToFirstTokenMS += ttft
                state.statistics.timedTurns += 1
            }
            appendBounded(turn, to: &state.statistics.recentTurns, limit: 128)
            appendStory(
                .init(
                    id: "turn_\(turnID)_\(recordNumber)",
                    timestamp: timestamp,
                    kind: .turn,
                    title: "Turn completed",
                    detail: duration.map { "Finished in \(durationLabel($0))." } ?? "Completion recorded by Codex."
                ),
                state: state
            )
        case "context_compacted":
            // A matching top-level compacted record carries the durable count.
            break
        case "thread_settings_applied":
            guard let settings = payload["thread_settings"] as? [String: Any] else { return }
            if let tier = settings["service_tier"] as? String { state.currentServiceTier = tier }
            if let model = settings["model"] as? String { state.currentModel = model }
            if let effort = settings["reasoning_effort"] as? String { state.currentEffort = effort }
        default:
            break
        }
    }

    private func recordToolCall(name: String, input: String, state: ScanAccumulator) {
        var tool = state.statistics.toolUsage[name] ?? .init(name: name)
        tool.calls += 1
        let signature = SHA256.hash(data: Data("\(name)\0\(input)".utf8)).hex
        if let previous = state.toolSignatures[signature], previous > 0 {
            tool.repeatedCalls += 1
        }
        if state.toolSignatures.count < 4_096 || state.toolSignatures[signature] != nil {
            state.toolSignatures[signature, default: 0] += 1
        }
        state.statistics.toolUsage[name] = tool
        for path in explicitFiles(in: input) {
            var file = state.statistics.fileUsage[path] ?? .init(path: path)
            file.references += 1
            state.statistics.fileUsage[path] = file
        }
    }

    private func recordToolOutput(
        name: String,
        output: String,
        bytes: Int64,
        timestamp: Date?,
        recordNumber: Int,
        state: ScanAccumulator
    ) {
        var tool = state.statistics.toolUsage[name] ?? .init(name: name)
        tool.completed += 1
        tool.outputBytes += bytes
        let failed = hasExplicitFailure(output)
        if failed { tool.observedFailures += 1 }
        state.statistics.toolUsage[name] = tool
        if bytes > state.statistics.largestToolOutputBytes {
            state.statistics.largestToolOutputBytes = bytes
            state.statistics.largestToolName = name
        }
        if failed {
            appendStory(
                .init(
                    id: "failure_\(recordNumber)",
                    timestamp: timestamp,
                    kind: .failure,
                    title: "\(name) reported a failure",
                    detail: "The tool output contained an explicit failure or non-zero exit marker."
                ),
                state: state
            )
        }
        if bytes >= 1_000_000 {
            appendStory(
                .init(
                    id: "large_output_\(recordNumber)",
                    timestamp: timestamp,
                    kind: .largeOutput,
                    title: "Large output from \(name)",
                    detail: "The persisted tool result was \(bytes.lillyFileSize)."
                ),
                state: state
            )
        }
    }

    private func tokenUsage(_ object: [String: Any]) -> TokenUsage {
        .init(
            input: number(object["input_tokens"]),
            cachedInput: number(object["cached_input_tokens"]),
            cacheWriteInput: number(object["cache_write_input_tokens"]),
            output: number(object["output_tokens"]),
            reasoningOutput: number(object["reasoning_output_tokens"]),
            total: number(object["total_tokens"])
        )
    }

    private func number(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? 0
    }

    private func optionalNumber(_ value: Any?) -> Int64? {
        (value as? NSNumber)?.int64Value
    }

    private func decodedTimestamp(_ line: Data) -> Date? {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let raw = json["timestamp"] as? String else { return nil }
        return isoDate.date(from: raw)
    }

    private func compactRequestPoints(_ points: inout [StatisticsRequestPoint]) {
        guard points.count > 2_048 else { return }
        var compacted: [StatisticsRequestPoint] = []
        compacted.reserveCapacity((points.count + 1) / 2)
        var index = 0
        while index < points.count {
            if index + 1 < points.count {
                compacted.append(points[index].merged(with: points[index + 1]))
            } else {
                compacted.append(points[index])
            }
            index += 2
        }
        points = compacted
    }

    private func appendStory(_ event: StatisticsStoryEvent, state: ScanAccumulator) {
        appendBounded(event, to: &state.statistics.story, limit: 96)
    }

    private func appendBounded<Element>(_ value: Element, to values: inout [Element], limit: Int) {
        values.append(value)
        if values.count > limit { values.removeFirst(values.count - limit) }
    }

    private func durationLabel(_ milliseconds: Int64) -> String {
        let seconds = milliseconds / 1_000
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        return minutes < 60 ? "\(minutes)m \(seconds % 60)s" : "\(minutes / 60)h \(minutes % 60)m"
    }

    private func hasExplicitFailure(_ output: String) -> Bool {
        let lower = output.lowercased()
        if lower.contains("script failed") || lower.contains("process failed") || lower.contains("iserror\":true") {
            return true
        }
        let patterns = [
            #"exit(?:ed)?(?: with)? code[: ]+([1-9][0-9]*)"#,
            #"\"exit_code\"\s*:\s*([1-9][0-9]*)"#,
            #"process exit code[: ]+([1-9][0-9]*)"#
        ]
        return patterns.contains { pattern in
            lower.range(of: pattern, options: .regularExpression) != nil
        }
    }

    private func explicitFiles(in input: String) -> Set<String> {
        var files = Set(affectedFiles(in: input))
        guard let data = input.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else { return files }
        collectFiles(json, key: nil, into: &files)
        return files
    }

    private func collectFiles(_ value: Any, key: String?, into files: inout Set<String>) {
        if let object = value as? [String: Any] {
            for (childKey, child) in object { collectFiles(child, key: childKey, into: &files) }
            return
        }
        if let array = value as? [Any] {
            for child in array { collectFiles(child, key: key, into: &files) }
            return
        }
        guard let string = value as? String,
              let key,
              ["path", "file", "file_path", "referenced_image_paths"].contains(key),
              !string.hasPrefix("http://"), !string.hasPrefix("https://"), !string.isEmpty else { return }
        files.insert(string)
    }

    private func messageScore(_ message: SessionScanReport.Message) -> Int {
        let value = message.text.lowercased()
        var score = message.role == "user" ? 1_000 : 200
        if value.contains("must") || value.contains("нужно") || value.contains("сделай") { score += 400 }
        if value.contains("error") || value.contains("ошиб") || value.contains("blocker") { score += 500 }
        if value.contains("decision") || value.contains("решен") || value.contains("next step") { score += 350 }
        return score
    }

    private func consumeOversized(
        prefix: Data,
        tail: Data,
        bytes: Int64,
        recordNumber: Int,
        state: ScanAccumulator,
        spill: EvidenceSpillStore
    ) throws {
        state.observedBytes += bytes
        let start = String(decoding: prefix, as: UTF8.self)
        let end = String(decoding: tail, as: UTF8.self)
        let compact = start.replacingOccurrences(of: " ", with: "")
        let source = "line_\(recordNumber)"
        let category: String
        if compact.contains("\"type\":\"compacted\"") {
            category = "compacted"
        } else if compact.contains("\"type\":\"response_item\"") && compact.contains("tool_call_output") {
            category = "response_item/large_tool_output"
        } else if compact.contains("\"type\":\"response_item\"") && compact.contains("\"type\":\"message\"") {
            category = "response_item/large_message"
        } else if compact.contains("\"type\":\"response_item\"") && compact.contains("\"type\":\"reasoning\"") {
            category = "response_item/reasoning"
        } else {
            category = "oversized"
        }
        addCategory(category, bytes: bytes, into: &state.categories)
        if category == "compacted" {
            state.statistics.compactions += 1
            appendStory(
                .init(
                    id: "compacted_\(recordNumber)",
                    timestamp: nil,
                    kind: .compaction,
                    title: "Context compacted",
                    detail: "Codex recorded a large context compaction event."
                ),
                state: state
            )
        }

        let half = maxRetainedText / 2
        let fragment = redactor.redact(
            String(start.prefix(half)) + "\n… [large record trimmed] …\n" + String(end.suffix(half))
        )
        state.redactions += fragment.replacements
        if category == "compacted" || category == "response_item/large_message" {
            let role = compact.contains("\"role\":\"user\"") ? "user" : "assistant"
            let message = SessionScanReport.Message(
                id: "oversized_\(recordNumber)",
                timestamp: nil,
                role: role,
                text: fragment.text,
                source: source
            )
            if category == "compacted" {
                state.latestCompacted = message
            } else if let evicted = state.messages.append(message) {
                try spillIfImportant(evicted, into: spill)
            }
        } else if category == "response_item/large_tool_output" {
            let tool = card(
                callID: "oversized_\(recordNumber)",
                call: nil,
                output: fragment.text,
                source: source,
                timestamp: nil
            )
            if let evicted = state.tools.append(tool) {
                try spillIfImportant(evicted, into: spill)
            }
        }
    }

    private func spillIfImportant(_ message: SessionScanReport.Message, into spill: EvidenceSpillStore) throws {
        let score = messageScore(message)
        guard score >= 500 else { return }
        try spill.insert(message, kind: "message", score: score, sourceLine: sourceLine(message.source))
    }

    private func spillIfImportant(_ tool: SessionScanReport.ToolCard, into spill: EvidenceSpillStore) throws {
        let score = toolScore(tool)
        guard score >= 400 else { return }
        try spill.insert(tool, kind: "tool", score: score, sourceLine: sourceLine(tool.source))
    }

    private func toolScore(_ tool: SessionScanReport.ToolCard) -> Int {
        var score = tool.affectedFiles.isEmpty ? 100 : 500
        let evidence = ([tool.outcome ?? ""] + tool.importantLines).joined(separator: " ").lowercased()
        if evidence.contains("error") || evidence.contains("failed") || evidence.contains("fatal") { score += 600 }
        if evidence.contains("passed") || evidence.contains("build complete") { score += 300 }
        return score
    }

    private func sourceLine(_ source: String) -> Int {
        Int(source.drop(while: { !$0.isNumber })) ?? 0
    }

    private func messageText(_ payload: [String: Any]) -> String? {
        guard let content = payload["content"] as? [[String: Any]] else { return nil }
        return content.compactMap { item in
            (item["text"] ?? item["input_text"] ?? item["output_text"]) as? String
        }.joined(separator: "\n")
    }

    private func nestedType(in text: String) -> String? {
        let marker = "\"type\":\""
        guard let first = text.range(of: marker),
              let second = text.range(of: marker, range: first.upperBound..<text.endIndex),
              let end = text[second.upperBound...].firstIndex(of: "\"") else { return nil }
        return String(text[second.upperBound..<end])
    }

    private func toolOutput(_ payload: [String: Any]) -> String {
        if let output = payload["output"] as? String { return output }
        if let content = payload["content"] as? String { return content }
        if let output = payload["output"] {
            return String(describing: output)
        }
        return ""
    }

    private func rawToolOutputBytes(_ payload: [String: Any]) -> Int64 {
        guard let output = payload["output"] ?? payload["content"] else { return 0 }
        if let string = output as? String { return Int64(string.utf8.count) }
        guard JSONSerialization.isValidJSONObject(output),
              let data = try? JSONSerialization.data(withJSONObject: output) else { return 0 }
        return Int64(data.count)
    }

    private func card(
        callID: String,
        call: ToolCall?,
        output: String,
        source: String,
        timestamp: Date?
    ) -> SessionScanReport.ToolCard {
        let input = parseInput(call?.input)
        let lines = output.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let important = lines.filter {
            let value = $0.lowercased()
            return value.contains("error") || value.contains("failed") || value.contains("fatal")
                || value.contains("passed") || value.contains("build complete") || value.contains("exit code")
        }
        let selected = (important.isEmpty ? Array(lines.suffix(8)) : Array(important.prefix(16)))
            .map { String($0.prefix(512)) }
        return .init(
            id: callID,
            timestamp: call?.timestamp ?? timestamp,
            name: call?.name ?? "tool",
            command: input.command,
            workingDirectory: input.workingDirectory,
            outcome: selected.last,
            importantLines: selected,
            affectedFiles: affectedFiles(in: call?.input ?? ""),
            source: call?.source ?? source
        )
    }

    private func parseInput(_ raw: String?) -> (command: String?, workingDirectory: String?) {
        guard let raw, let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (raw.map { String($0.prefix(2_000)) }, nil)
        }
        return (
            ((json["cmd"] ?? json["command"]) as? String).map { String($0.prefix(2_000)) },
            (json["workdir"] ?? json["cwd"]) as? String
        )
    }

    private func affectedFiles(in input: String) -> [String] {
        let pattern = #"(?m)^\*\*\* (?:Add|Update|Delete) File: (.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(input.startIndex..., in: input)
        return regex.matches(in: input, range: range).compactMap { match in
            guard let range = Range(match.range(at: 1), in: input) else { return nil }
            return String(input[range])
        }
    }

    private func addCategory(
        _ name: String,
        bytes: Int64,
        into categories: inout [String: SessionScanReport.Category]
    ) {
        var category = categories[name] ?? .init(name: name, records: 0, bytes: 0)
        category.records += 1
        category.bytes += bytes
        categories[name] = category
    }

    private func deduplicate(_ messages: [SessionScanReport.Message]) -> [SessionScanReport.Message] {
        var hashes = Set<SHA256.Digest>()
        return messages.filter { message in
            let hash = SHA256.hash(data: Data("\(message.role):\(message.text)".utf8))
            return hashes.insert(hash).inserted
        }
    }

    private func deduplicateTools(_ tools: [SessionScanReport.ToolCard]) -> [SessionScanReport.ToolCard] {
        var seen = Set<String>()
        return tools.filter { seen.insert($0.id).inserted }
    }

    private func loadCheckpoint(path: String) throws -> ScanCheckpoint? {
        let url = checkpointURL(path: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ScanCheckpoint.self, from: Data(contentsOf: url))
    }

    private func saveCheckpoint(_ checkpoint: ScanCheckpoint, url: URL) throws {
        try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        var saved = checkpoint
        saved.prefixDigest = try fingerprint(url: url, offset: 0, length: min(checkpoint.sourceSize, 4_096))
        saved.boundaryDigest = try fingerprint(
            url: url,
            offset: max(0, checkpoint.sourceSize - 4_096),
            length: min(checkpoint.sourceSize, 4_096)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(saved).write(to: checkpointURL(path: checkpoint.sourcePath), options: .atomic)
    }

    private func canResume(
        _ checkpoint: ScanCheckpoint,
        url: URL,
        snapshot: (size: Int64, inode: UInt64, modifiedAt: Date)
    ) throws -> Bool {
        guard checkpoint.version == ScanCheckpoint.version,
              checkpoint.sourcePath == url.path,
              checkpoint.sourceInode == snapshot.inode,
              snapshot.size >= checkpoint.sourceSize,
              snapshot.size > checkpoint.sourceSize || snapshot.modifiedAt == checkpoint.sourceModifiedAt,
              FileManager.default.fileExists(atPath: checkpoint.evidenceStorePath) else { return false }
        let prefix = try fingerprint(url: url, offset: 0, length: min(checkpoint.sourceSize, 4_096))
        let boundary = try fingerprint(
            url: url,
            offset: max(0, checkpoint.sourceSize - 4_096),
            length: min(checkpoint.sourceSize, 4_096)
        )
        return prefix == checkpoint.prefixDigest && boundary == checkpoint.boundaryDigest
    }

    private func checkpointURL(path: String) -> URL {
        let key = SHA256.hash(data: Data(path.utf8)).hex
        return cacheRoot.appendingPathComponent("v\(ScanCheckpoint.version)-\(key).json")
    }

    private func fingerprint(url: URL, offset: Int64, length: Int64) throws -> String {
        guard length > 0 else { return SHA256.hash(data: Data()).hex }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        return SHA256.hash(data: try handle.read(upToCount: Int(length)) ?? Data()).hex
    }

    private func snapshot(_ url: URL) throws -> (size: Int64, inode: UInt64, modifiedAt: Date) {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey])
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = values.fileSize,
              let modifiedAt = values.contentModificationDate,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else {
            throw LillyError.invalidResponse("could not capture file state")
        }
        return (Int64(size), inode, modifiedAt)
    }

    fileprivate final class ScanAccumulator: @unchecked Sendable {
        var categories: [String: SessionScanReport.Category] = [:]
        var messages = BoundedEvidence<SessionScanReport.Message>(headLimit: 50, tailLimit: 450)
        var toolCalls: [String: ToolCall] = [:]
        var tools = BoundedEvidence<SessionScanReport.ToolCard>(headLimit: 25, tailLimit: 575)
        var latestCompacted: SessionScanReport.Message?
        var redactions = 0
        var statistics = SessionStatistics()
        var previousCumulativeUsage: TokenUsage?
        var currentModel = "Unknown"
        var currentEffort = "Unknown"
        var currentServiceTier = "default"
        var requestSequence = 0
        var observedBytes: Int64 = 0
        var lastCompletedTurnBytes: Int64?
        var toolSignatures: [String: Int] = [:]

        convenience init(checkpoint: ScanCheckpoint) {
            self.init()
            categories = Dictionary(uniqueKeysWithValues: checkpoint.categories.map { ($0.name, $0) })
            checkpoint.stateMessages.forEach { _ = messages.append($0) }
            toolCalls = checkpoint.toolCalls
            checkpoint.stateTools.forEach { _ = tools.append($0) }
            latestCompacted = checkpoint.latestCompacted
            redactions = checkpoint.redactions
            statistics = checkpoint.statistics
            previousCumulativeUsage = checkpoint.previousCumulativeUsage
            currentModel = checkpoint.currentModel
            currentEffort = checkpoint.currentEffort
            currentServiceTier = checkpoint.currentServiceTier
            requestSequence = checkpoint.requestSequence
            observedBytes = checkpoint.sourceSize
            lastCompletedTurnBytes = checkpoint.lastCompletedTurnBytes
            toolSignatures = checkpoint.toolSignatures
        }
    }

    fileprivate struct ToolCall: Codable, Sendable {
        let name: String
        let timestamp: Date?
        let input: String?
        let source: String
    }
}

private struct ScanCheckpoint: Codable {
    static let version = 4

    let version: Int
    let sourcePath: String
    let sourceSize: Int64
    let sourceInode: UInt64
    let sourceModifiedAt: Date
    let totalRecords: Int
    let oversizedRecords: Int
    let redactions: Int
    let categories: [SessionScanReport.Category]
    let stateMessages: [SessionScanReport.Message]
    let stateTools: [SessionScanReport.ToolCard]
    let toolCalls: [String: SessionScanner.ToolCall]
    let latestCompacted: SessionScanReport.Message?
    let retainedMessages: [SessionScanReport.Message]
    let retainedTools: [SessionScanReport.ToolCard]
    let evidenceStorePath: String
    let fileDigest: String
    let scanGeneration: String
    let statistics: SessionStatistics
    let previousCumulativeUsage: TokenUsage?
    let currentModel: String
    let currentEffort: String
    let currentServiceTier: String
    let requestSequence: Int
    let lastCompletedTurnBytes: Int64?
    let toolSignatures: [String: Int]
    var prefixDigest: String
    var boundaryDigest: String

    init(
        report: SessionScanReport,
        state: SessionScanner.ScanAccumulator,
        retainedMessages: [SessionScanReport.Message],
        retainedTools: [SessionScanReport.ToolCard]
    ) {
        version = Self.version
        sourcePath = report.sourcePath
        sourceSize = report.sourceSize
        sourceInode = report.sourceInode
        sourceModifiedAt = report.sourceModifiedAt
        totalRecords = report.totalRecords
        oversizedRecords = report.oversizedRecords
        redactions = report.redactions
        categories = report.categories
        stateMessages = state.messages.values
        stateTools = state.tools.values
        toolCalls = state.toolCalls
        latestCompacted = state.latestCompacted
        self.retainedMessages = retainedMessages
        self.retainedTools = retainedTools
        evidenceStorePath = report.evidenceStorePath
        fileDigest = report.fileDigest
        scanGeneration = report.scanGeneration
        statistics = report.statistics
        previousCumulativeUsage = state.previousCumulativeUsage
        currentModel = state.currentModel
        currentEffort = state.currentEffort
        currentServiceTier = state.currentServiceTier
        requestSequence = state.requestSequence
        lastCompletedTurnBytes = state.lastCompletedTurnBytes
        toolSignatures = state.toolSignatures
        prefixDigest = ""
        boundaryDigest = ""
    }

    func report(scannedAt: Date) -> SessionScanReport {
        .init(
            sourcePath: sourcePath,
            sourceSize: sourceSize,
            sourceInode: sourceInode,
            sourceModifiedAt: sourceModifiedAt,
            scannedAt: scannedAt,
            totalRecords: totalRecords,
            oversizedRecords: oversizedRecords,
            redactions: redactions,
            categories: categories,
            messages: retainedMessages,
            tools: retainedTools,
            evidenceStorePath: evidenceStorePath,
            fileDigest: fileDigest,
            scanGeneration: scanGeneration,
            statistics: statistics
        )
    }
}

private struct BoundedEvidence<Element> {
    let headLimit: Int
    let tailLimit: Int
    private var head: [Element] = []
    private var tail: [Element] = []
    private var nextTailIndex = 0

    init(headLimit: Int, tailLimit: Int) {
        self.headLimit = headLimit
        self.tailLimit = tailLimit
    }

    mutating func append(_ element: Element) -> Element? {
        if head.count < headLimit {
            head.append(element)
            return nil
        } else if tail.count < tailLimit {
            tail.append(element)
            return nil
        } else if tailLimit > 0 {
            let evicted = tail[nextTailIndex]
            tail[nextTailIndex] = element
            nextTailIndex = (nextTailIndex + 1) % tailLimit
            return evicted
        }
        return element
    }

    var values: [Element] {
        guard tail.count == tailLimit, nextTailIndex > 0 else { return head + tail }
        return head + Array(tail[nextTailIndex...]) + Array(tail[..<nextTailIndex])
    }
}

private struct ByteRingBuffer {
    private var storage: [UInt8]
    private var count = 0
    private var nextIndex = 0

    init(capacity: Int) {
        storage = Array(repeating: 0, count: capacity)
    }

    mutating func append(_ byte: UInt8) {
        guard !storage.isEmpty else { return }
        storage[nextIndex] = byte
        nextIndex = (nextIndex + 1) % storage.count
        count = min(count + 1, storage.count)
    }

    mutating func reset<S: Sequence>(with bytes: S) where S.Element == UInt8 {
        reset()
        for byte in bytes { append(byte) }
    }

    mutating func reset() {
        count = 0
        nextIndex = 0
    }

    var data: Data {
        guard count == storage.count, nextIndex > 0 else { return Data(storage.prefix(count)) }
        return Data(storage[nextIndex...] + storage[..<nextIndex])
    }
}

private extension SHA256.Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
