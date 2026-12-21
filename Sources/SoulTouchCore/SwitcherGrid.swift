import Foundation

/// 切换器网格的纯逻辑：把窗口排成行列，并回答「哪个下标在哪一行哪一列」。
///
/// 不依赖 AppKit / AX，布局与二维导航都只读这里。分组时每行一个应用，
/// 应用的窗口按输入顺序横向铺开；不分组时按列数依次折行。
public struct SwitcherGrid: Equatable {
    /// 一个窗口在网格里的位置。`index` 指向扁平窗口数组。
    public struct Cell: Equatable {
        public var index: Int
        public var row: Int
        public var column: Int

        public init(index: Int, row: Int, column: Int) {
            self.index = index
            self.row = row
            self.column = column
        }
    }

    public private(set) var cells: [Cell] = []
    /// 总行数（分组时 = 应用数）。
    public private(set) var rowCount: Int = 0
    /// 最宽的一行有多少列。
    public private(set) var columnCount: Int = 0

    public init() {}

    /// 按应用分组或按列数折行排布。
    ///
    /// - Parameters:
    ///   - windows: 已按「最近点过在前」排好序的窗口。
    ///   - groupByApp: true 时每行一个应用；false 时按 `columns` 折行。
    ///   - columns: 不分组时每行的列数；分组时忽略，每行至少一个应用的全部窗口，
    ///     超过可见列的部分由视图横向滚动。
    public init(windows: [WindowItem], groupByApp: Bool, columns: Int) {
        var cells: [Cell] = []
        var row = 0
        var column = 0
        var widest = 0

        if groupByApp {
            // 输入顺序即最近点过的顺序，所以应用的首次出现顺序就是行的顺序。
            var order: [Int32] = []
            var byPID: [Int32: [Int]] = [:]
            for (index, window) in windows.enumerated() {
                if byPID[window.pid] == nil {
                    order.append(window.pid)
                    byPID[window.pid] = []
                }
                byPID[window.pid]?.append(index)
            }
            for pid in order {
                let indices = byPID[pid] ?? []
                for (column, index) in indices.enumerated() {
                    cells.append(Cell(index: index, row: row, column: column))
                }
                widest = max(widest, indices.count)
                row += 1
            }
            rowCount = order.count
        } else {
            let limit = max(1, columns)
            for index in windows.indices {
                cells.append(Cell(index: index, row: row, column: column))
                column += 1
                if column == limit {
                    row += 1
                    column = 0
                }
            }
            widest = min(limit, max(1, windows.count))
            rowCount = windows.isEmpty ? 0 : (column == 0 ? row : row + 1)
        }

        self.cells = cells
        self.columnCount = widest
    }

    public var isEmpty: Bool { cells.isEmpty }

    /// 每行实际列数。分组网格各行不等宽，二维导航按目标行宽夹取或环绕。
    public var rowWidths: [Int] {
        guard rowCount > 0 else { return [] }
        return (0..<rowCount).map { columnCount(inRow: $0) }
    }

    /// 该行实际有多少列（各行长度可以不同）。
    public func columnCount(inRow row: Int) -> Int {
        cells.filter { $0.row == row }.count
    }

    public func cell(at index: Int) -> Cell? {
        cells.first { $0.index == index }
    }

    public func index(row: Int, column: Int) -> Int? {
        cells.first { $0.row == row && $0.column == column }?.index
    }

    /// 网格下标 → 扁平下标。越界返回 nil，由调用方决定夹住还是环绕。
    public func flatIndex(row: Int, column: Int) -> Int? {
        index(row: row, column: column)
    }

    /// 把网格滚动偏移夹到合法范围，并保证选中格留在可见范围内。行、列共用一套算法。
    public static func clampedScroll(
        _ raw: Double,
        selected: Int,
        visible: Int,
        total: Int
    ) -> Double {
        let visible = max(1, visible)
        let total = max(1, total)
        let maxOffset = max(0, total - visible)
        var offset = min(max(raw, 0), Double(maxOffset))
        let selected = min(max(selected, 0), total - 1)
        if Double(selected) < offset {
            offset = Double(selected)
        } else if Double(selected) > offset + Double(visible - 1) {
            offset = Double(selected - visible + 1)
        }
        return min(max(offset, 0), Double(maxOffset))
    }
}
