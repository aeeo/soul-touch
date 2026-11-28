import SoulTouchCore
import XCTest
@testable import SoulTouchApp

@MainActor
final class LiveTouchModelTests: XCTestCase {
    /// 抬指空帧不能留下永不过期的轨迹，否则 display link 会一直 60/120Hz 空转。
    func testEmptyFrameLetsDisplayLinkPauseAfterTrailFades() {
        let model = LiveTouchModel()
        model.update(.demo())
        XCTAssertTrue(model.tick())
        XCTAssertFalse(model.frame.scene.isEmpty)
        XCTAssertFalse(model.frame.trail.isEmpty)

        model.update(.empty)
        XCTAssertTrue(model.tick(), "刚抬指时还要让轨迹淡出")
        XCTAssertTrue(model.frame.scene.isEmpty)

        Thread.sleep(forTimeInterval: LiveTouchModel.trailDuration + 0.08)
        XCTAssertFalse(model.tick(), "轨迹过期后应让 link 暂停")
        XCTAssertTrue(model.frame.trail.isEmpty)
    }

    func testPreviewStaysStaticWithoutTicks() {
        let model = LiveTouchModel()
        model.showPreview(.demo())
        XCTAssertFalse(model.frame.scene.isEmpty)
        XCTAssertFalse(model.tick())
        XCTAssertFalse(model.frame.scene.isEmpty)
    }
}
