import Foundation

/// 交给切换器视图的布局参数：配置 + 当前屏幕尺寸。
///
/// 行列上限要按屏幕算，所以视图不能只拿配置，必须同时知道画在哪块屏上。
public struct SwitcherLayout: Equatable {
    public var config: SwitcherConfig
    public var metrics: SwitcherMetrics
    public var groupByApp: Bool
    public var columns: Int
    public var rows: Int
    public var screenSize: (width: Double, height: Double)

    public init(
        config: SwitcherConfig,
        screenSize: (width: Double, height: Double)
    ) {
        self.config = config
        self.metrics = SwitcherMetrics(cardSize: config.cardSize, showTitles: config.showTitles)
        self.groupByApp = config.groupByApp
        self.columns = config.columns
        self.rows = config.rows
        self.screenSize = screenSize
    }

    /// 实际可见列数：用户配的与屏幕上限取小。
    public var visibleColumns: Int {
        metrics.visibleColumns(requested: columns, screenWidth: screenSize.width)
    }

    /// 实际可见行数：用户配的与屏幕上限取小。
    public var visibleRows: Int {
        metrics.visibleRows(requested: rows, screenHeight: screenSize.height)
    }

    /// 是否多行；多行时面板固定垂直居中，不再需要纵向位置。
    public var isMultiRow: Bool { visibleRows > 1 }

    /// 按当前网格与可见上限取实际绘制行列；空网格也保留 1×1 的底。
    public func viewport(rowCount: Int, columnCount: Int) -> (columns: Int, rows: Int) {
        (
            columns: max(1, min(visibleColumns, max(1, columnCount))),
            rows: max(1, min(visibleRows, max(1, rowCount)))
        )
    }

    public static func == (lhs: SwitcherLayout, rhs: SwitcherLayout) -> Bool {
        lhs.config == rhs.config
            && lhs.metrics == rhs.metrics
            && lhs.groupByApp == rhs.groupByApp
            && lhs.columns == rhs.columns
            && lhs.rows == rhs.rows
            && lhs.screenSize == rhs.screenSize
    }
}
