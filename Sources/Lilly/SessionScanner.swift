import CryptoKit
import Foundation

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
            scanGeneration: checkpoint?.scanGeneration ?? UUID().uuidString
        )
        try saveCheckpoint(.init(report: report, state: state, retainedMessages: retainedMessages, retainedTools: retainedTools), url: url)
        return report
    }

    private func consume(
        _ line: Data,
        recordNumber: Int,
        state: ScanAccumulator,
        spill: EvidenceSpillStore,
    ) throws {
        let prefix = String(decoding: line.prefix(768), as: UTF8.self)
        if prefix.contains("\"type\":\"compacted\"") {
            addCategory("compacted", bytes: Int64(line.count + 1), into: &state.categories)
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
            addCategory("response_item/reasoning", bytes: Int64(line.count + 1), into: &state.categories)
            return
        }
        if prefix.contains("\"type\":\"event_msg\"") && prefix.contains("\"type\":\"token_count\"") {
            addCategory("event_msg/token_count", bytes: Int64(line.count + 1), into: &state.categories)
            return
        }
        if prefix.contains("\"type\":\"event_msg\"") {
            let payloadType = nestedType(in: prefix) ?? "unknown"
            addCategory("event_msg/\(payloadType)", bytes: Int64(line.count + 1), into: &state.categories)
            return
        }
        if prefix.contains("\"type\":\"turn_context\"") {
            addCategory("turn_context", bytes: Int64(line.count + 1), into: &state.categories)
            return
        }
        if prefix.contains("\"type\":\"session_meta\"") {
            addCategory("session_meta", bytes: Int64(line.count + 1), into: &state.categories)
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
        addCategory(category, bytes: Int64(line.count + 1), into: &state.categories)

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
            return
        }

        if outerType == "response_item", payloadType == "custom_tool_call_output" || payloadType == "function_call_output" {
            guard let callID = payload["call_id"] as? String else { return }
            let call = state.toolCalls.removeValue(forKey: callID)
            let output = toolOutput(payload)
            let cleaned = redactor.redact(String(output.prefix(maxRetainedText)))
            state.redactions += cleaned.replacements
            let tool = card(callID: callID, call: call, output: cleaned.text, source: source, timestamp: timestamp)
            if let evicted = state.tools.append(tool) {
                try spillIfImportant(evicted, into: spill)
            }
        }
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

        convenience init(checkpoint: ScanCheckpoint) {
            self.init()
            categories = Dictionary(uniqueKeysWithValues: checkpoint.categories.map { ($0.name, $0) })
            checkpoint.stateMessages.forEach { _ = messages.append($0) }
            toolCalls = checkpoint.toolCalls
            checkpoint.stateTools.forEach { _ = tools.append($0) }
            latestCompacted = checkpoint.latestCompacted
            redactions = checkpoint.redactions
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
    static let version = 3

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
            scanGeneration: scanGeneration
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
