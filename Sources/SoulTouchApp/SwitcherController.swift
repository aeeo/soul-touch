import SoulTouchCore
import AppKit
import CoreGraphics
import Foundation

/// 切换器面板的主线程控制器：持有卡片、选中下标与显示状态。
/// 松手激活由 `GestureCoordinator` 负责，这里只回答「选中了哪张卡」。
final class SwitcherController {
    private let panel = SwitcherPanel()

    private(set) var cards: [SwitcherCard] = []
    private(set) var selectedIndex = 0
    private(set) var wrap = false
    private(set) var scrollMode: SwitcherScrollMode = .windows
    private(set) var position: SwitcherPosition = .center
    private(set) var selectionPosition: Double = 0
    private(set) var selection = SwitcherSelectionModel()
    private(set) var isVisible = false
    private var escapeMonitor: Any?

    var onVisibilityChanged: ((Bool) -> Void)?
    var onEscape: (() -> Void)?
    var onThumbnailTargetsChanged: (([UInt32]) -> Void)?
    private var requestedThumbnailIDs: Set<UInt32> = []

    var selectedCard: SwitcherCard? {
        cards.indices.contains(selectedIndex) ? cards[selectedIndex] : nil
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
        selection = SwitcherSelectionModel()
        _ = selection.update(progress: 0, count: cards.count, wrap: wrap)
        selectionPosition = selection.position
        selectedIndex = selection.index
        isVisible = true
        panel.show(
            cards: cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode,
            selectionPosition: selectionPosition,
            position: position,
            on: screen
        )
        installEscapeMonitor()
        onVisibilityChanged?(true)
        return true
    }

    /// 后台刷新完成后原地更新；保持当前小数位置/选中窗口，不重置为 0。
    func update(cards: [SwitcherCard]) {
        guard isVisible, !cards.isEmpty else { return }

        let selectedID = selectedCard?.id
        let previousPosition = selection.position
        let previousLastProgress = selection.lastProgress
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

        var newPosition = previousPosition
        var expectedIndex: Int?
        if let selectedID,
           let newIndex = cards.firstIndex(where: { $0.id == selectedID }) {
            // 保留小数偏移，选中窗口仍落在同一个整数卡位附近。
            // 0.5 的舍入边界可能落到相邻卡，必要时退回整数位置。
            let fractionalOffset = previousPosition - Double(Int(previousPosition.rounded()))
            newPosition = Double(newIndex) + fractionalOffset
            expectedIndex = newIndex
        } else if !wrap {
            newPosition = min(max(previousPosition, 0), Double(cards.count - 1))
        }

        selection = SwitcherSelectionModel(
            position: newPosition,
            lastProgress: previousLastProgress
        )
        _ = selection.update(
            progress: previousLastProgress,
            count: cards.count,
            wrap: wrap
        )
        if let expectedIndex, selection.index != expectedIndex {
            selection = SwitcherSelectionModel(
                position: Double(expectedIndex),
                lastProgress: previousLastProgress
            )
            _ = selection.update(
                progress: previousLastProgress,
                count: cards.count,
                wrap: wrap
            )
        }
        selectedIndex = selection.index
        selectionPosition = selection.position
        panel.update(
            cards: self.cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode,
            selectionPosition: selectionPosition
        )
        emitNewThumbnailTargets()
    }

    /// 连续进度驱动选择：progress 左滑为负、右滑为正。
    func move(progress: Double) {
        guard isVisible, !cards.isEmpty else { return }

        let previousIndex = selectedIndex
        selectedIndex = selection.update(
            progress: progress,
            count: cards.count,
            wrap: wrap
        )
        selectionPosition = selection.position
        if selectedIndex != previousIndex {
            AppLog.info(
                "switcher select index=\(selectedIndex) position=\(selectionPosition)"
            )
        }
        panel.update(
            cards: cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode,
            selectionPosition: selectionPosition
        )
        emitNewThumbnailTargets()
    }

    func updateSettings(
        wrap: Bool,
        scrollMode: SwitcherScrollMode,
        position: SwitcherPosition = .center
    ) {
        self.wrap = wrap
        self.scrollMode = scrollMode
        self.position = position

        if !cards.isEmpty {
            _ = selection.update(
                progress: selection.lastProgress,
                count: cards.count,
                wrap: wrap
            )
            selectedIndex = selection.index
            selectionPosition = selection.position
        }

        if isVisible {
            panel.update(
                cards: cards,
                selectedIndex: selectedIndex,
                wrap: wrap,
                scrollMode: scrollMode,
                selectionPosition: selectionPosition,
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
        panel.update(
            cards: cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode,
            selectionPosition: selectionPosition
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