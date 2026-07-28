import XCTest
@testable import Lilly

final class JSONValueTests: XCTestCase {
    func testRoundTrip() throws {
        let value: JSONValue = .object([
            "thread": .object(["id": .string("abc")]),
            "count": .number(2),
            "ok": .bool(true)
        ])
        let encoded = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: encoded), value)
        XCTAssertEqual(value["thread"]?["id"]?.stringValue, "abc")
    }

    func testRealCodexConnectionAndStateDBList() async throws {
        let server = CodexAppServer()
        try await server.start()
        let account = try await server.account()
        XCTAssertNotNil(account["requiresOpenaiAuth"])

        let threads = try await server.listThreads(limit: 5)
        XCTAssertFalse(threads["data"]?.arrayValue?.isEmpty ?? true)
        let models = try await server.models()
        XCTAssertFalse(models.isEmpty)
        XCTAssertTrue(models.allSatisfy { !$0.efforts.isEmpty })
        XCTAssertTrue(models.allSatisfy { model in model.efforts.contains { $0.id == model.defaultEffort } })
        let codexHome = await server.codexHome
        XCTAssertNotNil(codexHome)
        await server.shutdown()
    }

    func testScannerOnSmallestRealSession() async throws {
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: "/Users/nik1t7n/.codex")
        let session = try XCTUnwrap(
            sessions.filter { ($0.fileSize ?? 0) > 0 }.min { ($0.fileSize ?? .max) < ($1.fileSize ?? .max) }
        )
        let report = try await SessionScanner().scan(path: session.rolloutPath)
        XCTAssertGreaterThan(report.totalRecords, 0)
        XCTAssertEqual(report.sourceSize, session.fileSize)
        XCTAssertFalse(report.categories.isEmpty)

        let cached = try await SessionScanner().scan(path: session.rolloutPath)
        XCTAssertEqual(cached.scanGeneration, report.scanGeneration)
        XCTAssertEqual(cached.fileDigest, report.fileDigest)
        XCTAssertEqual(cached.totalRecords, report.totalRecords)
        XCTAssertEqual(cached.categories, report.categories)
        XCTAssertEqual(cached.statistics, report.statistics)
        XCTAssertLessThanOrEqual(report.statistics.requestPoints.count, 2_048)
    }

    func testEvidenceReducerBoundsLargeRealSession() async throws {
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: "/Users/nik1t7n/.codex")
        let session = try XCTUnwrap(
            sessions.filter { ($0.fileSize ?? 0) > 100_000_000 }.max { ($0.fileSize ?? 0) < ($1.fileSize ?? 0) }
        )
        let report = try await SessionScanner().scan(path: session.rolloutPath)
        let evidence = EvidenceReducer().reduce(report)
        let characters = evidence.reduce(0) { $0 + $1.text.count }

        XCTAssertFalse(evidence.isEmpty)
        XCTAssertLessThanOrEqual(characters, 540_000)
        XCTAssertTrue(evidence.contains { $0.text.contains("kind: message") && $0.text.contains("role: user") })
        XCTAssertTrue(evidence.contains { $0.text.contains("kind: tool_evidence") })

        let points = report.statistics.requestPoints
        if points.count >= 2 {
            let before = points[0]
            let after = points[1]
            let midpoint = before.lastSequence + (after.lastSequence - before.lastSequence) / 2
            XCTAssertEqual(nearestStatisticsPoint(to: midpoint, in: points), before)
        }
    }

    func testIncrementalScannerAppendsOnlyNewBytesFromRealSession() async throws {
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: "/Users/nik1t7n/.codex")
            .filter { ($0.fileSize ?? 0) > 1_024 }
            .sorted { ($0.fileSize ?? .max) < ($1.fileSize ?? .max) }
        let source = try XCTUnwrap(sessions.first)
        let data = try Data(contentsOf: URL(fileURLWithPath: source.rolloutPath))
        let midpoint = data.startIndex + data.count / 2
        let split = try XCTUnwrap(data[..<midpoint].lastIndex(of: 0x0A).map { $0 + 1 })

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let incrementalURL = root.appendingPathComponent("incremental.jsonl")
        try Data(data[..<split]).write(to: incrementalURL)

        let scanner = SessionScanner(cacheRoot: root.appendingPathComponent("cache", isDirectory: true))
        let first = try await scanner.scan(path: incrementalURL.path)
        let handle = try FileHandle(forWritingTo: incrementalURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: data[split...])
        try handle.close()
        let incremental = try await scanner.scan(path: incrementalURL.path)

        let fullURL = root.appendingPathComponent("full.jsonl")
        try data.write(to: fullURL)
        let full = try await SessionScanner(cacheRoot: root.appendingPathComponent("full-cache", isDirectory: true))
            .scan(path: fullURL.path)

        XCTAssertEqual(incremental.scanGeneration, first.scanGeneration)
        XCTAssertEqual(incremental.totalRecords, full.totalRecords)
        XCTAssertEqual(incremental.categories, full.categories)
        XCTAssertEqual(Set(incremental.messages.map(\.id)), Set(full.messages.map(\.id)))
        XCTAssertEqual(Set(incremental.tools.map(\.id)), Set(full.tools.map(\.id)))
        XCTAssertEqual(incremental.statistics, full.statistics)
        XCTAssertLessThanOrEqual(incremental.statistics.requestPoints.count, 2_048)
    }
}
