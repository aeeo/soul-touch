import SoulTouchCore
import AppKit
import CoreGraphics
import CoreImage
import Foundation

/// 切换器的视觉层。参照 macOS Command+Tab：一块贴合内容大小的毛玻璃条 +
/// 一排窗口缩略图卡，没有标题栏、页脚和进度点。纯 AppKit 绘制，不依赖窗口
/// 服务器截图，可在一个无窗口的 CLI 进程里离屏渲染。
final class SwitcherView: NSView {
    private enum Metrics {
        /// 画布四周留白，专门放卡片/玻璃的外阴影；面板本身不投影。
        static let outerPadding: CGFloat = 26
        static let glassRadius: CGFloat = 24
        static let innerPadding: CGFloat = 18
        static let cardSize = CGSize(width: 168, height: 105)
        static let cardGap: CGFloat = 16
        /// 相邻卡片的中心距离（卡片宽 + 间距）。
        static var cardPitch: CGFloat { cardSize.width + cardGap }
        static let cardRadius: CGFloat = 12
        static let captionGap: CGFloat = 6
        static let captionHeight: CGFloat = 20
        static let selectedScale: CGFloat = 1.06
        static let selectedLift: CGFloat = 2
        static let visibleCount = 5
        static let visibleHalfWidth = 2
        /// 玻璃条高度：上下内边距 + 卡片 + 间距 + 应用名。
        static let glassHeight: CGFloat = 167
        static let maxCount = 5

        static var designSize: NSSize {
            preferredSize(cards: maxCount)
        }

        static func preferredSize(cards: Int) -> NSSize {
            let count = min(max(cards, 1), maxCount)
            let width = CGFloat(count) * cardSize.width
                + CGFloat(count - 1) * cardGap
                + innerPadding * 2
                + outerPadding * 2
            return NSSize(width: width, height: glassHeight + outerPadding * 2)
        }
    }

    // MARK: - 状态

    var cards: [SwitcherCard] = [] {
        didSet {
            clampSelection()
            rebuildGrid()
            needsDisplay = true
        }
    }

    var selectedIndex: Int = 0 {
        didSet {
            let clamped = clampedIndex(selectedIndex)
            if clamped != selectedIndex {
                selectedIndex = clamped
                return
            }
            needsDisplay = true
        }
    }

    /// 胶片是否环形补位。demo 默认线性：到边界停住，不把尾部的卡补到头部。
    var wrap: Bool = false {
        didSet { needsDisplay = true }
    }

    /// windows = 卡片条连续滚动；selector = 卡片组静止、高亮移动。
    var scrollMode: SwitcherScrollMode = .windows {
        didSet { needsDisplay = true }
    }

    /// 离屏预览时垫了桌面底图：此时不清空画布，也不重复铺底。
    private var hasBackdrop = false

    /// 仅 windows 模式使用；可小数，允许 wrap 越界。
    var selectionPosition: Double = 0 {
        didSet { needsDisplay = true }
    }

    // MARK: - 网格状态

    /// 网格布局参数；为 nil 时退回旧的单行胶片条。
    var layout: SwitcherLayout? {
        didSet {
            rebuildGrid()
            needsDisplay = true
        }
    }

    private(set) var grid = SwitcherGrid()
    /// 网格滚动偏移（以格为单位，可小数）。
    var gridScroll: (row: Double, column: Double) = (0, 0) {
        didSet { needsDisplay = true }
    }

    private func rebuildGrid() {
        guard let layout else { return }
        grid = SwitcherGrid(cards: cards, layout: layout)
    }

    /// 当前网格与可见上限共同决定实际绘制行列；空网格也保留一格。
    private func visibleViewport(for layout: SwitcherLayout) -> (columns: Int, rows: Int) {
        layout.viewport(rowCount: grid.rowCount, columnCount: grid.columnCount)
    }

    /// 当前内容实际需要的画布尺寸；旧单行视图仍按卡片数算。
    func canvasSize() -> NSSize {
        if let layout {
            let viewport = visibleViewport(for: layout)
            let canvas = layout.metrics.canvasSize(
                columns: viewport.columns,
                rows: viewport.rows
            )
            return NSSize(width: canvas.width, height: canvas.height)
        }
        return Self.preferredSize(cards: cards.count)
    }

    // MARK: - 初始化

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        appearance = NSAppearance(named: .darkAqua)
        autoresizingMask = [.width, .height]
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// 给定卡片数时的画布尺寸；面板和离屏渲染都用它。
    static func preferredSize(cards: Int) -> NSSize {
        Metrics.preferredSize(cards: cards)
    }

    static var maxDesignSize: NSSize { Metrics.designSize }

    // MARK: - 离屏 PNG

    enum RenderError: LocalizedError {
        case bitmapCreation
        case graphicsContext
        case pngEncoding

        var errorDescription: String? {
            switch self {
            case .bitmapCreation:
                return "无法创建切换器位图缓冲区"
            case .graphicsContext:
                return "无法为位图创建 NSGraphicsContext"
            case .pngEncoding:
                return "PNG 编码失败"
            }
        }
    }

    /// 离屏渲染。`backdrop` 只服务预览：把一张桌面图垫在毛玻璃下面，
    /// 玻璃区域用同一张图的高斯模糊，近似真实 behind-window 材质。
    func renderPNG(to url: URL, scale: CGFloat = 2, backdrop: NSImage? = nil) throws {
        let target = canvasSize()
        if bounds.size != target {
            setFrameSize(target)
        }

        let pixelWidth = max(1, Int((target.width * scale).rounded()))
        let pixelHeight = max(1, Int((target.height * scale).rounded()))

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw RenderError.bitmapCreation
        }
        bitmap.size = target

        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw RenderError.graphicsContext
        }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        if let backdrop {
            hasBackdrop = true
            drawBackdrop(backdrop)
        }
        defer { hasBackdrop = false }

        needsDisplay = true
        layoutSubtreeIfNeeded()
        cacheDisplay(in: bounds, to: bitmap)

        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw RenderError.pngEncoding
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    private func drawBackdrop(_ image: NSImage) {
        guard let cg, let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }
        let rect = bounds
        cg.saveGState()
        // 背景按 aspect-fill 铺满画布。
        let imageSize = CGSize(width: source.width, height: source.height)
        let factor = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * factor, height: imageSize.height * factor)
        let drawRect = CGRect(
            x: rect.midX - drawSize.width / 2,
            y: rect.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        cg.draw(source, in: drawRect)

        // 玻璃后面的同一张图做高斯模糊，再盖上很轻的玻璃染色。
        cg.addPath(glassPath())
        cg.clip()
        if let blurred = Self.blurred(source, radius: 26) {
            cg.draw(blurred, in: drawRect)
        }
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.06).cgColor)
        cg.fill(rect)
        cg.restoreGState()
    }

    private static func blurred(_ image: CGImage, radius: CGFloat) -> CGImage? {
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        let input = CIImage(cgImage: image)
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(output, from: input.extent)
    }

    // MARK: - 主绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if !hasBackdrop {
            context.clear(bounds)
        }
        context.saveGState()
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)

        drawGlass()
        drawCards()
        if layout == nil {
            drawCaption()
        }

        context.restoreGState()
    }
}

// MARK: - HUD / Header / Footer

private extension SwitcherView {
    var cg: CGContext? { NSGraphicsContext.current?.cgContext }

    var accentColor: NSColor {
        NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
    }

    func clampedIndex(_ index: Int) -> Int {
        guard !cards.isEmpty else { return 0 }
        return min(max(index, 0), cards.count - 1)
    }

    func clampSelection() {
        let clamped = clampedIndex(selectedIndex)
        if clamped != selectedIndex {
            selectedIndex = clamped
        }
    }

    func wrappedIndex(_ raw: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let value = raw % count
        return value >= 0 ? value : value + count
    }

    /// 玻璃条：宽度贴合可见卡片数，高度固定。
    func glassWidth() -> CGFloat {
        if let layout {
            let viewport = visibleViewport(for: layout)
            return CGFloat(layout.metrics.glassSize(
                columns: viewport.columns,
                rows: viewport.rows
            ).width)
        }
        let count = min(max(cards.count, 1), Metrics.maxCount)
        return CGFloat(count) * Metrics.cardSize.width
            + CGFloat(count - 1) * Metrics.cardGap
            + Metrics.innerPadding * 2
    }

    func glassRect() -> CGRect {
        let width = glassWidth()
        let height: CGFloat
        if let layout {
            let viewport = visibleViewport(for: layout)
            height = CGFloat(layout.metrics.glassSize(
                columns: viewport.columns,
                rows: viewport.rows
            ).height)
        } else {
            height = Metrics.glassHeight
        }
        return CGRect(
            x: (bounds.width - width) / 2,
            y: (bounds.height - height) / 2,
            width: width,
            height: height
        )
    }

    func glassPath() -> CGPath {
        CGPath(
            roundedRect: glassRect(),
            cornerWidth: Metrics.glassRadius,
            cornerHeight: Metrics.glassRadius,
            transform: nil
        )
    }

    /// 卡片行的矩形（玻璃内边距以内）。
    func cardRowRect() -> CGRect {
        let glass = glassRect()
        return CGRect(
            x: glass.minX + Metrics.innerPadding,
            y: glass.minY + Metrics.innerPadding,
            width: glass.width - Metrics.innerPadding * 2,
            height: Metrics.cardSize.height
        )
    }

    var cardCenterY: CGFloat {
        cardRowRect().midY
    }

    func drawGlass() {
        guard let cg else { return }
        let rect = glassRect()
        let path = glassPath()

        // 真实面板下面垫着 NSVisualEffectView；这里只补一层很轻的材质与描边，
        // 离屏渲染时它同时也是「玻璃」的唯一来源。
        cg.saveGState()
        cg.addPath(path)
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.055).cgColor)
        cg.fillPath()
        cg.restoreGState()

        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        if let gradient = makeLinearGradient(
            colors: [
                NSColor(calibratedWhite: 1, alpha: 0.10),
                NSColor(calibratedWhite: 1, alpha: 0.02),
                NSColor(calibratedWhite: 1, alpha: 0),
            ],
            locations: [0, 0.35, 1]
        ) {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.75),
                options: []
            )
        }
        cg.restoreGState()

        // 选中卡后方的柔光。
        if !cards.isEmpty {
            cg.saveGState()
            cg.addPath(path)
            cg.clip()
            if let glow = makeRadialGradient(
                colors: [
                    accentColor.withAlphaComponent(0.10),
                    accentColor.withAlphaComponent(0.03),
                    accentColor.withAlphaComponent(0),
                ],
                locations: [0, 0.5, 1]
            ) {
                let center = CGPoint(x: selectedCardX(), y: cardCenterY)
                cg.drawRadialGradient(
                    glow,
                    startCenter: center,
                    startRadius: 0,
                    endCenter: center,
                    endRadius: 170,
                    options: []
                )
            }
            cg.restoreGState()
        }

        // 1px 白色 10% 描边，向内缩半像素避免被画布裁掉。
        cg.saveGState()
        let borderRect = rect.insetBy(dx: 0.5, dy: 0.5)
        cg.addPath(
            CGPath(
                roundedRect: borderRect,
                cornerWidth: Metrics.glassRadius - 0.5,
                cornerHeight: Metrics.glassRadius - 0.5,
                transform: nil
            )
        )
        cg.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.10).cgColor)
        cg.setLineWidth(1)
        cg.strokePath()
        cg.restoreGState()
    }

    /// 选中卡下方的一行应用名，对应 Command+Tab 的识别方式。
    func drawCaption() {
        let index = clampedIndex(selectedIndex)
        guard !cards.isEmpty, cards.indices.contains(index) else { return }
        let rect = cardRowRect()
        let captionRect = CGRect(
            x: rect.minX,
            y: rect.maxY + Metrics.captionGap,
            width: rect.width,
            height: Metrics.captionHeight
        )
        drawText(
            cards[index].appName,
            font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            color: NSColor(calibratedWhite: 1, alpha: 0.88),
            in: captionRect,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
    }

}

// MARK: - 网格布局

private extension SwitcherView {
    /// 多行网格：左上角第一个是最近点过的窗口，横向铺开，超出可见范围的滚动。
    func drawGridCards() {
        guard let cg, let layout else { return }
        let metrics = layout.metrics
        let viewport = visibleViewport(for: layout)
        let visibleRows = viewport.rows
        let visibleColumns = viewport.columns

        cg.saveGState()
        cg.addPath(glassPath())
        cg.clip()

        let selected = clampedIndex(selectedIndex)
        // 选中格必须留在可见范围内：超出时把视窗拉过去。
        let selectedCell = grid.cell(at: selected)
        let scrollRow = SwitcherGrid.clampedScroll(
            gridScroll.row,
            selected: selectedCell?.row ?? 0,
            visible: visibleRows,
            total: max(grid.rowCount, 1)
        )
        let scrollColumn = SwitcherGrid.clampedScroll(
            gridScroll.column,
            selected: selectedCell?.column ?? 0,
            visible: visibleColumns,
            total: max(grid.columnCount, 1)
        )

        for cell in grid.cells {
            let rowOffset = Double(cell.row) - scrollRow
            let columnOffset = Double(cell.column) - scrollColumn
            // 完全在可见范围外的格子直接跳过，不参与绘制。
            guard rowOffset > -1, rowOffset < Double(visibleRows),
                  columnOffset > -1, columnOffset < Double(visibleColumns) else { continue }

            let center = gridCellCenter(rowOffset: rowOffset, columnOffset: columnOffset, metrics: metrics)
            drawGridCard(
                cards[cell.index],
                center: center,
                metrics: metrics,
                isSelected: cell.index == selected
            )
        }

        cg.restoreGState()
    }

    /// 格子中心：玻璃条左上角起算，横向向右、纵向向下。
    func gridCellCenter(rowOffset: Double, columnOffset: Double, metrics: SwitcherMetrics) -> CGPoint {
        let glass = glassRect()
        let x = glass.minX + SwitcherMetrics.innerPadding
            + metrics.cardWidth / 2
            + CGFloat(columnOffset) * CGFloat(metrics.pitchX)
        let y = glass.minY + SwitcherMetrics.innerPadding
            + metrics.cellHeight / 2
            + CGFloat(rowOffset) * CGFloat(metrics.pitchY)
        return CGPoint(x: x, y: y)
    }

    /// 画一张网格卡：缩略图在上，标题在下（标题可关）。
    func drawGridCard(
        _ card: SwitcherCard,
        center: CGPoint,
        metrics: SwitcherMetrics,
        isSelected: Bool
    ) {
        let thumbnailCenter = CGPoint(
            x: center.x,
            y: center.y - CGFloat(metrics.titleHeight) / 2
        )
        drawCard(
            card,
            center: thumbnailCenter,
            edgeSide: 0,
            isSelected: isSelected,
            size: CGSize(width: metrics.cardWidth, height: metrics.cardHeight)
        )

        guard metrics.showTitles else { return }
        let rect = CGRect(
            x: center.x - CGFloat(metrics.cardWidth) / 2,
            y: thumbnailCenter.y + CGFloat(metrics.cardHeight) / 2 + CGFloat(SwitcherMetrics.captionGap),
            width: CGFloat(metrics.cardWidth),
            height: CGFloat(SwitcherMetrics.captionHeight)
        )
        drawText(
            card.title,
            font: NSFont.systemFont(ofSize: 11, weight: isSelected ? .medium : .regular),
            color: NSColor(calibratedWhite: 1, alpha: isSelected ? 0.92 : 0.6),
            in: rect,
            alignment: .center,
            lineBreakMode: .byTruncatingTail
        )
    }
}

// MARK: - Cards

private extension SwitcherView {
    func drawCards() {
        guard let cg else { return }
        guard !cards.isEmpty else {
            drawEmptyState()
            return
        }

        if layout != nil {
            drawGridCards()
            return
        }

        let count = cards.count
        let selected = clampedIndex(selectedIndex)

        // 卡片只会出现在玻璃条里：滑出边界的部分被裁掉并做淡出。
        cg.saveGState()
        cg.addPath(glassPath())
        cg.clip()

        switch scrollMode {
        case .windows:
            drawWindowsCards(count: count, selected: selected)
        case .selector:
            if wrap {
                drawWrappedCards(count: count, selected: selected)
            } else {
                drawSelectorLinearCards(count: count, selected: selected)
            }
        }

        if count > Metrics.visibleCount {
            drawGlassEdgeFade()
        }

        cg.restoreGState()
    }

    /// 滚动时卡片从玻璃条边缘滑出：在左右边缘做 16px 淡出，避免硬切。
    func drawGlassEdgeFade() {
        guard let cg else { return }
        let rect = glassRect()
        let fadeWidth: CGFloat = 16
        for side in [-1, 1] {
            let edgeX = side < 0 ? rect.minX : rect.maxX
            let innerX = edgeX - CGFloat(side) * fadeWidth
            guard let gradient = makeLinearGradient(
                colors: [
                    NSColor(calibratedWhite: 0, alpha: 1),
                    NSColor(calibratedWhite: 0, alpha: 0),
                ],
                locations: [0, 1]
            ) else { continue }
            cg.saveGState()
            cg.setBlendMode(.destinationOut)
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: edgeX, y: rect.midY),
                end: CGPoint(x: innerX, y: rect.midY),
                options: []
            )
            cg.setBlendMode(.normal)
            cg.restoreGState()
        }
    }

    /// selector + wrap：沿用环形胶片，选中卡固定居中。
    func drawWrappedCards(count: Int, selected: Int) {
        var drawn = Set<Int>([selected])

        for offset in -Metrics.visibleHalfWidth...Metrics.visibleHalfWidth where offset != 0 {
            let index = wrappedIndex(selected + offset, count: count)
            guard drawn.insert(index).inserted else { continue }
            drawCard(
                cards[index],
                center: CGPoint(
                    x: bounds.midX + CGFloat(offset) * Metrics.cardPitch,
                    y: cardCenterY
                ),
                edgeSide: abs(offset) >= Metrics.visibleHalfWidth
                    ? (offset < 0 ? -1 : 1)
                    : 0,
                isSelected: false
            )
        }

        drawCard(
            cards[selected],
            center: CGPoint(x: bounds.midX, y: cardCenterY),
            edgeSide: 0,
            isSelected: true
        )
    }

    /// windows：5 个槽位的胶片条。窗口按可见数夹在两端，选中卡居中；
    /// 靠近首尾时整组停住（像滚动到边界），不把空槽留在画面里。
    func drawWindowsCards(count: Int, selected: Int) {
        if wrap {
            drawWrappedCards(count: count, selected: selected)
            return
        }

        let visible = min(count, Metrics.visibleCount)
        let row = cardRowRect()
        let pitch = Metrics.cardPitch
        let centerOffset = Double(visible - 1) / 2
        let maxStart = Double(max(0, count - visible))
        let start = min(max(selectionPosition - centerOffset, 0), maxStart)

        var entries: [(index: Int, x: CGFloat, edgeSide: Int, isSelected: Bool)] = []
        let first = max(0, Int(floor(start)) - 1)
        let last = min(count - 1, Int(ceil(start + Double(visible))) + 1)
        guard first <= last else { return }

        for index in first...last {
            let virtual = Double(index) - start
            let x = row.midX + CGFloat(virtual - centerOffset) * pitch
            let edgeSide: Int
            if virtual < -0.001 {
                edgeSide = -1
            } else if virtual > Double(visible - 1) + 0.001 {
                edgeSide = 1
            } else {
                edgeSide = 0
            }
            entries.append((index, x, edgeSide, index == clampedIndex(selectedIndex)))
        }

        for entry in entries where !entry.isSelected {
            drawCard(
                cards[entry.index],
                center: CGPoint(x: entry.x, y: cardCenterY),
                edgeSide: entry.edgeSide,
                isSelected: false
            )
        }
        if let selectedEntry = entries.first(where: { $0.isSelected }) {
            drawCard(
                cards[selectedEntry.index],
                center: CGPoint(x: selectedEntry.x, y: cardCenterY),
                edgeSide: 0,
                isSelected: true
            )
        }
    }

    /// selector + 非 wrap：可见 5 张整组居中，高亮在组内移动（原 group-centered 布局）。
    func drawSelectorLinearCards(count: Int, selected: Int) {
        let visible = min(Metrics.visibleCount, count)
        let start = min(max(selected - Metrics.visibleHalfWidth, 0), max(0, count - visible))
        let end = min(start + visible, count)
        let groupCount = end - start
        let groupCenter = CGFloat(groupCount - 1) / 2

        for position in 0..<groupCount where start + position != selected {
            let index = start + position
            let edgeSide: Int
            if groupCount > 1, position == 0 {
                edgeSide = -1
            } else if groupCount > 1, position == groupCount - 1 {
                edgeSide = 1
            } else {
                edgeSide = 0
            }
            drawCard(
                cards[index],
                center: CGPoint(
                    x: bounds.midX + (CGFloat(position) - groupCenter) * Metrics.cardPitch,
                    y: cardCenterY
                ),
                edgeSide: edgeSide,
                isSelected: false
            )
        }

        let selectedPosition = selected - start
        drawCard(
            cards[selected],
            center: CGPoint(
                x: bounds.midX + (CGFloat(selectedPosition) - groupCenter) * Metrics.cardPitch,
                y: cardCenterY
            ),
            edgeSide: 0,
            isSelected: true
        )
    }

    /// 环境光跟随选中卡中心。
    func selectedCardX() -> CGFloat {
        guard !cards.isEmpty else { return bounds.midX }
        if scrollMode == .windows {
            if wrap {
                let virtual = Double(Int(selectionPosition.rounded()))
                return bounds.midX + CGFloat(virtual - selectionPosition) * Metrics.cardGap
            }
            let selected = clampedIndex(selectedIndex)
            return bounds.midX + CGFloat(Double(selected) - selectionPosition) * Metrics.cardPitch
        }

        guard !wrap else { return bounds.midX }
        let selected = clampedIndex(selectedIndex)
        let count = cards.count
        let visible = min(Metrics.visibleCount, count)
        let start = min(max(selected - Metrics.visibleHalfWidth, 0), max(0, count - visible))
        let groupCount = min(start + visible, count) - start
        let groupCenter = CGFloat(groupCount - 1) / 2
        return bounds.midX + (CGFloat(selected - start) - groupCenter) * Metrics.cardPitch
    }

    func drawEmptyState() {
        let rect = cardRowRect()
        drawText(
            "没有可切换的窗口",
            font: NSFont.systemFont(ofSize: 13, weight: .medium),
            color: NSColor(calibratedWhite: 1, alpha: 0.55),
            in: CGRect(x: rect.minX, y: rect.midY - 10, width: rect.width, height: 20),
            alignment: .center
        )
    }

    func drawCard(
        _ card: SwitcherCard,
        center: CGPoint,
        edgeSide: Int,
        isSelected: Bool,
        size: CGSize? = nil
    ) {
        guard let cg else { return }
        let scale = isSelected ? Metrics.selectedScale : 1
        let isEdge = edgeSide != 0
        let cardSize = size ?? Metrics.cardSize
        let baseRect = CGRect(
            x: center.x - cardSize.width / 2,
            y: center.y - cardSize.height / 2,
            width: cardSize.width,
            height: cardSize.height
        )
        let cardPath = CGPath(
            roundedRect: baseRect,
            cornerWidth: Metrics.cardRadius,
            cornerHeight: Metrics.cardRadius,
            transform: nil
        )

        cg.saveGState()
        if isEdge {
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            cg.setAlpha(0.55)
        }

        // 选中卡以自身中心放大，再上抬 2px；内容跟着一起缩放。
        let targetCenterY = isSelected ? center.y - Metrics.selectedLift : center.y
        cg.translateBy(x: center.x, y: targetCenterY)
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: -center.x, y: -center.y)

        // 卡片投影：先画一层实色再让缩略图盖住，阴影留在卡片外侧。
        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: 10),
            blur: isSelected ? 28 : 20,
            color: NSColor(calibratedWhite: 0, alpha: isSelected ? 0.55 : 0.42).cgColor
        )
        cg.addPath(cardPath)
        cg.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 1).cgColor)
        cg.fillPath()
        cg.restoreGState()

        if isSelected {
            drawSelectedGlow(path: cardPath, accent: accentColor, scale: scale)
        }

        drawThumbnail(card, in: baseRect, cardPath: cardPath)
        drawCardOverlay(card, in: baseRect, isSelected: isSelected)

        // 边框最后画，保证内容不会压住强调色。
        cg.saveGState()
        let borderInset: CGFloat = isSelected ? 1 : 0.5
        cg.addPath(
            CGPath(
                roundedRect: baseRect.insetBy(dx: borderInset, dy: borderInset),
                cornerWidth: Metrics.cardRadius - borderInset,
                cornerHeight: Metrics.cardRadius - borderInset,
                transform: nil
            )
        )
        if isSelected {
            cg.setStrokeColor(accentColor.cgColor)
            cg.setLineWidth(2 / scale)
        } else {
            cg.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.10).cgColor)
            cg.setLineWidth(1)
        }
        cg.strokePath()
        cg.restoreGState()

        if isEdge {
            cg.setBlendMode(.destinationOut)
            cg.setAlpha(1.0)
            let fadeWidth: CGFloat = 20
            let outerX = edgeSide < 0 ? baseRect.minX : baseRect.maxX
            let innerX = edgeSide < 0 ? baseRect.minX + fadeWidth : baseRect.maxX - fadeWidth
            if let gradient = makeLinearGradient(
                colors: [
                    NSColor(calibratedWhite: 0, alpha: 1),
                    NSColor(calibratedWhite: 0, alpha: 0),
                ],
                locations: [0, 1]
            ) {
                cg.saveGState()
                cg.clip(to: baseRect)
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: outerX, y: baseRect.midY),
                    end: CGPoint(x: innerX, y: baseRect.midY),
                    options: []
                )
                cg.restoreGState()
            }
            cg.setBlendMode(.normal)
            cg.endTransparencyLayer()
        }

        cg.restoreGState()
    }

    func drawSelectedGlow(path: CGPath, accent: NSColor, scale: CGFloat) {
        guard let cg else { return }
        cg.saveGState()
        cg.setShadow(
            offset: .zero,
            blur: 18,
            color: accent.withAlphaComponent(0.45).cgColor
        )
        cg.addPath(path)
        cg.setStrokeColor(accent.withAlphaComponent(0.85).cgColor)
        cg.setLineWidth(2 / scale)
        cg.strokePath()
        cg.restoreGState()
    }

    /// 缩略图上的最小信息：App 图标角标 + 最小化标记。
    /// 窗口标题不再显示——Command+Tab 只报 App 名，标题交给缩略图本身。
    func drawCardOverlay(_ card: SwitcherCard, in rect: CGRect, isSelected: Bool) {
        let badgeSide: CGFloat = 22
        let badgeRect = CGRect(
            x: rect.minX + 8,
            y: rect.minY + 8,
            width: badgeSide,
            height: badgeSide
        )
        fillRoundedRect(
            badgeRect,
            radius: 6,
            color: NSColor(calibratedWhite: 0, alpha: 0.42)
        )
        drawAppIcon(card, in: badgeRect.insetBy(dx: 3, dy: 3))

        if card.isMinimized {
            let font = NSFont.systemFont(ofSize: 10, weight: .medium)
            let text = "已最小化"
            let pillRect = CGRect(
                x: rect.minX + 8,
                y: rect.maxY - 8 - 18,
                width: textWidth(text, font: font) + 14,
                height: 18
            )
            drawPill(
                text: text,
                in: pillRect,
                font: font,
                textColor: NSColor(calibratedWhite: 1, alpha: 0.82)
            )
        }
    }

    func drawAppIcon(_ card: SwitcherCard, in rect: CGRect) {
        if let icon = card.icon, icon.size.width > 0, icon.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .high
            icon.draw(
                in: rect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
            NSGraphicsContext.restoreGraphicsState()
            return
        }

        guard let cg else { return }
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
        cg.clip()
        let top = card.accent.blended(withFraction: 0.22, of: .white) ?? card.accent
        let bottom = card.accent.blended(withFraction: 0.32, of: .black) ?? card.accent
        if let gradient = makeLinearGradient(
            colors: [top, bottom],
            locations: [0, 1]
        ) {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        cg.restoreGState()

        let initial = String(card.appName.prefix(1))
        drawText(
            initial,
            font: NSFont.systemFont(ofSize: 10, weight: .bold),
            color: .white,
            in: rect.insetBy(dx: 0, dy: 1.5),
            alignment: .center,
            lineBreakMode: .byClipping
        )
    }

    func drawPill(text: String, in rect: CGRect, font: NSFont, textColor: NSColor) {
        guard let cg else { return }
        let path = CGPath(
            roundedRect: rect,
            cornerWidth: rect.height / 2,
            cornerHeight: rect.height / 2,
            transform: nil
        )
        cg.saveGState()
        cg.addPath(path)
        cg.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.45).cgColor)
        cg.fillPath()
        cg.addPath(path)
        cg.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.16).cgColor)
        cg.setLineWidth(1)
        cg.strokePath()
        cg.restoreGState()

        drawText(
            text,
            font: font,
            color: textColor,
            in: CGRect(x: rect.minX, y: rect.minY + 2, width: rect.width, height: rect.height - 2),
            alignment: .center,
            lineBreakMode: .byClipping
        )
    }
}

// MARK: - 占位缩略图

private extension SwitcherView {
    func drawThumbnail(_ card: SwitcherCard, in rect: CGRect, cardPath: CGPath) {
        guard let cg else { return }
        cg.saveGState()
        cg.addPath(cardPath)
        cg.clip()
        cg.clip(to: rect)

        if let image = card.thumbnail, image.size.width > 0, image.size.height > 0 {
            drawAspectFillImage(image, in: rect)
        } else {
            switch card.kind {
            case .code:
                drawCodeThumbnail(in: rect, accent: card.accent)
            case .browser:
                drawBrowserThumbnail(in: rect, accent: card.accent)
            case .xangsu:
                drawXangsuThumbnail(in: rect, accent: card.accent)
            case .terminal:
                drawTerminalThumbnail(in: rect, accent: card.accent)
            case .generic:
                drawGenericThumbnail(in: rect, accent: card.accent)
            }
        }
        cg.restoreGState()
    }

    func drawAspectFillImage(_ image: NSImage, in rect: CGRect) {
        let imageSize = image.size
        guard imageSize.width > 0, imageSize.height > 0 else { return }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let drawSize = CGSize(
            width: imageSize.width * scale,
            height: imageSize.height * scale
        )
        let drawRect = CGRect(
            x: rect.midX - drawSize.width / 2,
            y: rect.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        image.draw(
            in: drawRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    func drawCodeThumbnail(in rect: CGRect, accent: NSColor) {
        guard let cg else { return }
        let base = NSColor(srgbRed: 0.105, green: 0.105, blue: 0.115, alpha: 1)
        cg.setFillColor(base.cgColor)
        cg.fill(rect)

        let tabBar = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 16)
        cg.setFillColor(NSColor(srgbRed: 0.145, green: 0.145, blue: 0.155, alpha: 1).cgColor)
        cg.fill(tabBar)
        drawTrafficLights(x: rect.minX + 9, y: rect.minY + 6.3)

        // 活动栏 + 资源管理器侧栏。
        cg.setFillColor(NSColor(srgbRed: 0.165, green: 0.165, blue: 0.18, alpha: 1).cgColor)
        cg.fill(CGRect(x: rect.minX, y: rect.minY + 16, width: 16, height: rect.height - 16))
        for index in 0..<4 {
            let iconRect = CGRect(
                x: rect.minX + 6,
                y: rect.minY + 29 + CGFloat(index) * 14,
                width: 4,
                height: 4
            )
            cg.setFillColor(
                index == 0
                    ? accent.withAlphaComponent(0.9).cgColor
                    : NSColor(calibratedWhite: 1, alpha: 0.16).cgColor
            )
            cg.fillEllipse(in: iconRect)
        }

        cg.setFillColor(NSColor(srgbRed: 0.135, green: 0.135, blue: 0.15, alpha: 1).cgColor)
        cg.fill(CGRect(x: rect.minX + 16, y: rect.minY + 16, width: 32, height: rect.height - 16))
        for index in 0..<6 {
            let y = rect.minY + 28 + CGFloat(index) * 10.5
            let width: CGFloat = index == 0 ? 20 : (index == 1 ? 16 : 18)
            fillRoundedRect(
                CGRect(x: rect.minX + 23, y: y, width: width, height: 2.4),
                radius: 1.2,
                color: NSColor(calibratedWhite: 1, alpha: index == 0 ? 0.25 : 0.12)
            )
        }

        let editor = CGRect(
            x: rect.minX + 48,
            y: rect.minY + 16,
            width: rect.width - 48,
            height: rect.height - 16
        )
        cg.setFillColor(NSColor(srgbRed: 0.117, green: 0.117, blue: 0.128, alpha: 1).cgColor)
        cg.fill(editor)

        // 当前行高亮。
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.035).cgColor)
        cg.fill(CGRect(x: editor.minX, y: editor.minY + 34, width: editor.width, height: 9))

        // 行号槽。
        for index in 0..<8 {
            fillRoundedRect(
                CGRect(
                    x: editor.minX + 6,
                    y: editor.minY + 11 + CGFloat(index) * 9.5,
                    width: 2.2,
                    height: 2.2
                ),
                radius: 1.1,
                color: NSColor(calibratedWhite: 1, alpha: 0.12)
            )
        }

        let blue = NSColor(srgbRed: 0.35, green: 0.60, blue: 0.98, alpha: 1)
        let orange = NSColor(srgbRed: 0.91, green: 0.56, blue: 0.36, alpha: 1)
        let green = NSColor(srgbRed: 0.48, green: 0.76, blue: 0.45, alpha: 1)
        let purple = NSColor(srgbRed: 0.74, green: 0.55, blue: 0.95, alpha: 1)
        let yellow = NSColor(srgbRed: 0.87, green: 0.77, blue: 0.43, alpha: 1)
        let gray = NSColor(calibratedWhite: 1, alpha: 0.28)

        func codeBar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: NSColor) {
            fillRoundedRect(
                CGRect(x: x, y: editor.minY + y, width: width, height: 2.5),
                radius: 1.25,
                color: color
            )
        }

        let x = editor.minX + 15
        codeBar(x, 12, 26, blue)
        codeBar(x + 31, 12, 17, gray)
        codeBar(x + 5, 21.5, 39, orange)
        codeBar(x + 5, 31, 22, green)
        codeBar(x + 31, 31, 28, gray)
        codeBar(x + 10, 40.5, 31, purple)
        codeBar(x + 45, 40.5, 12, orange)
        codeBar(x, 50, 18, gray)
        codeBar(x + 22, 50, 30, blue)
        codeBar(x + 56, 50, 9, gray)
        codeBar(x + 5, 59.5, 24, yellow)
        codeBar(x + 5, 69, 42, gray)
        codeBar(x + 5, 78.5, 15, blue)
        codeBar(x + 24, 78.5, 22, orange)

        // 光标。
        cg.setFillColor(accent.withAlphaComponent(0.85).cgColor)
        cg.fill(CGRect(x: x + 74, y: editor.minY + 30, width: 1.2, height: 7.5))

        // 右侧 minimap，让编辑器在 196px 宽度里仍然有完整窗口感。
        let minimapX = rect.maxX - 18
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.025).cgColor)
        cg.fill(CGRect(x: minimapX, y: editor.minY, width: 18, height: editor.height))
        let minimapColors = [blue, orange, green, purple, gray, yellow]
        for index in 0..<15 {
            let color = minimapColors[index % minimapColors.count]
            let width: CGFloat = [7.0, 10.0, 5.0, 8.0][index % 4]
            fillRoundedRect(
                CGRect(
                    x: minimapX + 4,
                    y: editor.minY + 6 + CGFloat(index) * 5.3,
                    width: width,
                    height: 1.1
                ),
                radius: 0.55,
                color: color.withAlphaComponent(index % 3 == 0 ? 0.34 : 0.22)
            )
        }
    }

    func drawBrowserThumbnail(in rect: CGRect, accent: NSColor) {
        guard let cg else { return }
        cg.setFillColor(NSColor(srgbRed: 0.93, green: 0.945, blue: 0.965, alpha: 1).cgColor)
        cg.fill(rect)

        let chrome = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 20)
        cg.setFillColor(NSColor(srgbRed: 0.87, green: 0.895, blue: 0.925, alpha: 1).cgColor)
        cg.fill(chrome)
        drawTrafficLights(x: rect.minX + 9, y: rect.minY + 8.2)

        // 地址栏。
        fillRoundedRect(
            CGRect(x: rect.minX + 42, y: rect.minY + 5, width: 108, height: 10),
            radius: 5,
            color: NSColor(calibratedWhite: 1, alpha: 0.78)
        )
        cg.setFillColor(NSColor(srgbRed: 0.20, green: 0.68, blue: 0.42, alpha: 0.9).cgColor)
        cg.fillEllipse(in: CGRect(x: rect.minX + 48, y: rect.minY + 9, width: 2.4, height: 2.4))
        fillRoundedRect(
            CGRect(x: rect.minX + 54, y: rect.minY + 9.2, width: 48, height: 1.8),
            radius: 0.9,
            color: NSColor(calibratedWhite: 0.35, alpha: 0.45)
        )

        // 页面。
        let page = CGRect(
            x: rect.minX + 8,
            y: rect.minY + 28,
            width: rect.width - 16,
            height: rect.height - 36
        )
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 1).cgColor)
        cg.fill(page)

        cg.setFillColor(accent.cgColor)
        cg.fillEllipse(in: CGRect(x: page.minX + 8, y: page.minY + 6, width: 4.2, height: 4.2))
        fillRoundedRect(
            CGRect(x: page.minX + 16, y: page.minY + 7, width: 18, height: 2.2),
            radius: 1.1,
            color: NSColor(calibratedWhite: 0.24, alpha: 0.7)
        )
        for index in 0..<3 {
            fillRoundedRect(
                CGRect(
                    x: page.minX + 58 + CGFloat(index) * 22,
                    y: page.minY + 7,
                    width: 14,
                    height: 2,
                ),
                radius: 1,
                color: NSColor(calibratedWhite: 0.45, alpha: 0.4)
            )
        }

        // Hero 区：用强调色渐变撑出页面层级。
        let hero = CGRect(
            x: page.minX + 8,
            y: page.minY + 16,
            width: 86,
            height: 30
        )
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: hero, cornerWidth: 4, cornerHeight: 4, transform: nil))
        cg.clip()
        if let gradient = makeLinearGradient(
            colors: [accent, accent.blended(withFraction: 0.4, of: .black) ?? accent],
            locations: [0, 1]
        ) {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: hero.minX, y: hero.minY),
                end: CGPoint(x: hero.maxX, y: hero.maxY),
                options: []
            )
        }
        fillRoundedRect(
            CGRect(x: hero.minX + 7, y: hero.minY + 7, width: 34, height: 3),
            radius: 1.5,
            color: NSColor(calibratedWhite: 1, alpha: 0.9)
        )
        fillRoundedRect(
            CGRect(x: hero.minX + 7, y: hero.minY + 13, width: 48, height: 2),
            radius: 1,
            color: NSColor(calibratedWhite: 1, alpha: 0.55)
        )
        fillRoundedRect(
            CGRect(x: hero.minX + 7, y: hero.minY + 20, width: 20, height: 4),
            radius: 2,
            color: NSColor(calibratedWhite: 1, alpha: 0.22)
        )
        cg.restoreGState()

        // 右侧两张内容卡。
        for index in 0..<2 {
            let card = CGRect(
                x: page.minX + 100,
                y: page.minY + 16 + CGFloat(index) * 17,
                width: page.width - 108,
                height: 14
            )
            fillRoundedRect(
                card,
                radius: 3,
                color: NSColor(srgbRed: 0.945, green: 0.955, blue: 0.97, alpha: 1)
            )
            fillRoundedRect(
                CGRect(x: card.minX + 4, y: card.minY + 4, width: 16, height: 6),
                radius: 2,
                color: accent.withAlphaComponent(0.18)
            )
            fillRoundedRect(
                CGRect(x: card.minX + 23, y: card.minY + 5, width: 24, height: 1.6),
                radius: 0.8,
                color: NSColor(calibratedWhite: 0.4, alpha: 0.35)
            )
        }

        // 底部三张内容卡。
        for index in 0..<3 {
            let card = CGRect(
                x: page.minX + 8 + CGFloat(index) * 57,
                y: page.minY + 52,
                width: 50,
                height: 16
            )
            fillRoundedRect(
                card,
                radius: 3,
                color: NSColor(srgbRed: 0.955, green: 0.963, blue: 0.975, alpha: 1)
            )
            cg.setFillColor(accent.withAlphaComponent(0.45).cgColor)
            cg.fill(CGRect(x: card.minX, y: card.minY, width: 3, height: card.height))
            fillRoundedRect(
                CGRect(x: card.minX + 6, y: card.minY + 5, width: 30, height: 1.6),
                radius: 0.8,
                color: NSColor(calibratedWhite: 0.35, alpha: 0.35)
            )
        }
    }

    func drawXangsuThumbnail(in rect: CGRect, accent: NSColor) {
        guard let cg else { return }
        let purple = NSColor(srgbRed: 0.34, green: 0.13, blue: 0.78, alpha: 1)
        let blue = NSColor(srgbRed: 0.08, green: 0.38, blue: 0.92, alpha: 1)
        cg.saveGState()
        cg.clip(to: rect)
        if let gradient = makeLinearGradient(colors: [purple, blue], locations: [0, 1]) {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.minX, y: rect.minY),
                end: CGPoint(x: rect.maxX, y: rect.maxY),
                options: []
            )
        }
        if let glow = makeRadialGradient(
            colors: [
                NSColor(srgbRed: 0.98, green: 0.35, blue: 0.78, alpha: 0.35),
                NSColor(srgbRed: 0.98, green: 0.35, blue: 0.78, alpha: 0),
            ],
            locations: [0, 1]
        ) {
            cg.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: rect.maxX - 24, y: rect.minY + 8),
                startRadius: 0,
                endCenter: CGPoint(x: rect.maxX - 24, y: rect.minY + 8),
                endRadius: 52,
                options: []
            )
        }
        cg.restoreGState()

        let chrome = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 16)
        cg.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.20).cgColor)
        cg.fill(chrome)
        drawTrafficLights(x: rect.minX + 9, y: rect.minY + 6.3)
        fillRoundedRect(
            CGRect(x: rect.midX - 20, y: rect.minY + 6, width: 40, height: 4),
            radius: 2,
            color: NSColor(calibratedWhite: 1, alpha: 0.16)
        )

        // 预览框。
        let preview = CGRect(
            x: rect.minX + 30,
            y: rect.minY + 25,
            width: 110,
            height: 61
        )
        cg.saveGState()
        cg.addPath(CGPath(roundedRect: preview, cornerWidth: 6, cornerHeight: 6, transform: nil))
        cg.clip()
        cg.setFillColor(NSColor(calibratedWhite: 0, alpha: 0.38).cgColor)
        cg.fill(preview)
        if let skin = makeRadialGradient(
            colors: [
                NSColor(srgbRed: 0.99, green: 0.68, blue: 0.52, alpha: 0.85),
                NSColor(srgbRed: 0.74, green: 0.34, blue: 0.76, alpha: 0.28),
                NSColor(srgbRed: 0.32, green: 0.22, blue: 0.62, alpha: 0.05),
            ],
            locations: [0, 0.55, 1]
        ) {
            cg.drawRadialGradient(
                skin,
                startCenter: CGPoint(x: preview.midX, y: preview.midY - 4),
                startRadius: 0,
                endCenter: CGPoint(x: preview.midX, y: preview.midY - 4),
                endRadius: 44,
                options: []
            )
        }
        // 抽象人像：头 + 肩。
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.62).cgColor)
        cg.fillEllipse(in: CGRect(x: preview.midX - 8, y: preview.minY + 15, width: 16, height: 17))
        cg.addPath(
            CGPath(
                roundedRect: CGRect(x: preview.midX - 19, y: preview.minY + 30, width: 38, height: 28),
                cornerWidth: 15,
                cornerHeight: 15,
                transform: nil
            )
        )
        cg.fillPath()
        cg.restoreGState()

        // AR 预览的四角定位框。
        cg.saveGState()
        cg.setStrokeColor(NSColor(calibratedWhite: 1, alpha: 0.78).cgColor)
        cg.setLineWidth(1.2)
        let bracket: CGFloat = 7
        let inset: CGFloat = 7
        let corners = [
            (CGPoint(x: preview.minX + inset, y: preview.minY + inset), 1.0, 1.0),
            (CGPoint(x: preview.maxX - inset, y: preview.minY + inset), -1.0, 1.0),
            (CGPoint(x: preview.minX + inset, y: preview.maxY - inset), 1.0, -1.0),
            (CGPoint(x: preview.maxX - inset, y: preview.maxY - inset), -1.0, -1.0),
        ] as [(CGPoint, CGFloat, CGFloat)]
        for (point, dx, dy) in corners {
            cg.move(to: point)
            cg.addLine(to: CGPoint(x: point.x + bracket * dx, y: point.y))
            cg.move(to: point)
            cg.addLine(to: CGPoint(x: point.x, y: point.y + bracket * dy))
        }
        cg.strokePath()
        cg.restoreGState()

        // 预览框底部的小播放按钮。
        fillRoundedRect(
            CGRect(x: preview.midX - 6, y: preview.maxY - 11, width: 12, height: 7),
            radius: 3.5,
            color: NSColor(calibratedWhite: 1, alpha: 0.85)
        )
        cg.setFillColor(NSColor(srgbRed: 0.20, green: 0.15, blue: 0.45, alpha: 1).cgColor)
        cg.move(to: CGPoint(x: preview.midX - 1.5, y: preview.maxY - 9.2))
        cg.addLine(to: CGPoint(x: preview.midX - 1.5, y: preview.maxY - 5.8))
        cg.addLine(to: CGPoint(x: preview.midX + 2.2, y: preview.maxY - 7.5))
        cg.closePath()
        cg.fillPath()

        // 右侧参数面板。
        let panel = CGRect(
            x: preview.maxX + 8,
            y: preview.minY,
            width: rect.maxX - preview.maxX - 16,
            height: preview.height
        )
        fillRoundedRect(panel, radius: 4, color: NSColor(calibratedWhite: 0, alpha: 0.22))
        for index in 0..<3 {
            let y = panel.minY + 9 + CGFloat(index) * 15
            fillRoundedRect(
                CGRect(x: panel.minX + 5, y: y, width: panel.width - 10, height: 1.6),
                radius: 0.8,
                color: NSColor(calibratedWhite: 1, alpha: 0.16)
            )
            cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.72).cgColor)
            cg.fillEllipse(in: CGRect(x: panel.minX + 8 + CGFloat(index) * 5, y: y - 1.6, width: 4.8, height: 4.8))
        }

        // 底部时间轴。
        let timeline = CGRect(
            x: rect.minX + 10,
            y: rect.maxY - 12,
            width: rect.width - 20,
            height: 10
        )
        fillRoundedRect(timeline, radius: 3, color: NSColor(calibratedWhite: 0, alpha: 0.26))
        let clips: [(CGFloat, CGFloat, NSColor)] = [
            (10, 28, NSColor(srgbRed: 0.98, green: 0.38, blue: 0.76, alpha: 0.85)),
            (40, 22, NSColor(srgbRed: 0.24, green: 0.78, blue: 0.97, alpha: 0.8)),
            (64, 34, NSColor(srgbRed: 0.62, green: 0.43, blue: 1.0, alpha: 0.8)),
            (100, 18, NSColor(calibratedWhite: 1, alpha: 0.18)),
        ]
        for (x, width, color) in clips {
            fillRoundedRect(
                CGRect(x: timeline.minX + x, y: timeline.minY + 2, width: width, height: 6),
                radius: 2,
                color: color
            )
        }
        cg.setFillColor(NSColor(calibratedWhite: 1, alpha: 0.9).cgColor)
        cg.fill(CGRect(x: timeline.minX + 70, y: timeline.minY + 0.5, width: 1, height: 9))
    }

    func drawTerminalThumbnail(in rect: CGRect, accent: NSColor) {
        guard let cg else { return }
        cg.setFillColor(NSColor(srgbRed: 0.035, green: 0.05, blue: 0.07, alpha: 1).cgColor)
        cg.fill(rect)
        cg.saveGState()
        cg.clip(to: rect)
        if let glow = makeRadialGradient(
            colors: [
                accent.withAlphaComponent(0.16),
                accent.withAlphaComponent(0),
            ],
            locations: [0, 1]
        ) {
            cg.drawRadialGradient(
                glow,
                startCenter: CGPoint(x: rect.minX + 30, y: rect.minY + 30),
                startRadius: 0,
                endCenter: CGPoint(x: rect.minX + 30, y: rect.minY + 30),
                endRadius: 90,
                options: []
            )
        }
        cg.restoreGState()

        let chrome = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 16)
        cg.setFillColor(NSColor(srgbRed: 0.075, green: 0.095, blue: 0.125, alpha: 1).cgColor)
        cg.fill(chrome)
        drawTrafficLights(x: rect.minX + 9, y: rect.minY + 6.3)
        fillRoundedRect(
            CGRect(x: rect.midX - 16, y: rect.minY + 6.3, width: 32, height: 3.4),
            radius: 1.7,
            color: NSColor(calibratedWhite: 1, alpha: 0.12)
        )

        let green = NSColor(srgbRed: 0.35, green: 0.90, blue: 0.56, alpha: 1)
        let cyan = NSColor(srgbRed: 0.28, green: 0.78, blue: 1.0, alpha: 1)
        let white = NSColor(calibratedWhite: 0.82, alpha: 0.9)
        let dim = NSColor(calibratedWhite: 0.68, alpha: 0.30)

        func prompt(at y: CGFloat) {
            cg.setFillColor(green.cgColor)
            cg.move(to: CGPoint(x: rect.minX + 10, y: y))
            cg.addLine(to: CGPoint(x: rect.minX + 13.5, y: y + 2))
            cg.addLine(to: CGPoint(x: rect.minX + 10, y: y + 4))
            cg.closePath()
            cg.fillPath()
        }

        func line(_ y: CGFloat, _ bars: [(CGFloat, CGFloat, NSColor)]) {
            for (x, width, color) in bars {
                fillRoundedRect(
                    CGRect(x: rect.minX + x, y: y, width: width, height: 2.5),
                    radius: 1.25,
                    color: color
                )
            }
        }

        prompt(at: rect.minY + 26)
        line(rect.minY + 26, [(19, 28, white), (50, 16, dim)])
        line(rect.minY + 37, [(19, 96, dim)])
        line(rect.minY + 48, [(19, 48, dim), (70, 34, dim)])
        prompt(at: rect.minY + 59)
        line(rect.minY + 59, [(19, 54, cyan), (76, 20, white)])
        line(rect.minY + 70, [(19, 118, dim)])
        prompt(at: rect.minY + 81)
        line(rect.minY + 81, [(19, 24, white), (46, 64, green.withAlphaComponent(0.75))])
        cg.setFillColor(NSColor(calibratedWhite: 0.9, alpha: 0.78).cgColor)
        cg.fill(CGRect(x: rect.minX + 114, y: rect.minY + 78.5, width: 3.6, height: 8))
        line(rect.minY + 92, [(19, 82, dim)])
    }

    func drawGenericThumbnail(in rect: CGRect, accent: NSColor) {
        guard let cg else { return }
        if let gradient = makeLinearGradient(
            colors: [
                NSColor(srgbRed: 0.22, green: 0.235, blue: 0.265, alpha: 1),
                NSColor(srgbRed: 0.15, green: 0.16, blue: 0.18, alpha: 1),
            ],
            locations: [0, 1]
        ) {
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        cg.setFillColor(NSColor(srgbRed: 0.10, green: 0.11, blue: 0.125, alpha: 1).cgColor)
        cg.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 16))
        drawTrafficLights(x: rect.minX + 9, y: rect.minY + 6.3)
        fillRoundedRect(
            CGRect(x: rect.minX + 8, y: rect.minY + 25, width: 36, height: rect.height - 33),
            radius: 5,
            color: NSColor(calibratedWhite: 1, alpha: 0.055)
        )
        for index in 0..<4 {
            fillRoundedRect(
                CGRect(
                    x: rect.minX + 15,
                    y: rect.minY + 34 + CGFloat(index) * 12,
                    width: index == 0 ? 20 : 16,
                    height: 2.3
                ),
                radius: 1.15,
                color: NSColor(calibratedWhite: 1, alpha: index == 0 ? 0.28 : 0.12)
            )
        }
        let content = CGRect(
            x: rect.minX + 52,
            y: rect.minY + 26,
            width: rect.width - 60,
            height: rect.height - 34
        )
        fillRoundedRect(content, radius: 5, color: NSColor(calibratedWhite: 1, alpha: 0.06))
        fillRoundedRect(
            CGRect(x: content.minX + 8, y: content.minY + 8, width: content.width - 16, height: 20),
            radius: 3,
            color: accent.withAlphaComponent(0.16)
        )
        for index in 0..<3 {
            fillRoundedRect(
                CGRect(
                    x: content.minX + 8,
                    y: content.minY + 36 + CGFloat(index) * 8,
                    width: content.width - 16 - CGFloat(index) * 10,
                    height: 2.2
                ),
                radius: 1.1,
                color: NSColor(calibratedWhite: 1, alpha: 0.12)
            )
        }
    }

    func drawTrafficLights(x: CGFloat, y: CGFloat) {
        guard let cg else { return }
        let colors = [
            NSColor(srgbRed: 1.0, green: 0.36, blue: 0.32, alpha: 0.95),
            NSColor(srgbRed: 0.99, green: 0.73, blue: 0.16, alpha: 0.95),
            NSColor(srgbRed: 0.14, green: 0.77, blue: 0.25, alpha: 0.95),
        ]
        for (index, color) in colors.enumerated() {
            cg.setFillColor(color.cgColor)
            cg.fillEllipse(
                in: CGRect(
                    x: x + CGFloat(index) * 6.2,
                    y: y,
                    width: 3.4,
                    height: 3.4
                )
            )
        }
    }
}

// MARK: - 绘图基础

private extension SwitcherView {
    func makeLinearGradient(colors: [NSColor], locations: [CGFloat]) -> CGGradient? {
        CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors.map { $0.cgColor } as CFArray,
            locations: locations
        )
    }

    func makeRadialGradient(colors: [NSColor], locations: [CGFloat]) -> CGGradient? {
        CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors.map { $0.cgColor } as CFArray,
            locations: locations
        )
    }

    func fillRoundedRect(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        guard let cg else { return }
        cg.addPath(
            CGPath(
                roundedRect: rect,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
        )
        cg.setFillColor(color.cgColor)
        cg.fillPath()
    }

    func textWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    func drawText(
        _ text: String,
        font: NSFont,
        color: NSColor,
        in rect: CGRect,
        alignment: NSTextAlignment = .left,
        lineBreakMode: NSLineBreakMode = .byTruncatingTail
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = lineBreakMode
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        NSAttributedString(string: text, attributes: attributes).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
    }

    func drawTitle(_ title: String, font: NSFont, color: NSColor, in rect: CGRect) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
        let maxHeight = ceil(font.ascender - font.descender) * 2 + 1
        var display = title

        if measuredHeight(title, width: rect.width, attributes: attributes) > maxHeight {
            var candidate = title
            var found = false
            while !candidate.isEmpty {
                candidate.removeLast()
                let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = trimmed + "…"
                if measuredHeight(text, width: rect.width, attributes: attributes) <= maxHeight {
                    display = text
                    found = true
                    break
                }
            }
            if !found {
                display = "…"
            }
        }

        NSAttributedString(string: display, attributes: attributes).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
    }

    func measuredHeight(
        _ text: String,
        width: CGFloat,
        attributes: [NSAttributedString.Key: Any]
    ) -> CGFloat {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        return ceil(bounds.height)
    }
}
