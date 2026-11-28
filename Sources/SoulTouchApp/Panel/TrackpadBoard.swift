import SoulTouchCore
import AppKit
import SwiftUI

/// 触控板画布：一块静态玻璃板 + 网格/区域层 + 可选的热力图和实时触点层。
///
/// 实时层单独观察 `LiveTouchModel`，所以 30/60/120 帧只重画触点和轨迹，
/// 不会带着整块面板、检查器或手势列表一起重算。画布本身只消费快照，不读硬件。
struct TrackpadBoard: View {
    let trackpad: TrackpadConfig
    let live: LiveTouchModel
    var showLive: Bool = false
    var showHeatmap: Bool = false
    var spatial = SpatialHeatmapModel()
    var selectedZoneIDs: Set<String> = []
    var summaries: [String: String] = [:]
    var preview: BoardGesturePreview? = nil
    var onSelectZones: (([String]) -> Void)? = nil
    var onToggleZone: ((String) -> Void)? = nil
    var onRegionsChanged: (([TrackpadRegion]) -> Void)? = nil
    var contextMenu: ((String?) -> NSMenu)? = nil

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // 静态材质与实时触点分层，触摸帧不驱动背景重算。
                BoardBackground()

                ZStack {
                    BoardTexture()

                    if showHeatmap {
                        HeatmapLayer(model: spatial)
                        .allowsHitTesting(false)
                    }

                    ZoneGridOverlay(
                        regions: trackpad.regions,
                        selectedIDs: selectedZoneIDs,
                        summaries: summaries,
                        onSelectZones: onSelectZones,
                        onToggleZone: onToggleZone,
                        onRegionsChanged: onRegionsChanged
                    )

                    if showLive {
                        LiveContactLayer(live: live, trackpad: trackpad)
                            .allowsHitTesting(false)
                    }

                    if let preview {
                        GesturePreviewLayer(
                            preview: preview,
                            size: proxy.size,
                            regions: trackpad.regions
                        )
                        .allowsHitTesting(false)
                    }

                }
                .clipShape(RoundedRectangle(cornerRadius: PanelTheme.boardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PanelTheme.boardRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.24), Color.white.opacity(0.035)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
                if let contextMenu {
                    BoardContextMenuSurface { point in
                        let region = trackpad.regions.first {
                            point.x >= $0.x && point.x <= $0.x + $0.width
                                && point.y >= $0.y && point.y <= $0.y + $0.height
                        }
                        return contextMenu(region?.id)
                    }
                    .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("触控板布局")
    }
}

/// 外侧角继承整块触控板的圆角；内部格角保持方正。
private func cellShape(for region: TrackpadRegion) -> UnevenRoundedRectangle {
    let atLeft = region.x < 0.000001
    let atTop = region.y < 0.000001
    let atRight = region.x + region.width > 0.999999
    let atBottom = region.y + region.height > 0.999999
    let outer = PanelTheme.boardRadius - 0.35
    return UnevenRoundedRectangle(
        topLeadingRadius: atTop && atLeft ? outer : 0,
        bottomLeadingRadius: atBottom && atLeft ? outer : 0,
        bottomTrailingRadius: atBottom && atRight ? outer : 0,
        topTrailingRadius: atTop && atRight ? outer : 0
    )
}

// MARK: - 静态表面

/// 静态板面：渐变与内部高光；不加外阴影，避免滚动容器将阴影裁成方框。
private struct BoardBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PanelTheme.boardRadius, style: .continuous)
        shape
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.050, green: 0.082, blue: 0.115),
                        Color(red: 0.022, green: 0.038, blue: 0.056),
                        Color(red: 0.011, green: 0.019, blue: 0.031),
                    ],
                    startPoint: .init(x: 0.15, y: 0),
                    endPoint: .init(x: 0.85, y: 1)
                )
            )
            .overlay {
                Canvas { context, size in
                    guard size.width > 1, size.height > 1 else { return }
                    context.fill(
                        Path(ellipseIn: CGRect(
                            x: -size.width * 0.22,
                            y: -size.height * 0.52,
                            width: size.width * 1.25,
                            height: size.height * 1.05
                        )),
                        with: .radialGradient(
                            Gradient(colors: [Color.white.opacity(0.105), Color.white.opacity(0)]),
                            center: CGPoint(x: size.width * 0.38, y: size.height * 0.04),
                            startRadius: 0,
                            endRadius: size.height * 0.82
                        )
                    )
                    context.fill(
                        Path(ellipseIn: CGRect(
                            x: size.width * 0.15,
                            y: size.height * 0.72,
                            width: size.width * 0.7,
                            height: size.height * 0.55
                        )),
                        with: .radialGradient(
                            Gradient(colors: [Color.white.opacity(0.035), Color.white.opacity(0)]),
                            center: CGPoint(x: size.width * 0.5, y: size.height * 0.9),
                            startRadius: 0,
                            endRadius: size.height * 0.5
                        )
                    )
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }
    }
}

/// 细网格纹理；只随尺寸变化重画。
private struct BoardTexture: View {
    var body: some View {
        Canvas { context, size in
            guard size.width > 1, size.height > 1 else { return }
            var path = Path()
            let columns = 10
            let rows = 6
            for index in 1..<columns {
                let x = size.width * CGFloat(index) / CGFloat(columns)
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
            }
            for index in 1..<rows {
                let y = size.height * CGFloat(index) / CGFloat(rows)
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(path, with: .color(Color.white.opacity(0.028)), lineWidth: 0.7)
        }
    }
}

// MARK: - 热力图

private struct HeatmapLayer: View {
    @ObservedObject var model: SpatialHeatmapModel
    var body: some View {
        Canvas { context, size in
            let cellWidth = size.width / Double(SpatialHeatmap.columns)
            let cellHeight = size.height / Double(SpatialHeatmap.rows)
            for (index, count) in model.map.bins.enumerated() where count > 0 {
                let intensity = UsageHeatScale.intensity(count: Int(count))
                let color = intensity < 0.5
                    ? Color(red: 0.15 + intensity * 1.7, green: 0.82, blue: 0.25 - intensity * 0.3)
                    : Color(red: 1, green: 0.82 - (intensity - 0.5) * 1.35, blue: 0.1)
                let rect = CGRect(x: Double(index % SpatialHeatmap.columns) * cellWidth,
                                  y: Double(index / SpatialHeatmap.columns) * cellHeight,
                                  width: cellWidth + 0.5, height: cellHeight + 0.5)
                context.fill(Path(rect), with: .color(color.opacity(0.6)))
            }
        }
        .blur(radius: 2)
    }
}

// MARK: - 网格与选择

private struct ZoneGridOverlay: View {
    let regions: [TrackpadRegion]
    let selectedIDs: Set<String>
    let summaries: [String: String]
    var onSelectZones: (([String]) -> Void)?
    var onToggleZone: ((String) -> Void)?
    var onRegionsChanged: (([TrackpadRegion]) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: [TrackpadRegion]?
    @State private var baseline: [TrackpadRegion]?
    @State private var activeLine: ZoneLineGroup?
    @State private var hoveredLineID: String?
    @State private var hoveredZoneID: String?
    @State private var selectionStart: CGPoint?
    @State private var selectionCurrent: CGPoint?
    @State private var selecting = false

    private var current: [TrackpadRegion] { draft ?? regions }

    private var lines: [ZoneLineGroup] {
        ZoneLayout.lines(in: current).filter {
            $0.coordinate > 0.0005 && $0.coordinate < 0.9995
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                ForEach(current) { region in
                    zoneView(region, size: size)
                }
                linesLayer(size: size)
                intersectionsLayer(size: size)
                selectionLayer(size: size)
                hintLayer(size: size)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(editorGesture(size: size))
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    updateHover(at: point, size: size)
                case .ended:
                    hoveredLineID = nil
                    hoveredZoneID = nil
                    NSCursor.arrow.set()
                }
            }
        }
    }

    private func zoneView(_ region: TrackpadRegion, size: CGSize) -> some View {
        let rect = CGRect(
            x: region.x * size.width,
            y: region.y * size.height,
            width: region.width * size.width,
            height: region.height * size.height
        ).insetBy(dx: 0.35, dy: 0.35)
        let selected = selectedIDs.contains(region.id)
        let hovered = region.id == hoveredZoneID
        let summary = summaries[region.id]

        return cellShape(for: region)
            .fill(
                selected
                    ? PanelTheme.accent.opacity(0.10)
                    : Color.white.opacity(hovered ? 0.04 : 0)
            )
            .overlay {
                cellShape(for: region)
                    .strokeBorder(
                        selected
                            ? PanelTheme.accent.opacity(0.92)
                            : Color.white.opacity(hovered ? 0.16 : 0),
                        lineWidth: selected ? 1.6 : 0.8
                    )
            }
            .overlay(alignment: .topLeading) {
                if rect.width > 46, rect.height > 24 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ZoneLayout.addresses(in: regions)[region.id] ?? region.id)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(Color.white.opacity(selected ? 0.92 : 0.56))
                            .lineLimit(1)
                        if let summary, rect.height > 42 {
                            Text(summary)
                                .font(.system(size: 8.5))
                                .foregroundStyle(Color.white.opacity(0.38))
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 8)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: max(1, rect.width), height: max(1, rect.height))
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: selected)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("区域 \(ZoneLayout.addresses(in: regions)[region.id] ?? region.id)")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func linesLayer(size: CGSize) -> some View {
        ForEach(lines) { line in
            let active = activeLine.map { Set($0.edges).isSubset(of: Set(line.edges)) } ?? false
            let hovered = hoveredLineID == line.id
            ForEach(Array(line.segments.enumerated()), id: \.offset) { item in
                lineSegment(item.element, line: line, size: size, active: active, hovered: hovered)
            }
        }
    }

    private func lineSegment(
        _ segment: ClosedRange<Double>,
        line: ZoneLineGroup,
        size: CGSize,
        active: Bool,
        hovered: Bool
    ) -> some View {
        let vertical = line.axis == .vertical
        let length = CGFloat(segment.upperBound - segment.lowerBound)
        let midpoint = CGFloat((segment.lowerBound + segment.upperBound) / 2)
        let coordinate = CGFloat(line.coordinate)
        let thickness: CGFloat = active ? 2.4 : 1.5
        let opacity = active ? 0.95 : hovered ? 0.72 : 0.30
        return Rectangle()
            .fill(PanelTheme.accent.opacity(opacity))
            .frame(width: vertical ? thickness : length * size.width,
                   height: vertical ? length * size.height : thickness)
            .position(x: (vertical ? coordinate : midpoint) * size.width,
                      y: (vertical ? midpoint : coordinate) * size.height)
            .allowsHitTesting(false)
    }

    private func intersectionsLayer(size: CGSize) -> some View {
        ForEach(Array(intersections.enumerated()), id: \.offset) { item in
            Circle()
                .fill(PanelTheme.accent.opacity(0.82))
                .frame(width: 5.5, height: 5.5)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8))
                .position(x: item.element.x * size.width, y: item.element.y * size.height)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func selectionLayer(size: CGSize) -> some View {
        if selecting, let rect = selectionRect {
            let normalized = CGRect(
                x: rect.minX / size.width,
                y: rect.minY / size.height,
                width: rect.width / size.width,
                height: rect.height / size.height
            )
            let ids = zones(intersecting: normalized)
            ForEach(current.filter { ids.contains($0.id) }) { region in
                let r = CGRect(
                    x: region.x * size.width,
                    y: region.y * size.height,
                    width: region.width * size.width,
                    height: region.height * size.height
                )
                cellShape(for: region)
                    .fill(PanelTheme.accent.opacity(0.10))
                    .overlay {
                        cellShape(for: region)
                            .strokeBorder(PanelTheme.accent.opacity(0.75), lineWidth: 1.2)
                    }
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                    .allowsHitTesting(false)
            }
            Rectangle()
                .strokeBorder(
                    PanelTheme.accent.opacity(0.9),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                )
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func hintLayer(size: CGSize) -> some View {
        if current.count <= 1, selectedIDs.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "square.dashed")
                    .font(.system(size: 22, weight: .light))
                Text("点击选择区域，右键拆分或绑定手势")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Color.white.opacity(0.40))
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
        }
    }

    // MARK: - 手势

    private enum DragKind {
        case line(ZoneLineGroup)
        case selection
    }

    @State private var dragKind: DragKind?

    private func editorGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if dragKind == nil {
                    beginDrag(at: value.startLocation, size: size)
                }
                switch dragKind {
                case .line(let line):
                    guard let baseline else { return }
                    let delta: CGFloat
                    switch line.axis {
                    case .vertical: delta = value.translation.width / max(1, size.width)
                    case .horizontal: delta = value.translation.height / max(1, size.height)
                    }
                    if let moved = ZoneLayout.move(line: line, in: baseline, by: Double(delta)) {
                        draft = moved
                    }
                case .selection:
                    selectionCurrent = value.location
                case .none:
                    break
                }
            }
            .onEnded { value in
                defer { resetDrag() }
                switch dragKind {
                case .line(let line):
                    let working = draft ?? baseline ?? current
                    let currentLine = matchingLine(for: line, in: working) ?? line
                    let snapped = ZoneLayout.snap(line: currentLine, in: working) ?? working
                    onRegionsChanged?(snapped)
                case .selection:
                    let rect = selectionRect
                    let start = selectionStart ?? value.startLocation
                    let distance = hypot(value.location.x - start.x, value.location.y - start.y)
                    if distance < 4 {
                        if let region = zone(at: start, size: size) {
                            if let onToggleZone { onToggleZone(region.id) }
                            else { onSelectZones?([region.id]) }
                        } else {
                            onSelectZones?([])
                        }
                    } else if let rect {
                        let normalized = CGRect(
                            x: rect.minX / max(1, size.width),
                            y: rect.minY / max(1, size.height),
                            width: rect.width / max(1, size.width),
                            height: rect.height / max(1, size.height)
                        )
                        onSelectZones?(Array(zones(intersecting: normalized)))
                    }
                case .none:
                    break
                }
            }
    }

    private func beginDrag(at point: CGPoint, size: CGSize) {
        if let line = nearestLine(to: point, size: size) {
            baseline = regions
            activeLine = line
            draft = nil
            dragKind = .line(line)
            return
        }
        selectionStart = point
        selectionCurrent = point
        selecting = true
        draft = nil
        activeLine = nil
        dragKind = .selection
    }

    private func resetDrag() {
        dragKind = nil
        draft = nil
        baseline = nil
        activeLine = nil
        selectionStart = nil
        selectionCurrent = nil
        selecting = false
    }

    // MARK: - 几何

    private var intersections: [CGPoint] {
        let vertical = lines.filter { $0.axis == .vertical }
        let horizontal = lines.filter { $0.axis == .horizontal }
        var points: [CGPoint] = []
        for v in vertical {
            for h in horizontal where contains(v, y: h.coordinate) && contains(h, x: v.coordinate) {
                points.append(CGPoint(x: v.coordinate, y: h.coordinate))
            }
        }
        return points
    }

    private var selectionRect: CGRect? {
        guard let start = selectionStart, let current = selectionCurrent else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    private func updateHover(at point: CGPoint, size: CGSize) {
        if let line = nearestLine(to: point, size: size) {
            if hoveredLineID != line.id {
                hoveredLineID = line.id
                hoveredZoneID = nil
                (line.axis == .vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
            }
            return
        }
        hoveredLineID = nil
        let zone = zone(at: point, size: size)
        if hoveredZoneID != zone?.id {
            hoveredZoneID = zone?.id
            NSCursor.arrow.set()
        }
    }

    private func nearestLine(to point: CGPoint, size: CGSize) -> ZoneLineGroup? {
        let nx = Double(point.x / max(1, size.width))
        let ny = Double(point.y / max(1, size.height))
        let thresholdX = 9.0 / Double(max(1, size.width))
        let thresholdY = 9.0 / Double(max(1, size.height))
        var best: (line: ZoneLineGroup, distance: Double)?
        for line in lines {
            switch line.axis {
            case .vertical:
                guard line.segments.contains(where: { ny >= $0.lowerBound && ny <= $0.upperBound }) else { continue }
                let distance = abs(nx - line.coordinate)
                guard distance <= thresholdX else { continue }
                if best == nil || distance < best!.distance {
                    best = (line, distance)
                }
            case .horizontal:
                guard line.segments.contains(where: { nx >= $0.lowerBound && nx <= $0.upperBound }) else { continue }
                let distance = abs(ny - line.coordinate)
                guard distance <= thresholdY else { continue }
                if best == nil || distance < best!.distance {
                    best = (line, distance)
                }
            }
        }
        return best?.line
    }

    private func zone(at point: CGPoint, size: CGSize) -> TrackpadRegion? {
        let x = Double(point.x / max(1, size.width))
        let y = Double(point.y / max(1, size.height))
        return current.first { $0.contains(x: x, y: y) }
    }

    private func zones(intersecting rect: CGRect) -> Set<String> {
        guard rect.width > 0.0001 || rect.height > 0.0001 else { return [] }
        let minX = Double(rect.minX)
        let minY = Double(rect.minY)
        let maxX = Double(rect.maxX)
        let maxY = Double(rect.maxY)
        return Set(
            current.filter { region in
                region.x < maxX
                    && region.x + region.width > minX
                    && region.y < maxY
                    && region.y + region.height > minY
            }
            .map(\.id)
        )
    }

    private func matchingLine(for line: ZoneLineGroup, in regions: [TrackpadRegion]) -> ZoneLineGroup? {
        let edges = Set(line.edges)
        let candidates = ZoneLayout.lines(in: regions).filter { $0.axis == line.axis }
        if let exact = candidates.first(where: { Set($0.edges) == edges }) {
            return exact
        }
        return candidates
            .filter { edges.isSubset(of: Set($0.edges)) }
            .min { abs($0.coordinate - line.coordinate) < abs($1.coordinate - line.coordinate) }
    }

    private func contains(_ line: ZoneLineGroup, x: Double) -> Bool {
        line.segments.contains { x >= $0.lowerBound && x <= $0.upperBound }
    }

    private func contains(_ line: ZoneLineGroup, y: Double) -> Bool {
        line.segments.contains { y >= $0.lowerBound && y <= $0.upperBound }
    }
}

// MARK: - 实时触点

/// 只观察 LiveTouchModel 的图层。DisplayLinkHost 按屏幕刷新率取帧，
/// 触点用径向渐变模拟原来的辉光，不再每帧开 blur 图层。
private struct LiveContactLayer: View {
    @ObservedObject var live: LiveTouchModel
    let trackpad: TrackpadConfig

    var body: some View {
        ZStack {
            DisplayLinkHost(model: live)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            Canvas { context, size in
                let frame = live.frame
                guard !frame.scene.isEmpty || !frame.trail.isEmpty else { return }
                drawTrail(&context, size: size, trail: frame.trail)
                drawContacts(&context, size: size, contacts: frame.scene.contacts)
            }
        }
    }

    private func drawTrail(
        _ context: inout GraphicsContext,
        size: CGSize,
        trail: [[TrackpadContactShape]]
    ) {
        let frames = trail.dropLast()
        guard !frames.isEmpty else { return }
        let count = Double(frames.count)
        for (index, contacts) in frames.enumerated() {
            let alpha = 0.035 + 0.10 * (Double(index + 1) / count)
            for contact in contacts {
                let center = point(for: contact, in: size)
                let diameter = max(3, min(12, scaledMajor(contact, in: size) * 0.42))
                let rect = CGRect(
                    x: center.x - diameter / 2,
                    y: center.y - diameter / 2,
                    width: diameter,
                    height: diameter
                )
                context.fill(
                    Path(ellipseIn: rect),
                    with: .color(PanelTheme.accent.opacity(alpha))
                )
            }
        }
    }

    private func drawContacts(
        _ context: inout GraphicsContext,
        size: CGSize,
        contacts: [TrackpadContactShape]
    ) {
        for contact in contacts {
            let center = point(for: contact, in: size)
            let width = scaledMajor(contact, in: size)
            let height = scaledMinor(contact, in: size)
            let color = pressureColor(contact.pressureStage)
            let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)

            var layer = context
            layer.translateBy(x: center.x, y: center.y)
            layer.rotate(by: .radians(contact.angleRadians))

            // 外圈柔光：径向渐变代替 blur，视觉接近但便宜很多。
            layer.fill(
                Path(ellipseIn: rect.insetBy(dx: -width * 0.38, dy: -height * 0.38)),
                with: .radialGradient(
                    Gradient(colors: [color.opacity(0.20), color.opacity(0)]),
                    center: .zero,
                    startRadius: 0,
                    endRadius: max(width, height) * 0.92
                )
            )
            layer.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(
                    Gradient(colors: [color.opacity(0.95), color.opacity(0.30)]),
                    center: .zero,
                    startRadius: 0,
                    endRadius: max(width, height) * 0.5
                )
            )
            layer.stroke(
                Path(ellipseIn: rect.insetBy(dx: -4, dy: -4)),
                with: .color(color.opacity(0.18)),
                lineWidth: 3
            )
            layer.stroke(
                Path(ellipseIn: rect),
                with: .color(color.opacity(0.95)),
                lineWidth: 1.4
            )
        }
    }

    private func point(for contact: TrackpadContactShape, in size: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(contact.x, 0), 1) * size.width,
            y: min(max(contact.y, 0), 1) * size.height
        )
    }

    private func scaledMajor(_ contact: TrackpadContactShape, in size: CGSize) -> CGFloat {
        guard contact.hasAxes, trackpad.sizeMillimeters.width > 0 else { return 18 }
        let raw = contact.majorMillimeters / trackpad.sizeMillimeters.width * size.width
        return min(max(raw, 12), size.width * 0.62)
    }

    private func scaledMinor(_ contact: TrackpadContactShape, in size: CGSize) -> CGFloat {
        guard contact.hasAxes, trackpad.sizeMillimeters.height > 0 else { return 18 }
        let raw = contact.minorMillimeters / trackpad.sizeMillimeters.height * size.height
        return min(max(raw, 10), size.height * 0.62)
    }

    private func pressureColor(_ stage: Int) -> Color {
        switch stage {
        case 2: return Color(red: 1.00, green: 0.66, blue: 0.32)
        case 1: return Color(red: 0.98, green: 0.84, blue: 0.38)
        default: return PanelTheme.accent
        }
    }
}

// MARK: - 手势示意

struct BoardGesturePreview: Equatable {
    var key: String
    var pattern: GesturePattern
    var regionID: String?
}

private struct GesturePreviewLayer: View {
    let preview: BoardGesturePreview
    let size: CGSize
    let regions: [TrackpadRegion]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var visible = true

    private var center: CGPoint {
        if let id = preview.regionID,
           let region = regions.first(where: { $0.id == id }) {
            return CGPoint(
                x: (region.x + region.width / 2) * size.width,
                y: (region.y + region.height / 2) * size.height
            )
        }
        return CGPoint(x: size.width / 2, y: size.height / 2)
    }

    var body: some View {
        Canvas { context, _ in
            guard visible else { return }
            context.opacity = 0.9
            switch preview.pattern {
            case .sequence: break
            case .swipe(let axis, let direction):
                drawSwipe(&context, axis: axis, direction: direction)
            case .tap(let count):
                drawPulse(&context, count: count)
            case .hold:
                drawHold(&context)
            }
        }
        .task(id: preview.key) {
            progress = 0
            visible = true
            if reduceMotion {
                progress = 1
            } else {
                withAnimation(.easeInOut(duration: 1.05)) { progress = 1 }
            }
            try? await Task.sleep(nanoseconds: 1_900_000_000)
            withAnimation(.easeOut(duration: 0.35)) { visible = false }
        }
    }

    private var accent: Color { PanelTheme.accent }

    private func drawSwipe(_ context: inout GraphicsContext, axis: GestureAxis?, direction: SwipeDirection?) {
        var vector = CGVector(dx: 1, dy: 0)
        switch (axis, direction) {
        case (_, .left): vector = CGVector(dx: -1, dy: 0)
        case (_, .right): vector = CGVector(dx: 1, dy: 0)
        case (_, .up): vector = CGVector(dx: 0, dy: -1)
        case (_, .down): vector = CGVector(dx: 0, dy: 1)
        case (.vertical, _): vector = CGVector(dx: 0, dy: -1)
        default: break
        }
        let length = min(size.width, size.height) * 0.26
        let start = CGPoint(
            x: center.x - vector.dx * length * 0.5,
            y: center.y - vector.dy * length * 0.5
        )
        let end = CGPoint(
            x: center.x + vector.dx * length * (0.25 + progress * 0.35),
            y: center.y + vector.dy * length * (0.25 + progress * 0.35)
        )
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        context.stroke(
            path,
            with: .color(accent.opacity(0.8 * (1 - progress * 0.55))),
            style: StrokeStyle(lineWidth: 2.4, lineCap: .round, dash: [5, 6])
        )
        for index in 0..<3 {
            let t = CGFloat(index) / 2
            let p = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            let radius = 7.0 - t * 2
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(accent.opacity(0.20 + 0.25 * (1 - progress)))
            )
        }
        drawArrowHead(&context, at: end, vector: vector, alpha: 0.8 * (1 - progress * 0.5))
    }

    private func drawArrowHead(_ context: inout GraphicsContext, at point: CGPoint, vector: CGVector, alpha: Double) {
        let angle = atan2(vector.dy, vector.dx)
        let length: CGFloat = 9
        var path = Path()
        path.move(to: point)
        path.addLine(to: CGPoint(
            x: point.x - length * cos(angle - .pi / 6),
            y: point.y - length * sin(angle - .pi / 6)
        ))
        path.move(to: point)
        path.addLine(to: CGPoint(
            x: point.x - length * cos(angle + .pi / 6),
            y: point.y - length * sin(angle + .pi / 6)
        ))
        context.stroke(path, with: .color(accent.opacity(alpha)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    }

    private func drawPulse(_ context: inout GraphicsContext, count: Int) {
        let radius = min(size.width, size.height) * (0.04 + progress * 0.10)
        for index in 0..<max(1, count) {
            let alpha = max(0, 0.55 - progress * 0.45) / Double(index + 1)
            context.stroke(
                Path(ellipseIn: CGRect(
                    x: center.x - radius - CGFloat(index) * 7,
                    y: center.y - radius - CGFloat(index) * 7,
                    width: (radius + CGFloat(index) * 7) * 2,
                    height: (radius + CGFloat(index) * 7) * 2
                )),
                with: .color(accent.opacity(alpha)),
                lineWidth: 1.5
            )
        }
    }

    private func drawHold(_ context: inout GraphicsContext) {
        let radius = min(size.width, size.height) * 0.11
        context.stroke(
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(accent.opacity(0.55 * (1 - progress * 0.4))),
            lineWidth: 1.6
        )
        var arc = Path()
        arc.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * Double(progress)),
            clockwise: false
        )
        context.stroke(arc, with: .color(accent.opacity(0.9)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
    }


}

#if DEBUG
#Preview("触控板 · 九宫格") {
    TrackpadBoard(
        trackpad: SoulTouchConfig.example.trackpad,
        live: LiveTouchModel(),
        selectedZoneIDs: ["center"],
        summaries: ["center": "轻点 → 调度中心"]
    )
    .aspectRatio(PanelTheme.boardAspect, contentMode: .fit)
    .frame(width: 760)
    .padding(24)
    .background(Color(nsColor: .windowBackgroundColor))
}
#endif
// MARK: - 原生右键菜单（只拦截右键与 Control 点按，普通拖动仍交给画布）

private struct BoardContextMenuSurface: NSViewRepresentable {
    var makeMenu: (CGPoint) -> NSMenu

    func makeNSView(context: Context) -> ContextMenuView { ContextMenuView() }
    func updateNSView(_ view: ContextMenuView, context: Context) { view.makeMenu = makeMenu }

    final class ContextMenuView: NSView {
        var makeMenu: ((CGPoint) -> NSMenu)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown
                    || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { openMenu(event) }
        override func mouseDown(with event: NSEvent) { openMenu(event) }
        private func openMenu(_ event: NSEvent) {
            guard bounds.width > 0, bounds.height > 0 else { return }
            let point = convert(event.locationInWindow, from: nil)
            let normalized = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
            guard let menu = makeMenu?(normalized) else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }
}

/// NSMenu 保留 item，item 保留动作；不依赖临时 coordinator 的生命周期。
final class BoardMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { handler() }
}
