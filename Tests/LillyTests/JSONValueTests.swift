import XCTest
@testable import Lilly

final class JSONValueTests: XCTestCase {
    private func realCodexHome() throws -> String {
        guard ProcessInfo.processInfo.environment["LILLY_RUN_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("Set LILLY_RUN_INTEGRATION_TESTS=1 to run tests against a real local Codex installation.")
        }
        return ProcessInfo.processInfo.environment["CODEX_HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
    }

    func testSessionPathPolicyRejectsFilesOutsideCodexHome() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sessions = root.appendingPathComponent("sessions", isDirectory: true)
        let outsideRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = outsideRoot.appendingPathComponent("outside.jsonl")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideRoot, withIntermediateDirectories: true)
        try Data().write(to: outside)
        let symlink = sessions.appendingPathComponent("linked.jsonl")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outside)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outsideRoot)
        }

        XCTAssertEqual(
            try SessionPathPolicy.validatedPath(sessions.appendingPathComponent("rollout.jsonl").path, codexHome: root.path),
            sessions.appendingPathComponent("rollout.jsonl").path
        )
        XCTAssertThrowsError(try SessionPathPolicy.validatedPath(outside.path, codexHome: root.path))
        XCTAssertThrowsError(try SessionPathPolicy.validatedPath(symlink.path, codexHome: root.path))
        XCTAssertThrowsError(try SessionPathPolicy.validatedPath(sessions.appendingPathComponent("rollout.txt").path, codexHome: root.path))
    }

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
        _ = try realCodexHome()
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
        let codexHome = try realCodexHome()
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: codexHome)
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
        let codexHome = try realCodexHome()
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: codexHome)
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
        let codexHome = try realCodexHome()
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: codexHome)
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

    func testSecretRedactorRemovesCredentials() {
        let input = "Authorization: Bearer abcdefghijklmnopqrstuvwxyz password=hunter2-secret postgres://user:pass@db.example/app"
        let result = SecretRedactor().redact(input)

        XCTAssertGreaterThanOrEqual(result.replacements, 3)
        XCTAssertFalse(result.text.contains("abcdefghijklmnopqrstuvwxyz"))
        XCTAssertFalse(result.text.contains("hunter2-secret"))
        XCTAssertFalse(result.text.contains("user:pass"))
    }
}
