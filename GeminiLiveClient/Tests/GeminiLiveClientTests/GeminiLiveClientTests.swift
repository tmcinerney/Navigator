import XCTest
@testable import GeminiLiveClient

final class GeminiLiveClientTests: XCTestCase {
    func testVersionExists() {
        XCTAssertFalse(GeminiLiveClientVersion.current.isEmpty)
    }
}
