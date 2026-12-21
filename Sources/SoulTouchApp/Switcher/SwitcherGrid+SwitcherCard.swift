import SoulTouchCore

extension SwitcherGrid {
    /// App 层的统一入口：卡片数组与已按屏幕解析过的布局生成网格。
    init(cards: [SwitcherCard], layout: SwitcherLayout) {
        self.init(
            windows: cards.map {
                WindowItem(id: $0.id, pid: $0.pid, appName: $0.appName, title: $0.title)
            },
            groupByApp: layout.groupByApp,
            columns: layout.visibleColumns
        )
    }
}
