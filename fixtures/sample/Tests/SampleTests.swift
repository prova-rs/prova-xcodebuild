import XCTest

/// Deliberately mixed: the plugin has to decode a green case, a red one with its message, and a
/// skip. A fixture where everything passes could not prove that failures survive the round trip
/// through xcresult — which is the only reason the decoder exists.
final class SampleTests: XCTestCase {
    func testPasses() {
        XCTAssertEqual(1 + 1, 2)
    }

    func testFails() {
        XCTFail("failing on purpose so the decoder has something to find")
    }

    func testSkips() throws {
        throw XCTSkip("skipped on purpose")
    }
}
