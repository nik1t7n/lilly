import CryptoKit
import Foundation

struct SessionScanReport: Sendable {
    struct Category: Identifiable, Hashable, Sendable {
        var id: String { name }
        let name: String
        var records: Int
        var bytes: Int64
    }

    struct Message: Identifiable, Hashable, Sendable {
        let id: String
        let timestamp: Date?
        let role: String
        let text: String
        let source: String
    }

    struct ToolCard: Identifiable, Hashable, Sendable {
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
    let sourceModifiedAt: Date
    let scannedAt: Date
    let totalRecords: Int
    let oversizedRecords: Int
    let redactions: Int
    let categories: [Category]
    let messages: [Message]
    let tools: [ToolCard]
    let fileDigest: String
}

actor SessionScanner {
    typealias Progress = @Sendable (_ fraction: Double, _ records: Int) async -> Void

    private let blockSize = 1_048_576
    private let maxJSONLineBytes = 8_388_608
    private let maxRetainedText = 24_000
    private let redactor = SecretRedactor()
    private let isoDate = ISO8601DateFormatter()

    func scan(path: String, progress: Progress? = nil) async throws -> SessionScanReport {
        let url = URL(fileURLWithPath: path)
        let initial = try snapshot(url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var buffer = Data()
        var skippingOversizedLine = false
        var oversizedBytes: Int64 = 0
        var processedBytes: Int64 = 0
        var totalRecords = 0
        var oversizedRecords = 0
        var categories: [String: SessionScanReport.Category] = [:]
        var messages: [SessionScanReport.Message] = []
        var toolCalls: [String: ToolCall] = [:]
        var tools: [SessionScanReport.ToolCard] = []
        var redactions = 0
        var digest = SHA256()
        var lastProgressAt: Int64 = 0

        while true {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: blockSize) ?? Data()
            guard !chunk.isEmpty else { break }
            digest.update(data: chunk)
            processedBytes += Int64(chunk.count)

            for byte in chunk {
                if skippingOversizedLine {
                    oversizedBytes += 1
                    if byte == 0x0A {
                        totalRecords += 1
                        oversizedRecords += 1
                        addCategory("oversized", bytes: oversizedBytes, into: &categories)
                        oversizedBytes = 0
                        skippingOversizedLine = false
                    }
                    continue
                }

                if byte == 0x0A {
                    totalRecords += 1
                    if !buffer.isEmpty {
                        consume(
                            buffer,
                            recordNumber: totalRecords,
                            categories: &categories,
                            messages: &messages,
                            toolCalls: &toolCalls,
                            tools: &tools,
                            redactions: &redactions
                        )
                    }
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    buffer.append(byte)
                    if buffer.count > maxJSONLineBytes {
                        oversizedBytes = Int64(buffer.count)
                        buffer.removeAll(keepingCapacity: false)
                        skippingOversizedLine = true
                    }
                }
            }

            if processedBytes - lastProgressAt >= 8_388_608 {
                lastProgressAt = processedBytes
                await progress?(min(Double(processedBytes) / Double(max(initial.size, 1)), 1), totalRecords)
            }
        }

        if skippingOversizedLine {
            totalRecords += 1
            oversizedRecords += 1
            addCategory("oversized", bytes: oversizedBytes, into: &categories)
        } else if !buffer.isEmpty {
            totalRecords += 1
            consume(
                buffer,
                recordNumber: totalRecords,
                categories: &categories,
                messages: &messages,
                toolCalls: &toolCalls,
                tools: &tools,
                redactions: &redactions
            )
        }

        let final = try snapshot(url)
        guard initial.inode == final.inode,
              initial.size == final.size,
              initial.modifiedAt == final.modifiedAt else { throw LillyError.fileChanged }

        await progress?(1, totalRecords)
        return SessionScanReport(
            sourcePath: path,
            sourceSize: initial.size,
            sourceModifiedAt: initial.modifiedAt,
            scannedAt: .now,
            totalRecords: totalRecords,
            oversizedRecords: oversizedRecords,
            redactions: redactions,
            categories: categories.values.sorted { $0.bytes > $1.bytes },
            messages: deduplicate(messages),
            tools: tools,
            fileDigest: digest.finalize().map { String(format: "%02x", $0) }.joined()
        )
    }

    private func consume(
        _ line: Data,
        recordNumber: Int,
        categories: inout [String: SessionScanReport.Category],
        messages: inout [SessionScanReport.Message],
        toolCalls: inout [String: ToolCall],
        tools: inout [SessionScanReport.ToolCard],
        redactions: inout Int
    ) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            addCategory("invalid_json", bytes: Int64(line.count + 1), into: &categories)
            return
        }
        let outerType = json["type"] as? String ?? "unknown"
        let payload = json["payload"] as? [String: Any] ?? [:]
        let payloadType = payload["type"] as? String
        let category = payloadType.map { "\(outerType)/\($0)" } ?? outerType
        addCategory(category, bytes: Int64(line.count + 1), into: &categories)

        let timestamp = (json["timestamp"] as? String).flatMap(isoDate.date(from:))
        let source = "line_\(recordNumber)"

        if outerType == "response_item", payloadType == "message",
           let role = payload["role"] as? String, role == "user" || role == "assistant",
           let text = messageText(payload), !text.isEmpty {
            let cleaned = redactor.redact(String(text.prefix(maxRetainedText)))
            redactions += cleaned.replacements
            messages.append(.init(
                id: (payload["id"] as? String) ?? source,
                timestamp: timestamp,
                role: role,
                text: cleaned.text,
                source: source
            ))
            return
        }

        if outerType == "response_item", payloadType == "custom_tool_call" || payloadType == "function_call" {
            guard let callID = (payload["call_id"] ?? payload["id"]) as? String else { return }
            let name = payload["name"] as? String ?? payloadType ?? "tool"
            let rawInput = (payload["input"] ?? payload["arguments"]) as? String
            toolCalls[callID] = ToolCall(name: name, timestamp: timestamp, input: rawInput, source: source)
            return
        }

        if outerType == "response_item", payloadType == "custom_tool_call_output" || payloadType == "function_call_output" {
            guard let callID = payload["call_id"] as? String else { return }
            let call = toolCalls.removeValue(forKey: callID)
            let output = toolOutput(payload)
            let cleaned = redactor.redact(String(output.prefix(maxRetainedText)))
            redactions += cleaned.replacements
            tools.append(card(callID: callID, call: call, output: cleaned.text, source: source, timestamp: timestamp))
        }
    }

    private func messageText(_ payload: [String: Any]) -> String? {
        guard let content = payload["content"] as? [[String: Any]] else { return nil }
        return content.compactMap { item in
            (item["text"] ?? item["input_text"] ?? item["output_text"]) as? String
        }.joined(separator: "\n")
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
        let selected = Array((important.isEmpty ? lines.suffix(8) : important.prefix(16)))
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
            (json["cmd"] ?? json["command"]) as? String,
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

    private struct ToolCall: Sendable {
        let name: String
        let timestamp: Date?
        let input: String?
        let source: String
    }
}
