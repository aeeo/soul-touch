import SoulTouchCore
import AppKit
import CoreGraphics
import Foundation

/// 切换器面板的主线程控制器：持有卡片、选中下标与显示状态。
/// 松手激活由 `GestureCoordinator` 负责，这里只回答「选中了哪张卡」。
final class SwitcherController {
    private let panel = SwitcherPanel()

    init(config: SwitcherConfig = SwitcherConfig()) {
        self.config = config
    }

    private(set) var cards: [SwitcherCard] = []
    private(set) var selectedIndex = 0
    private(set) var wrap = false
    private(set) var scrollMode: SwitcherScrollMode = .windows
    private(set) var position: SwitcherPosition = .center
    /// 切换器完整配置；网格布局的行列、卡片档位、标题开关都从这里来。
    private(set) var config = SwitcherConfig()
    private(set) var gridSelection = SwitcherGridSelection()
    private(set) var gridScroll: (row: Double, column: Double) = (0, 0)
    /// 当前面板所在屏幕的尺寸；网格行列上限要按它算。
    private var screenSize: (width: Double, height: Double) = (1512, 982)

    var currentLayout: SwitcherLayout {
        SwitcherLayout(config: config, screenSize: screenSize)
    }
    private(set) var isVisible = false
    private var escapeMonitor: Any?

    var onVisibilityChanged: ((Bool) -> Void)?
    var onEscape: (() -> Void)?
    var onThumbnailTargetsChanged: (([UInt32]) -> Void)?
    private var requestedThumbnailIDs: Set<UInt32> = []

    var selectedCard: SwitcherCard? {
        cards.indices.contains(selectedIndex) ? cards[selectedIndex] : nil
    }

    /// 按滚动语义对齐视口：windows 让选中格保持在视口中间，selector 只在中缝处挪动。
    private func alignedGridScroll(
        grid: SwitcherGrid,
        layout: SwitcherLayout,
        row: Int,
        column: Int
    ) -> (row: Double, column: Double) {
        let viewport = layout.viewport(rowCount: grid.rowCount, columnCount: grid.columnCount)
        let followsSelection = scrollMode == .windows
        let rawRow = followsSelection
            ? Double(row) - Double(viewport.rows - 1) / 2
            : gridScroll.row
        let rawColumn = followsSelection
            ? Double(column) - Double(viewport.columns - 1) / 2
            : gridScroll.column
        return (
            row: SwitcherGrid.clampedScroll(
                rawRow,
                selected: row,
                visible: viewport.rows,
                total: grid.rowCount
            ),
            column: SwitcherGrid.clampedScroll(
                rawColumn,
                selected: column,
                visible: viewport.columns,
                total: grid.columnCount
            )
        )
    }

    /// 选中窗口在当前网格里的位置；刷新卡片或换布局后用它重新对齐滚动。
    private func syncGridSelection(grid: SwitcherGrid, layout: SwitcherLayout) {
        guard let cell = grid.cell(at: selectedIndex) else {
            gridSelection.sync(row: 0, column: 0, rowCount: grid.rowCount, columnCount: grid.columnCount)
            if let first = grid.cells.first {
                selectedIndex = first.index
            }
            gridScroll = (0, 0)
            return
        }
        gridSelection.sync(
            row: cell.row,
            column: cell.column,
            rowCount: grid.rowCount,
            columnCount: grid.columnCount
        )
        gridScroll = alignedGridScroll(
            grid: grid,
            layout: layout,
            row: cell.row,
            column: cell.column
        )
    }

    /// 显示时先用缓存卡片，初始选中当前窗口（0）。
    @discardableResult
    func show(
        cards: [SwitcherCard],
        wrap: Bool,
        scrollMode: SwitcherScrollMode,
        position: SwitcherPosition = .center,
        on screen: NSScreen?
    ) -> Bool {
        guard !cards.isEmpty else { return false }

        self.cards = cards
        requestedThumbnailIDs.removeAll()
        self.wrap = wrap
        self.scrollMode = scrollMode
        self.position = position
        if let screen { screenSize = (Double(screen.frame.width), Double(screen.frame.height)) }
        gridSelection = SwitcherGridSelection()
        gridScroll = (0, 0)
        selectedIndex = 0
        isVisible = true
        panel.show(
            cards: cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode,
            position: position,
            layout: currentLayout,
            on: screen
        )
        installEscapeMonitor()
        onVisibilityChanged?(true)
        return true
    }

    /// 后台刷新完成后原地更新；按窗口 id 保留选中，并同步网格坐标与滚动位置。
    func update(cards: [SwitcherCard]) {
        guard isVisible, !cards.isEmpty else { return }

        let selectedID = selectedCard?.id
        var existingThumbnails: [UInt32: NSImage] = [:]
        for card in self.cards {
            if let thumbnail = card.thumbnail {
                existingThumbnails[card.id] = thumbnail
            }
        }
        self.cards = cards.map { card in
            var updated = card
            if updated.thumbnail == nil {
                updated.thumbnail = existingThumbnails[card.id]
            }
            return updated
        }

        if let selectedID,
           let newIndex = cards.firstIndex(where: { $0.id == selectedID }) {
            selectedIndex = newIndex
        } else {
            selectedIndex = min(max(selectedIndex, 0), cards.count - 1)
        }
        let layout = currentLayout
        let grid = SwitcherGrid(cards: self.cards, layout: layout)
        syncGridSelection(grid: grid, layout: layout)
        panel.updateGrid(
            cards: self.cards,
            selectedIndex: selectedIndex,
            layout: layout,
            gridScroll: gridScroll
        )
        emitNewThumbnailTargets()
    }

    /// 网格二维导航：横向换窗口，纵向换应用。
    ///
    /// 进度按屏幕绝对轴给：手指向右为 `horizontal` 正，手指向上为 `vertical` 正。
    func moveGrid(horizontal: Double, vertical: Double) {
        guard isVisible, !cards.isEmpty else { return }

        let previousIndex = selectedIndex
        // 列数必须用夹过屏幕上限的值，否则会与视图排布不一致、选中落到错行。
        let layout = currentLayout
        let grid = SwitcherGrid(cards: cards, layout: layout)
        guard !grid.isEmpty else { return }

        let position = gridSelection.update(
            horizontal: horizontal,
            vertical: vertical,
            rowWidths: grid.rowWidths,
            wrap: wrap
        )
        let index = grid.index(row: position.row, column: position.column) ?? selectedIndex
        selectedIndex = index
        gridScroll = alignedGridScroll(
            grid: grid,
            layout: layout,
            row: position.row,
            column: position.column
        )

        if selectedIndex != previousIndex {
            AppLog.info(
                "switcher grid select index=\(selectedIndex) row=\(position.row) column=\(position.column)"
            )
        }
        panel.updateGrid(
            cards: cards,
            selectedIndex: selectedIndex,
            layout: layout,
            gridScroll: gridScroll
        )
        emitNewThumbnailTargets()
    }

    func updateSettings(
        wrap: Bool,
        scrollMode: SwitcherScrollMode,
        position: SwitcherPosition = .center,
        config: SwitcherConfig? = nil
    ) {
        self.wrap = wrap
        self.scrollMode = scrollMode
        self.position = position
        if let config { self.config = config }

        if isVisible, !cards.isEmpty {
            let layout = currentLayout
            let grid = SwitcherGrid(cards: cards, layout: layout)
            syncGridSelection(grid: grid, layout: layout)
            panel.updateGrid(
                cards: cards,
                selectedIndex: selectedIndex,
                layout: layout,
                gridScroll: gridScroll,
                position: position
            )
            emitNewThumbnailTargets()
        }
    }

    @discardableResult
    func emitNewThumbnailTargets() -> [UInt32] {
        guard isVisible, !cards.isEmpty else { return [] }
        let indices = SwitcherThumbnailPlanner.targets(
            selectedIndex: selectedIndex,
            count: cards.count,
            wrap: wrap
        )
        let newIDs = indices
            .map { cards[$0].id }
            .filter { requestedThumbnailIDs.insert($0).inserted }
        if !newIDs.isEmpty {
            onThumbnailTargetsChanged?(newIDs)
        }
        return newIDs
    }

    /// 缩略图完成后只替换对应卡片，不重置选中/小数位置。
    func applyThumbnail(id: UInt32, image: NSImage) {
        guard isVisible,
              let index = cards.firstIndex(where: { $0.id == id }) else {
            return
        }
        cards[index].thumbnail = image
        panel.updateGrid(
            cards: cards,
            selectedIndex: selectedIndex,
            layout: currentLayout,
            gridScroll: gridScroll
        )
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        requestedThumbnailIDs.removeAll()
        removeEscapeMonitor()
        panel.hide()
        onVisibilityChanged?(false)
    }

    private func installEscapeMonitor() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return }
            DispatchQueue.main.async { self?.onEscape?() }
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    deinit {
        removeEscapeMonitor()
    }

    func screen(for mode: SwitcherScreen) -> NSScreen? {
        switch mode {
        case .main:
            return NSScreen.main
        case .pointer:
            let pointer = NSEvent.mouseLocation
            return NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
        }
    }
}

/// 供 `preview` / `demo` 直接取面板尺寸。
extension SwitcherController {
    static var designSize: NSSize { SwitcherPanel.designSize }
}
