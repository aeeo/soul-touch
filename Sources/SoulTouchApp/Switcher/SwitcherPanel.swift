import SoulTouchCore
import AppKit
import QuartzCore

/// 无边框、非激活的切换器浮层。视觉参照 macOS Command+Tab：
/// 一块贴合卡片数的毛玻璃条，没有标题栏、页脚与自身投影。
/// 面板只负责显示与淡入淡出，不接收手势、不抢焦点。
final class SwitcherPanel: NSPanel {
    /// 最多卡片数时的画布尺寸；离屏渲染与 Demo 用它兜底。
    static var designSize: NSSize { SwitcherView.maxDesignSize }

    /// 顶/底位置与菜单栏、Dock 的留白。
    private static let edgeMargin: CGFloat = 32

    private let container = NSView()
    private let glass = NSVisualEffectView()
    private let switcherView: SwitcherView
    private var isHiding = false
    private weak var targetScreen: NSScreen?
    private var position: SwitcherPosition = .center

    init() {
        let contentRect = NSRect(origin: .zero, size: Self.designSize)
        switcherView = SwitcherView(frame: contentRect)
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = .statusBar
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .transient,
            .ignoresCycle,
        ]
        isOpaque = false
        backgroundColor = .clear
        // 阴影由每张卡自己画：窗口阴影会把画布四周的透明留白也算进去。
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        ignoresMouseEvents = true

        container.frame = contentRect
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true

        glass.frame = contentRect.insetBy(dx: 26, dy: 26)
        glass.autoresizingMask = [.width, .height]
        glass.blendingMode = .behindWindow
        glass.material = .hudWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 24
        glass.layer?.masksToBounds = true
        glass.layer?.borderWidth = 1
        glass.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.10).cgColor

        switcherView.frame = contentRect
        switcherView.autoresizingMask = [.width, .height]

        container.addSubview(glass)
        container.addSubview(switcherView)
        contentView = container
        switcherView.wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("SwitcherPanel does not support NSCoder")
    }

    /// 在指定屏幕按配置的位置显示。面板宽度贴合可见卡片数。
    func show(
        cards: [SwitcherCard],
        selectedIndex: Int,
        wrap: Bool = false,
        scrollMode: SwitcherScrollMode = .windows,
        position: SwitcherPosition = .center,
        layout: SwitcherLayout? = nil,
        on screen: NSScreen? = nil
    ) {
        let target = screen ?? NSScreen.main
        targetScreen = target
        // 网格布局按目标屏的实际尺寸算行列上限，所以要先定屏再算。
        let resolvedLayout = layout.map { base in
            SwitcherLayout(
                config: base.config,
                screenSize: (Double(target?.frame.width ?? 1512), Double(target?.frame.height ?? 982))
            )
        }

        switcherView.scrollMode = scrollMode
        switcherView.layout = resolvedLayout
        switcherView.cards = cards
        switcherView.selectedIndex = selectedIndex
        switcherView.wrap = wrap
        switcherView.gridScroll = initialGridScroll(
            cards: cards,
            selectedIndex: selectedIndex,
            layout: resolvedLayout,
            scrollMode: scrollMode
        )

        self.position = position
        resize(cards: cards, on: target, position: position, layout: resolvedLayout)

        isHiding = false
        alphaValue = 0
        container.layer?.removeAnimation(forKey: "switcher-hide-scale")
        container.layer?.transform = CATransform3DMakeScale(0.98, 0.98, 1)
        orderFrontRegardless()

        if let layer = container.layer {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 0.98
            scale.toValue = 1.0
            scale.duration = 0.12
            scale.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(scale, forKey: "switcher-show-scale")
            layer.transform = CATransform3DIdentity
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    /// 首次显示时按滚动语义对齐视口，预览与正式切换器共用同一套位置。
    private func initialGridScroll(
        cards: [SwitcherCard],
        selectedIndex: Int,
        layout: SwitcherLayout?,
        scrollMode: SwitcherScrollMode
    ) -> (row: Double, column: Double) {
        guard let layout else { return (0, 0) }
        let grid = SwitcherGrid(cards: cards, layout: layout)
        guard let cell = grid.cell(at: selectedIndex) else { return (0, 0) }
        let viewport = layout.viewport(
            rowCount: grid.rowCount,
            columnCount: grid.columnCount
        )
        let centered = scrollMode == .windows
        let rawRow = centered
            ? Double(cell.row) - Double(viewport.rows - 1) / 2
            : 0
        let rawColumn = centered
            ? Double(cell.column) - Double(viewport.columns - 1) / 2
            : 0
        return (
            row: SwitcherGrid.clampedScroll(
                rawRow,
                selected: cell.row,
                visible: viewport.rows,
                total: grid.rowCount
            ),
            column: SwitcherGrid.clampedScroll(
                rawColumn,
                selected: cell.column,
                visible: viewport.columns,
                total: grid.columnCount
            )
        )
    }

    /// 80ms 淡出 + 轻微缩小；不激活 App，不改变窗口层级。
    func hide() {
        guard isVisible, !isHiding else { return }
        isHiding = true

        container.layer?.removeAnimation(forKey: "switcher-show-scale")
        if let layer = container.layer {
            let scale = CABasicAnimation(keyPath: "transform.scale")
            scale.fromValue = 1.0
            scale.toValue = 0.98
            scale.duration = 0.08
            scale.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(scale, forKey: "switcher-hide-scale")
            layer.transform = CATransform3DMakeScale(0.98, 0.98, 1)
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.08
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.isHiding else { return }
            self.orderOut(nil)
            self.alphaValue = 1
            self.container.layer?.transform = CATransform3DIdentity
            self.container.layer?.removeAnimation(forKey: "switcher-hide-scale")
            self.isHiding = false
        })
    }

    /// 网格模式下的原地更新：只刷新选中与滚动位置，不重播出现动画。
    func updateGrid(
        cards: [SwitcherCard],
        selectedIndex: Int,
        layout: SwitcherLayout,
        gridScroll: (row: Double, column: Double),
        position: SwitcherPosition? = nil
    ) {
        guard isVisible else { return }
        let nextPosition = position ?? self.position
        switcherView.layout = layout
        switcherView.gridScroll = gridScroll
        switcherView.cards = cards
        switcherView.selectedIndex = selectedIndex
        self.position = nextPosition
        resize(cards: cards, on: targetScreen, position: nextPosition, layout: layout)
    }

    /// 面板尺寸贴合当前实际网格；玻璃条固定内缩 26px（与 SwitcherView 的留白一致）。
    /// 无论尺寸是否变化都要重算原点：首次显示时 frame 仍是 init 的 (0,0)，
    /// 若只按尺寸变化决定是否移动，卡片会停在屏幕左下角。
    private func resize(
        cards: [SwitcherCard],
        on screen: NSScreen?,
        position: SwitcherPosition,
        layout: SwitcherLayout? = nil
    ) {
        let size: NSSize
        let multiRow: Bool
        if let layout {
            let grid = SwitcherGrid(cards: cards, layout: layout)
            let viewport = layout.viewport(
                rowCount: grid.rowCount,
                columnCount: grid.columnCount
            )
            let canvas = layout.metrics.canvasSize(
                columns: viewport.columns,
                rows: viewport.rows
            )
            size = NSSize(width: canvas.width, height: canvas.height)
            multiRow = viewport.rows > 1
        } else {
            size = SwitcherView.preferredSize(cards: cards.count)
            multiRow = false
        }
        let target = screen ?? NSScreen.main
        // 实际排成多行时纵向位置没有意义，固定居中；只有一行时仍按配置摆放。
        let effectivePosition = multiRow ? .center : position
        let nextOrigin = target.map { origin(for: size, on: $0, position: effectivePosition) }
            ?? frame.origin
        let nextFrame = NSRect(origin: nextOrigin, size: size)
        if frame != nextFrame {
            setFrame(nextFrame, display: true)
        }
        if container.frame.size != size {
            container.frame = NSRect(origin: .zero, size: size)
            glass.frame = NSRect(origin: .zero, size: size).insetBy(dx: 26, dy: 26)
            switcherView.frame = NSRect(origin: .zero, size: size)
        }
    }

    /// 水平始终居中；纵向按配置取顶部、屏幕正中或底部，顶部/底部避开菜单栏与 Dock。
    private func origin(
        for size: NSSize,
        on screen: NSScreen,
        position: SwitcherPosition
    ) -> NSPoint {
        let visible = screen.visibleFrame
        let x = screen.frame.midX - size.width / 2
        let y: CGFloat
        switch position {
        case .top:
            y = visible.maxY - Self.edgeMargin - size.height
        case .center:
            y = screen.frame.midY - size.height / 2
        case .bottom:
            y = visible.minY + Self.edgeMargin
        }
        let clampedY = min(
            max(y, visible.minY + 8),
            max(visible.minY + 8, visible.maxY - size.height - 8)
        )
        return NSPoint(x: x, y: clampedY)
    }
}
