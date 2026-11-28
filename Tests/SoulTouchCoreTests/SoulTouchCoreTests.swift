import XCTest
import SoulTouchCore

final class SoulTouchCoreTests: XCTestCase {
    func testVersionIsNotEmpty() {
        XCTAssertFalse(SoulTouchCore.version.isEmpty)
    }
}