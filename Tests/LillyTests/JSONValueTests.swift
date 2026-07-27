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
    }

    func testEvidenceReducerBoundsLargeRealSession() async throws {
        let repository = SessionRepository()
        let sessions = try await repository.load(codexHome: "/Users/nik1t7n/.codex")
        let session = try XCTUnwrap(sessions.first { $0.title == "GSO" && ($0.fileSize ?? 0) > 100_000_000 })
        let report = try await SessionScanner().scan(path: session.rolloutPath)
        let evidence = EvidenceReducer().reduce(report)
        let characters = evidence.reduce(0) { $0 + $1.count }

        XCTAssertFalse(evidence.isEmpty)
        XCTAssertLessThanOrEqual(characters, 540_000)
        XCTAssertTrue(evidence.contains { $0.contains("kind: message") && $0.contains("role: user") })
        XCTAssertTrue(evidence.contains { $0.contains("kind: tool_evidence") })
    }
}
