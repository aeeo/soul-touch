import XCTest
@testable import SoulTouchCore

/// 网格排布与可见行列上限。数字用 14 寸 MacBook（1512×982）验算。
final class SwitcherGridTests: XCTestCase {
    private func window(_ id: UInt32, pid: Int32, app: String) -> WindowItem {
        WindowItem(id: id, pid: pid, appName: app, title: "\(app) \(id)")
    }

    func testGroupByAppPutsEachAppOnItsOwnRow() {
        let windows = [
            window(1, pid: 10, app: "A"),
            window(2, pid: 20, app: "B"),
            window(3, pid: 10, app: "A"),
        ]
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 7)

        XCTAssertEqual(grid.rowCount, 2)
        XCTAssertEqual(grid.index(row: 0, column: 0), 0, "A 的第一个窗口在左上角")
        XCTAssertEqual(grid.index(row: 0, column: 1), 2, "A 的第二个窗口同行")
        XCTAssertEqual(grid.index(row: 1, column: 0), 1, "B 独占下一行")
        XCTAssertEqual(grid.columnCount(inRow: 0), 2)
        XCTAssertEqual(grid.columnCount(inRow: 1), 1)
    }

    func testFirstCellIsMostRecentWindow() {
        let windows = [
            window(9, pid: 1, app: "X"),
            window(8, pid: 2, app: "Y"),
        ]
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 7)
        XCTAssertEqual(grid.cells.first?.index, 0, "输入顺序第一个就是最近点过的，落在左上角")
    }

    func testUngroupedFlowsAcrossRows() {
        let windows = (0..<5).map { window(UInt32($0), pid: 1, app: "A") }
        let grid = SwitcherGrid(windows: windows, groupByApp: false, columns: 3)

        XCTAssertEqual(grid.rowCount, 2)
        XCTAssertEqual(grid.index(row: 0, column: 0), 0)
        XCTAssertEqual(grid.index(row: 0, column: 2), 2)
        XCTAssertEqual(grid.index(row: 1, column: 0), 3)
        XCTAssertEqual(grid.columnCount(inRow: 1), 2)
    }

    func testAppWithMoreWindowsThanColumnsStaysOnOneRow() {
        let windows = (0..<5).map { window(UInt32($0), pid: 7, app: "A") }
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 2)

        XCTAssertEqual(grid.rowCount, 1, "同一应用只占一行，超过可见列靠横向滚动")
        XCTAssertEqual(grid.columnCount, 5)
        XCTAssertEqual(grid.index(row: 0, column: 4), 4)
        XCTAssertEqual(grid.columnCount(inRow: 0), 5)
        XCTAssertNil(grid.index(row: 1, column: 0))
    }

    func testGroupedRowsStayWholeWhenAnotherAppFollows() {
        let windows = [
            window(1, pid: 7, app: "A"),
            window(2, pid: 8, app: "B"),
            window(3, pid: 7, app: "A"),
            window(4, pid: 7, app: "A"),
        ]
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 2)

        XCTAssertEqual(grid.rowCount, 2)
        XCTAssertEqual(grid.index(row: 0, column: 2), 3, "A 的第三个窗口仍在 A 行")
        XCTAssertEqual(grid.index(row: 1, column: 0), 1, "B 另起一行，不被 A 挤走")
    }

    func testClampedScrollKeepsSelectionVisible() {
        XCTAssertEqual(
            SwitcherGrid.clampedScroll(0, selected: 4, visible: 3, total: 6),
            2
        )
        XCTAssertEqual(
            SwitcherGrid.clampedScroll(5, selected: 0, visible: 3, total: 6),
            0
        )
        XCTAssertEqual(
            SwitcherGrid.clampedScroll(-2, selected: 0, visible: 3, total: 6),
            0
        )
        XCTAssertEqual(
            SwitcherGrid.clampedScroll(2, selected: 5, visible: 3, total: 6),
            3
        )
    }

    func testViewportShrinksToActualGrid() {
        let layout = SwitcherLayout(config: SwitcherConfig(), screenSize: (1512, 982))
        let viewport = layout.viewport(rowCount: 1, columnCount: 3)
        XCTAssertEqual(viewport.columns, 3)
        XCTAssertEqual(viewport.rows, 1)

        let empty = layout.viewport(rowCount: 0, columnCount: 0)
        XCTAssertEqual(empty.columns, 1)
        XCTAssertEqual(empty.rows, 1)
    }

    func testEmptyWindowsProduceEmptyGrid() {
        let grid = SwitcherGrid(windows: [], groupByApp: true, columns: 7)
        XCTAssertTrue(grid.isEmpty)
        XCTAssertEqual(grid.rowCount, 0)
        XCTAssertNil(grid.index(row: 0, column: 0))
    }

    // MARK: - 各行不等宽（分组后的真实形状）

    func testRaggedRowsReportTheirOwnWidth() {
        // A 有 3 个窗口，B 只有 1 个：最宽 3 列，但 B 那行只有 1 列。
        let windows = [
            window(1, pid: 10, app: "A"),
            window(2, pid: 20, app: "B"),
            window(3, pid: 10, app: "A"),
            window(4, pid: 10, app: "A"),
        ]
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 7)

        XCTAssertEqual(grid.columnCount, 3, "最宽的一行有 3 列")
        XCTAssertEqual(grid.columnCount(inRow: 0), 3)
        XCTAssertEqual(grid.columnCount(inRow: 1), 1, "B 那行只有 1 列")
        XCTAssertNil(grid.index(row: 1, column: 1), "越界的格子必须返回 nil，不能悄悄指向别处")
        XCTAssertNil(grid.index(row: 1, column: 2))
    }

    func testMovingToShorterRowStillResolvesAWindow() {
        // 从宽行换到窄行时，调用方按目标行宽度夹列就能落点；
        // 这条覆盖的是挡 2 的成因：直接用最宽列数取下标会落空。
        let windows = [
            window(1, pid: 10, app: "A"),
            window(2, pid: 20, app: "B"),
            window(3, pid: 10, app: "A"),
        ]
        let grid = SwitcherGrid(windows: windows, groupByApp: true, columns: 7)

        // 在 A 行横滑到 column 1（合法），再纵滑到 B 行。
        XCTAssertEqual(grid.index(row: 0, column: 1), 2)
        let rowWidth = grid.columnCount(inRow: 1)
        let clamped = min(1, rowWidth - 1)
        XCTAssertEqual(clamped, 0, "B 行只有 1 列，列号夹到 0")
        XCTAssertEqual(grid.index(row: 1, column: clamped), 1, "仍能落到 B 的窗口")
    }

    // MARK: - 可见行列上限

    func testVisibleColumnsAndRowsMatchScreenEightyAndSeventy() {
        // 1512×982 屏幕，中档卡片 168×105 + 标题行 26
        let metrics = SwitcherMetrics(cardSize: .medium, showTitles: true)
        XCTAssertEqual(metrics.cellHeight, 131, "105 缩略图 + 6 间距 + 20 标题")

        // 宽：1512×80% − 内边距 36 = 1173.6；格子步长 168+16=184 → 放得下 6 列
        // 高：982×70% − 内边距 36 = 651.4；格子步长 131+16=147 → 放得下 4 行
        let cols = metrics.maxColumns(screenWidth: 1512)
        let rows = metrics.maxRows(screenHeight: 982)
        XCTAssertEqual(cols, 6)
        XCTAssertEqual(rows, 4)
    }

    func testSmallerCardsFitMoreRowsAndColumns() {
        let small = SwitcherMetrics(cardSize: .small, showTitles: true)
        let medium = SwitcherMetrics(cardSize: .medium, showTitles: true)
        XCTAssertGreaterThan(small.maxColumns(screenWidth: 1512), medium.maxColumns(screenWidth: 1512))
        XCTAssertGreaterThan(small.maxRows(screenHeight: 982), medium.maxRows(screenHeight: 982))
    }

    func testRequestedRowsAndColumnsAreClampedByScreen() {
        let metrics = SwitcherMetrics(cardSize: .large, showTitles: true)
        XCTAssertEqual(metrics.visibleColumns(requested: 12, screenWidth: 1512), metrics.maxColumns(screenWidth: 1512))
        XCTAssertEqual(metrics.visibleRows(requested: 8, screenHeight: 982), metrics.maxRows(screenHeight: 982))
        XCTAssertEqual(metrics.visibleColumns(requested: 1, screenWidth: 1512), 1, "不超过上限时按用户配的来")
    }

    func testHidingTitlesFreesVerticalSpace() {
        let shown = SwitcherMetrics(cardSize: .medium, showTitles: true)
        let hidden = SwitcherMetrics(cardSize: .medium, showTitles: false)
        XCTAssertEqual(shown.cellHeight, 131)
        XCTAssertEqual(hidden.cellHeight, 105)
        XCTAssertGreaterThanOrEqual(hidden.maxRows(screenHeight: 982), shown.maxRows(screenHeight: 982))
    }

    func testGlassFitsWithinScreenRatio() {
        let metrics = SwitcherMetrics(cardSize: .medium, showTitles: true)
        let cols = metrics.visibleColumns(requested: 7, screenWidth: 1512)
        let rows = metrics.visibleRows(requested: 4, screenHeight: 982)
        let canvas = metrics.canvasSize(columns: cols, rows: rows)
        XCTAssertLessThanOrEqual(canvas.width, 1512 * 0.8 + SwitcherMetrics.cardGap + 1)
        XCTAssertLessThanOrEqual(canvas.height, 982 * 0.7 + SwitcherMetrics.cardGap + 1)
    }
}
