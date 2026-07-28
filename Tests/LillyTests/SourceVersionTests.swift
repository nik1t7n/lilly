import XCTest
@testable import Lilly

final class SourceVersionTests: XCTestCase {
    func testSemanticVersionOrdering() throws {
        let versions = ["v1.0.0", "v0.9.9", "v1.0.0-beta.2", "v1.0.0-beta.10", "v1.1.0"]
            .compactMap(SourceVersion.init)
            .sorted()
        XCTAssertEqual(versions.first, SourceVersion("v0.9.9"))
        XCTAssertEqual(versions.last, SourceVersion("v1.1.0"))
        XCTAssertLessThan(try XCTUnwrap(SourceVersion("v1.0.0-beta.2")), try XCTUnwrap(SourceVersion("v1.0.0-beta.10")))
        XCTAssertLessThan(try XCTUnwrap(SourceVersion("v1.0.0-beta.10")), try XCTUnwrap(SourceVersion("v1.0.0")))
        XCTAssertNil(SourceVersion("main"))
        XCTAssertNil(SourceVersion("v1.0"))
        XCTAssertNil(SourceVersion("v1.0.0-"))
    }
}
