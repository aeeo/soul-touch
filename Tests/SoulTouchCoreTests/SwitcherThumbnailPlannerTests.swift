import XCTest
@testable import SoulTouchCore

final class SwitcherThumbnailPlannerTests: XCTestCase {
    func testMiddleSelectionReturnsFiveNeighbors() {
        XCTAssertEqual(SwitcherThumbnailPlanner.targets(selectedIndex: 3, count: 10), [1, 2, 3, 4, 5])
    }

    func testBoundariesAreClamped() {
        XCTAssertEqual(SwitcherThumbnailPlanner.targets(selectedIndex: 0, count: 10), [0, 1, 2])
        XCTAssertEqual(SwitcherThumbnailPlanner.targets(selectedIndex: 9, count: 10), [7, 8, 9])
        XCTAssertEqual(SwitcherThumbnailPlanner.targets(selectedIndex: 1, count: 3), [0, 1, 2])
    }

    func testEmptyAndOutOfRangeSelection() {
        XCTAssertEqual(SwitcherThumbnailPlanner.targets(selectedIndex: 0, count: 0), [])
        XCTAssertEqual(SwitcherThumbnailPlanner.targets(selectedIndex: 99, count: 4), [1, 2, 3])
    }

    func testWrapCrossesBothEnds() {
        XCTAssertEqual(
            SwitcherThumbnailPlanner.targets(selectedIndex: 0, count: 12, wrap: true),
            [10, 11, 0, 1, 2]
        )
        XCTAssertEqual(
            SwitcherThumbnailPlanner.targets(selectedIndex: 11, count: 12, wrap: true),
            [9, 10, 11, 0, 1]
        )
    }

    func testWrapDeduplicatesWhenCountBelowFive() {
        let targets = SwitcherThumbnailPlanner.targets(selectedIndex: 0, count: 3, wrap: true)
        XCTAssertEqual(targets, [1, 2, 0])
        XCTAssertEqual(Set(targets).count, 3)
    }

    func testWrapIndicesStayUniqueAndIncludeCircularNeighbors() {
        for count in 1...8 {
            for selected in 0..<count {
                let targets = SwitcherThumbnailPlanner.targets(
                    selectedIndex: selected,
                    count: count,
                    wrap: true
                )
                XCTAssertEqual(Set(targets).count, targets.count, "count=\(count) selected=\(selected)")
                XCTAssertEqual(targets.count, min(5, count), "count=\(count) selected=\(selected)")
                XCTAssertTrue(targets.contains(selected), "count=\(count) selected=\(selected)")
                for offset in [-2, -1, 1, 2] {
                    let neighbor = ((selected + offset) % count + count) % count
                    XCTAssertTrue(
                        targets.contains(neighbor),
                        "count=\(count) selected=\(selected) 缺少环形邻居 \(neighbor)"
                    )
                }
            }
        }
    }
}
