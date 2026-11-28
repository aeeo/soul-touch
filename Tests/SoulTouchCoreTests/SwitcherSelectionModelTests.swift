import XCTest
import SoulTouchCore

final class SwitcherSelectionModelTests: XCTestCase {
    func testLeftBoundaryOvershootThenImmediateReverse() {
        var model = SwitcherSelectionModel()

        // 从 0 向右过冲 3 格（右滑 progress 为正，position 想变负）。
        XCTAssertEqual(model.update(progress: 3.0, count: 5, wrap: false), 0)
        XCTAssertEqual(model.position, 0, accuracy: 0.0001)

        // 反向 0.2 格：即使 index 还是 0，position 必须立刻变成 0.2。
        XCTAssertEqual(model.update(progress: 2.8, count: 5, wrap: false), 0)
        XCTAssertEqual(model.position, 0.2, accuracy: 0.0001)
    }

    func testRightBoundaryOvershootThenImmediateReverse() {
        var model = SwitcherSelectionModel(position: 4, lastProgress: 0)

        // 到最右边界后继续左滑 3 格。
        XCTAssertEqual(model.update(progress: -3.0, count: 5, wrap: false), 4)
        XCTAssertEqual(model.position, 4, accuracy: 0.0001)

        // 反向 0.2 格：index 仍为 4，但 position 立刻变 3.8。
        XCTAssertEqual(model.update(progress: -2.8, count: 5, wrap: false), 4)
        XCTAssertEqual(model.position, 3.8, accuracy: 0.0001)
    }

    func testWrapUsesPositiveModuloAndDoesNotClamp() {
        var model = SwitcherSelectionModel()

        XCTAssertEqual(model.update(progress: -1.4, count: 5, wrap: true), 1)
        XCTAssertEqual(model.position, 1.4, accuracy: 0.0001)

        XCTAssertEqual(model.update(progress: -4.9, count: 5, wrap: true), 0)
        XCTAssertEqual(model.position, 4.9, accuracy: 0.0001)

        var negative = SwitcherSelectionModel()
        XCTAssertEqual(negative.update(progress: 1.2, count: 5, wrap: true), 4)
        XCTAssertEqual(negative.position, -1.2, accuracy: 0.0001)
    }

    func testIndexRoundsToNearestCard() {
        var model = SwitcherSelectionModel()

        XCTAssertEqual(model.update(progress: -0.49, count: 3, wrap: false), 0)
        XCTAssertEqual(model.update(progress: -0.51, count: 3, wrap: false), 1)
        XCTAssertEqual(model.update(progress: -1.51, count: 3, wrap: false), 2)
    }

    func testZeroCountIsSafe() {
        var model = SwitcherSelectionModel()
        XCTAssertEqual(model.update(progress: -2, count: 0, wrap: false), 0)
        XCTAssertEqual(model.index, 0)
        XCTAssertEqual(model.position, 0, accuracy: 0.0001)
    }
}