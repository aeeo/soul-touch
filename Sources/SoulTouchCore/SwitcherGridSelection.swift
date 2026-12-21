import Foundation

/// 网格里的二维选中位置：横向换窗口，纵向换应用。
///
/// 进度由手势识别器按屏幕绝对轴给出（毫米 / 步长，带符号），这里只把它换成网格坐标，
/// 不依赖 AppKit，可单独测试。越界时按 `wrap` 夹住或环绕。
///
/// 方向约定：选中框跟着手指走。`horizontal` 正值 = 手指向右 → 列号增大；
/// `vertical` 正值 = 手指向上（MultitouchSupport 的 y 轴向上）→ 行号减小。
public struct SwitcherGridSelection {
    public private(set) var row: Double = 0
    public private(set) var column: Double = 0
    private var lastHorizontal: Double = 0
    private var lastVertical: Double = 0

    public init() {}

    /// 用累计进度更新位置。
    ///
    /// - Parameter rowWidths: 每行实际列数；分组网格各行不等宽，环绕与夹取按目标行宽度算。
    /// - Parameter wrap: 首尾环绕；关闭时越界夹住。
    @discardableResult
    public mutating func update(
        horizontal: Double,
        vertical: Double,
        rowWidths: [Int],
        wrap: Bool = false
    ) -> (row: Int, column: Int) {
        guard !rowWidths.isEmpty else {
            row = 0
            column = 0
            lastHorizontal = horizontal
            lastVertical = vertical
            return (0, 0)
        }

        // y 轴向上为正，网格行号向下递增，所以这里取减。
        let nextRow = row - (vertical - lastVertical)
        row = wrap
            ? positiveMod(nextRow, Double(rowWidths.count))
            : clamp(nextRow, upper: Double(rowWidths.count - 1))
        let resolvedRow = wrappedIndex(index(row), count: rowWidths.count)
        // 横向步进落到目标行后，再按目标行的实际宽度环绕或夹取。
        let targetWidth = max(1, rowWidths[resolvedRow])
        let nextColumn = column + (horizontal - lastHorizontal)
        column = wrap
            ? positiveMod(nextColumn, Double(targetWidth))
            : clamp(nextColumn, upper: Double(targetWidth - 1))
        lastHorizontal = horizontal
        lastVertical = vertical
        return (resolvedRow, wrappedIndex(index(column), count: targetWidth))
    }

    /// 卡片刷新后同步选中格到新的落点，不改变进度基线。
    public mutating func sync(row: Int, column: Int, rowCount: Int, columnCount: Int) {
        guard rowCount > 0, columnCount > 0 else {
            self.row = 0
            self.column = 0
            return
        }
        self.row = Double(min(max(row, 0), rowCount - 1))
        self.column = Double(min(max(column, 0), columnCount - 1))
    }

    private func positiveMod(_ value: Double, _ modulus: Double) -> Double {
        guard modulus > 0 else { return 0 }
        let result = value.truncatingRemainder(dividingBy: modulus)
        return result >= 0 ? result : result + modulus
    }

    private func clamp(_ value: Double, upper: Double) -> Double {
        min(max(value, 0), upper)
    }

    /// 小数进度四舍五入后不能指到网格外；越过末端时停在最后一个格子。
    private func wrappedIndex(_ value: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(value, 0), count - 1)
    }

    public var indexRow: Int { index(row) }
    public var indexColumn: Int { index(column) }

    private func index(_ value: Double) -> Int {
        Int(value.rounded())
    }
}
