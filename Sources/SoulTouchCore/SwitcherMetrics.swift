import Foundation

/// 切换器卡片的尺寸档位与可见行列上限。纯逻辑，不依赖 AppKit。
///
/// 卡片高度含标题行：标题默认显示，占掉的高度必须算进排布，否则会挤掉窗口位置。
public struct SwitcherMetrics: Equatable {
    /// 画布四周留白，专门放卡片/玻璃的外阴影；面板本身不投影。
    public static let outerPadding: Double = 26
    public static let glassRadius: Double = 24
    public static let innerPadding: Double = 18
    public static let cardGap: Double = 16
    public static let cardRadius: Double = 12
    public static let captionGap: Double = 6
    public static let captionHeight: Double = 20
    public static let selectedScale: Double = 1.06
    public static let selectedLift: Double = 2

    /// 面板最多占屏幕宽度的比例。
    public static let maxWidthRatio: Double = 0.8
    /// 面板最多占屏幕高度的比例。
    public static let maxHeightRatio: Double = 0.7

    public var cardWidth: Double
    public var cardHeight: Double
    public var showTitles: Bool

    public init(cardSize: SwitcherCardSize, showTitles: Bool) {
        switch cardSize {
        case .small:
            cardWidth = 120
            cardHeight = 75
        case .medium:
            cardWidth = 168
            cardHeight = 105
        case .large:
            cardWidth = 224
            cardHeight = 140
        }
        self.showTitles = showTitles
    }

    /// 标题行额外占用的高度；不显示标题时为 0。
    public var titleHeight: Double {
        showTitles ? Self.captionGap + Self.captionHeight : 0
    }

    /// 单个卡片格子占的总高度（缩略图 + 标题行）。
    public var cellHeight: Double {
        cardHeight + titleHeight
    }

    /// 横向相邻格子的中心距离。
    public var pitchX: Double {
        cardWidth + Self.cardGap
    }

    /// 纵向相邻格子的中心距离。
    public var pitchY: Double {
        cellHeight + Self.cardGap
    }

    /// 屏幕尺寸下最多能排几列：80% 宽 ÷ 卡片宽。
    public func maxColumns(screenWidth: Double) -> Int {
        let available = screenWidth * Self.maxWidthRatio - Self.innerPadding * 2
        guard pitchX > 0 else { return 1 }
        return max(1, Int((available + Self.cardGap) / pitchX))
    }

    /// 屏幕尺寸下最多能排几行：70% 高 ÷ 卡片格高。
    public func maxRows(screenHeight: Double) -> Int {
        let available = screenHeight * Self.maxHeightRatio - Self.innerPadding * 2
        guard pitchY > 0 else { return 1 }
        return max(1, Int((available + Self.cardGap) / pitchY))
    }

    /// 用户配的列数与屏幕上限取小。
    public func visibleColumns(requested: Int, screenWidth: Double) -> Int {
        max(1, min(requested, maxColumns(screenWidth: screenWidth)))
    }

    /// 用户配的行数与屏幕上限取小。
    public func visibleRows(requested: Int, screenHeight: Double) -> Int {
        max(1, min(requested, maxRows(screenHeight: screenHeight)))
    }

    /// 玻璃条尺寸：贴合可见行列。
    public func glassSize(columns: Int, rows: Int) -> (width: Double, height: Double) {
        let width = Double(columns) * cardWidth
            + Double(max(0, columns - 1)) * Self.cardGap
            + Self.innerPadding * 2
        let height = Double(rows) * cellHeight
            + Double(max(0, rows - 1)) * Self.cardGap
            + Self.innerPadding * 2
        return (width, height)
    }

    /// 画布尺寸：玻璃条 + 四周阴影留白。
    public func canvasSize(columns: Int, rows: Int) -> (width: Double, height: Double) {
        let glass = glassSize(columns: columns, rows: rows)
        return (glass.width + Self.outerPadding * 2, glass.height + Self.outerPadding * 2)
    }
}
