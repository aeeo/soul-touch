import XCTest
@testable import SoulTouchCore

/// 二维导航：横向换窗口、纵向换应用。
final class SwitcherGridSelectionTests: XCTestCase {
    func testHorizontalProgressMovesColumnsOnly() {
        var selection = SwitcherGridSelection()
        let position = selection.update(horizontal: 1, vertical: 0, rowWidths: [4, 4, 4])
        XCTAssertEqual(position.row, 0, "横向滑动不换行")
        XCTAssertEqual(position.column, 1)
    }

    func testVerticalProgressMovesRowsOnly() {
        var selection = SwitcherGridSelection()
        // 手指向上为正 → 选中框往上走一行（行号减小）；这里反向滑动 2 格。
        let position = selection.update(horizontal: 0, vertical: -2, rowWidths: [4, 4, 4])
        XCTAssertEqual(position.row, 2, "纵向滑动换应用")
        XCTAssertEqual(position.column, 0)
    }

    func testBothAxesMoveIndependently() {
        var selection = SwitcherGridSelection()
        _ = selection.update(horizontal: 1, vertical: -1, rowWidths: [4, 4, 4, 4])
        XCTAssertEqual(selection.indexRow, 1)
        XCTAssertEqual(selection.indexColumn, 1)
    }

    func testClampsAtEdgesWithoutWrapping() {
        var selection = SwitcherGridSelection()
        let position = selection.update(horizontal: 99, vertical: -99, rowWidths: [4, 4, 4])
        XCTAssertEqual(position.row, 2, "上界夹住")
        XCTAssertEqual(position.column, 3)

        let back = selection.update(horizontal: -99, vertical: 99, rowWidths: [4, 4, 4])
        XCTAssertEqual(back.row, 0, "下界夹住")
        XCTAssertEqual(back.column, 0)
    }

    func testProgressIsRelativeNotAbsolute() {
        var selection = SwitcherGridSelection()
        _ = selection.update(horizontal: 2, vertical: 0, rowWidths: [5, 5, 5])
        // 进度回到 2（与上次相同）时位置不再变化。
        let same = selection.update(horizontal: 2, vertical: 0, rowWidths: [5, 5, 5])
        XCTAssertEqual(same.column, 2)

        // 进度继续增加 1 格，位置只前进 1 格。
        let next = selection.update(horizontal: 3, vertical: 0, rowWidths: [5, 5, 5])
        XCTAssertEqual(next.column, 3)
    }

    func testSyncRepositionsWithoutChangingProgressBaseline() {
        var selection = SwitcherGridSelection()
        _ = selection.update(horizontal: 2, vertical: 0, rowWidths: [4, 4, 4])
        selection.sync(row: 2, column: 1, rowCount: 3, columnCount: 4)
        XCTAssertEqual(selection.indexRow, 2)
        XCTAssertEqual(selection.indexColumn, 1)

        let same = selection.update(horizontal: 2, vertical: 0, rowWidths: [4, 4, 4])
        XCTAssertEqual(same.row, 2)
        XCTAssertEqual(same.column, 1, "同步位置不改变上次进度，下一次增量从新格起算")
    }

    func testLeftwardProgressMovesSelectionBoxLeft() {
        var selection = SwitcherGridSelection()
        _ = selection.update(horizontal: 2, vertical: 0, rowWidths: [4, 4, 4])
        let back = selection.update(horizontal: 1, vertical: 0, rowWidths: [4, 4, 4])
        XCTAssertEqual(back.column, 1, "选中框跟着手指向左")
    }

    // MARK: - 各行不等宽（分组后的真实形状）

    func testShortRowWrapsLeftWithinItsOwnWidth() {
        var selection = SwitcherGridSelection()
        let widths = [5, 2]
        let start = selection.update(horizontal: 0, vertical: -1, rowWidths: widths, wrap: true)
        XCTAssertEqual(start.row, 1)
        XCTAssertEqual(start.column, 0)

        let left = selection.update(horizontal: -1, vertical: -1, rowWidths: widths, wrap: true)
        XCTAssertEqual(left.row, 1)
        XCTAssertEqual(left.column, 1, "窄行向左越界按本行宽度绕到末尾")

        let right = selection.update(horizontal: 0, vertical: -1, rowWidths: widths, wrap: true)
        XCTAssertEqual(right.row, 1)
        XCTAssertEqual(right.column, 0, "再向右一格回到行首")
    }

    func testShortRowClampsWithoutWrap() {
        var selection = SwitcherGridSelection()
        let widths = [5, 2]
        _ = selection.update(horizontal: 0, vertical: -1, rowWidths: widths, wrap: false)

        let left = selection.update(horizontal: -1, vertical: -1, rowWidths: widths, wrap: false)
        XCTAssertEqual(left.column, 0, "关闭环绕时窄行左边界夹住")

        let right = selection.update(horizontal: 1, vertical: -1, rowWidths: widths, wrap: false)
        XCTAssertEqual(right.column, 1)

        let beyond = selection.update(horizontal: 2, vertical: -1, rowWidths: widths, wrap: false)
        XCTAssertEqual(beyond.column, 1, "关闭环绕时窄行右边界夹住")
    }

    func testMovingToNarrowerRowUsesTargetRowWidth() {
        var clamped = SwitcherGridSelection()
        _ = clamped.update(horizontal: 4, vertical: 0, rowWidths: [5, 2], wrap: false)
        let clampedDown = clamped.update(horizontal: 4, vertical: -1, rowWidths: [5, 2], wrap: false)
        XCTAssertEqual(clampedDown.row, 1)
        XCTAssertEqual(clampedDown.column, 1, "换到窄行时列按目标行夹住")

        var wrapped = SwitcherGridSelection()
        _ = wrapped.update(horizontal: 4, vertical: 0, rowWidths: [5, 2], wrap: true)
        let wrappedDown = wrapped.update(horizontal: 4, vertical: -1, rowWidths: [5, 2], wrap: true)
        XCTAssertEqual(wrappedDown.row, 1)
        XCTAssertEqual(wrappedDown.column, 0, "换到窄行时列按目标行宽度环绕")
    }

    func testRaggedGridNavigationResolvesWindows() {
        let windows = (0..<5).map {
            WindowItem(id: UInt32($0 + 1), pid: 10, appName: "A", title: "A\($0)")
        } + (0..<2).map {
            WindowItem(id: UInt32($0 + 6), pid: 20, appName: "B", title: "B\($0)")
        }
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 7)
        XCTAssertEqual(grid.rowWidths, [5, 2])

        var selection = SwitcherGridSelection()
        let row1 = selection.update(
            horizontal: 0,
            vertical: -1,
            rowWidths: grid.rowWidths,
            wrap: true
        )
        XCTAssertEqual(row1.row, 1)
        XCTAssertEqual(grid.index(row: row1.row, column: row1.column), 5, "落到 B 的第一个窗口")

        let left = selection.update(
            horizontal: -1,
            vertical: -1,
            rowWidths: grid.rowWidths,
            wrap: true
        )
        XCTAssertEqual(left.row, 1)
        XCTAssertEqual(grid.index(row: left.row, column: left.column), 6, "向左绕到 B 的最后一个窗口")
    }

    func testEmptyGridStaysAtOrigin() {
        var selection = SwitcherGridSelection()
        let position = selection.update(horizontal: 3, vertical: 3, rowWidths: [])
        XCTAssertEqual(position.row, 0)
        XCTAssertEqual(position.column, 0)
    }

    func testSingleCellGridCannotMove() {
        var selection = SwitcherGridSelection()
        let position = selection.update(horizontal: 5, vertical: 5, rowWidths: [1])
        XCTAssertEqual(position.row, 0)
        XCTAssertEqual(position.column, 0)
    }

    // MARK: - 首尾环绕

    func testWrapMovesPastTheEndBackToTheStart() {
        var selection = SwitcherGridSelection()
        _ = selection.update(horizontal: 0, vertical: 0, rowWidths: [3, 3, 3], wrap: true)
        let position = selection.update(horizontal: 4, vertical: 0, rowWidths: [3, 3, 3], wrap: true)
        XCTAssertEqual(position.column, 1, "越过末尾后回到开头继续数")
    }

    func testWrapMovesBeforeTheStartToTheEnd() {
        var selection = SwitcherGridSelection()
        let position = selection.update(horizontal: -1, vertical: 0, rowWidths: [3, 3, 3], wrap: true)
        XCTAssertEqual(position.column, 2, "越过开头后回到末尾")
    }

    func testWrapAppliesToRowsToo() {
        var selection = SwitcherGridSelection()
        // 手指向上为正 → 行号减小；环绕后从第一行绕到最后一行。
        let position = selection.update(horizontal: 0, vertical: 1, rowWidths: [3, 3, 3], wrap: true)
        XCTAssertEqual(position.row, 2)
    }

    func testWrapOffStillClamps() {
        var selection = SwitcherGridSelection()
        let position = selection.update(horizontal: 4, vertical: 0, rowWidths: [3, 3, 3], wrap: false)
        XCTAssertEqual(position.column, 2, "不环绕时夹在边界")
    }
}
