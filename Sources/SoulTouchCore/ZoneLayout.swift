import Foundation

/// 区域布局的纯几何层。
///
/// 面板把「区域」看成一张可分割的桌面：同一条坐标上的边一起移动，
/// 这样默认九宫格拖动任意一条线都不会留缝，也不会重叠。
/// 这里只做几何与约束，不读配置、不碰 UI，方便单测。
public enum ZoneEdge: String, Equatable, Hashable {
    case left
    case right
    case top
    case bottom
}

public enum ZoneAxis: String, Equatable, Hashable {
    case vertical
    case horizontal
}

/// 某个区域的一条边。`regionIndex` 指向传入数组的下标。
public struct ZoneEdgeRef: Equatable, Hashable {
    public var regionIndex: Int
    public var edge: ZoneEdge
}

/// 一条可拖动的内部线：同一坐标上的所有边、以及这条线覆盖的线段。
public struct ZoneLineGroup: Identifiable, Equatable {
    public var axis: ZoneAxis
    public var coordinate: Double
    /// 沿线方向的可见线段，归一化坐标，已合并重叠区间。
    public var segments: [ClosedRange<Double>]
    public var edges: [ZoneEdgeRef]

    public var id: String {
        "\(axis.rawValue)-\(Int((coordinate * 10_000).rounded()))"
    }

    public init(
        axis: ZoneAxis,
        coordinate: Double,
        segments: [ClosedRange<Double>],
        edges: [ZoneEdgeRef]
    ) {
        self.axis = axis
        self.coordinate = coordinate
        self.segments = segments
        self.edges = edges
    }
}

public enum ZoneLayout {
    public static let minimumSize = 0.08
    public static let maximumRegions = 12
    public static let defaultBand = 0.22
    private static let epsilon = 0.0005
    private static let snapThreshold = 0.02

    // MARK: - 默认布局

    /// 8 个环形区 + 中间触摸区。`band` 是环带宽度，中间占 `1 - 2 * band`。
    public static func defaultRegions(band: Double = defaultBand) -> [TrackpadRegion] {
        let band = min(max(band, minimumSize), 0.5 - minimumSize)
        let edge = 1 - band
        let middle = 1 - 2 * band
        return [
            TrackpadRegion(id: "top-left", name: "左上", x: 0, y: 0, width: band, height: band),
            TrackpadRegion(id: "top", name: "上", x: band, y: 0, width: middle, height: band),
            TrackpadRegion(id: "top-right", name: "右上", x: edge, y: 0, width: band, height: band),
            TrackpadRegion(id: "left", name: "左", x: 0, y: band, width: band, height: middle),
            TrackpadRegion(id: "center", name: "中间", x: band, y: band, width: middle, height: middle),
            TrackpadRegion(id: "right", name: "右", x: edge, y: band, width: band, height: middle),
            TrackpadRegion(id: "bottom-left", name: "左下", x: 0, y: edge, width: band, height: band),
            TrackpadRegion(id: "bottom", name: "下", x: band, y: edge, width: middle, height: band),
            TrackpadRegion(id: "bottom-right", name: "右下", x: edge, y: edge, width: band, height: band),
        ]
    }

    // MARK: - 线分组

    /// 按坐标聚合所有边，返回可拖动的线。0 与 1 的外边界也在结果里，
    /// 由 UI 决定是否显示/可拖；几何层不丢弃它们。
    public static func lines(in regions: [TrackpadRegion]) -> [ZoneLineGroup] {
        var builders: [String: Builder] = [:]

        for (index, region) in regions.enumerated() {
            addEdge(
                &builders,
                axis: .vertical,
                coordinate: region.x,
                segment: region.y...(region.y + region.height),
                ref: ZoneEdgeRef(regionIndex: index, edge: .left)
            )
            addEdge(
                &builders,
                axis: .vertical,
                coordinate: region.x + region.width,
                segment: region.y...(region.y + region.height),
                ref: ZoneEdgeRef(regionIndex: index, edge: .right)
            )
            addEdge(
                &builders,
                axis: .horizontal,
                coordinate: region.y,
                segment: region.x...(region.x + region.width),
                ref: ZoneEdgeRef(regionIndex: index, edge: .top)
            )
            addEdge(
                &builders,
                axis: .horizontal,
                coordinate: region.y + region.height,
                segment: region.x...(region.x + region.width),
                ref: ZoneEdgeRef(regionIndex: index, edge: .bottom)
            )
        }

        return builders.values
            .map { builder in
                ZoneLineGroup(
                    axis: builder.axis,
                    coordinate: builder.coordinate,
                    segments: merge(builder.segments),
                    edges: builder.edges.sorted { lhs, rhs in
                        lhs.regionIndex == rhs.regionIndex
                            ? lhs.edge.rawValue < rhs.edge.rawValue
                            : lhs.regionIndex < rhs.regionIndex
                    }
                )
            }
            .sorted { lhs, rhs in
                lhs.axis == rhs.axis
                    ? lhs.coordinate < rhs.coordinate
                    : lhs.axis.rawValue < rhs.axis.rawValue
            }
    }

    // MARK: - 拖动

    /// 把整条线移动 `delta`；返回 nil 表示当前不允许移动。
    /// 会同时夹紧在边界、最小尺寸和相邻区域之间。
    public static func move(
        line: ZoneLineGroup,
        in regions: [TrackpadRegion],
        by delta: Double
    ) -> [TrackpadRegion]? {
        guard !line.edges.isEmpty, delta.isFinite else { return nil }

        var lower = -Double.infinity
        var upper = Double.infinity
        let affected = Set(line.edges.map(\.regionIndex))

        for ref in line.edges {
            guard regions.indices.contains(ref.regionIndex) else { return nil }
            let region = regions[ref.regionIndex]
            switch (line.axis, ref.edge) {
            case (.vertical, .left):
                lower = max(lower, -line.coordinate)
                upper = min(upper, region.width - minimumSize - 1e-9)
            case (.vertical, .right):
                lower = max(lower, minimumSize - region.width + 1e-9)
                upper = min(upper, 1 - line.coordinate)
            case (.horizontal, .top):
                lower = max(lower, -line.coordinate)
                upper = min(upper, region.height - minimumSize - 1e-9)
            case (.horizontal, .bottom):
                lower = max(lower, minimumSize - region.height + 1e-9)
                upper = min(upper, 1 - line.coordinate)
            default:
                return nil
            }
        }

        // 同一坐标上只有「向右/向下扩张」的边可能撞到别的区域；
        // 用相邻区域的边做上限，避免拖过别人的区域。
        switch line.axis {
        case .vertical:
            if line.edges.contains(where: { $0.edge == .right }) {
                for (index, region) in regions.enumerated()
                where !affected.contains(index) && line.overlapsVertically(region) {
                    if region.x > line.coordinate + epsilon {
                        upper = min(upper, region.x - line.coordinate)
                    }
                }
            }
            if line.edges.contains(where: { $0.edge == .left }) {
                for (index, region) in regions.enumerated()
                where !affected.contains(index) && line.overlapsVertically(region) {
                    if region.x + region.width < line.coordinate - epsilon {
                        lower = max(lower, region.x + region.width - line.coordinate)
                    }
                }
            }
        case .horizontal:
            if line.edges.contains(where: { $0.edge == .bottom }) {
                for (index, region) in regions.enumerated()
                where !affected.contains(index) && line.overlapsHorizontally(region) {
                    if region.y > line.coordinate + epsilon {
                        upper = min(upper, region.y - line.coordinate)
                    }
                }
            }
            if line.edges.contains(where: { $0.edge == .top }) {
                for (index, region) in regions.enumerated()
                where !affected.contains(index) && line.overlapsHorizontally(region) {
                    if region.y + region.height < line.coordinate - epsilon {
                        lower = max(lower, region.y + region.height - line.coordinate)
                    }
                }
            }
        }

        guard lower.isFinite, upper.isFinite, lower <= upper else { return nil }
        let applied = min(max(delta, lower), upper)
        guard abs(applied) > 0.000_001 else { return nil }

        var result = regions
        for ref in line.edges {
            switch (line.axis, ref.edge) {
            case (.vertical, .left):
                result[ref.regionIndex].x += applied
                result[ref.regionIndex].width -= applied
            case (.vertical, .right):
                result[ref.regionIndex].width += applied
            case (.horizontal, .top):
                result[ref.regionIndex].y += applied
                result[ref.regionIndex].height -= applied
            case (.horizontal, .bottom):
                result[ref.regionIndex].height += applied
            default:
                return nil
            }
        }

        return isValid(result) ? result : nil
    }

    /// 拖动结束后把线吸附到 1/6、1/4、1/3、1/2、2/3、3/4、5/6、0、1，
    /// 或附近的其它线；返回新的区域数组。
    public static func snap(
        line: ZoneLineGroup,
        in regions: [TrackpadRegion]
    ) -> [TrackpadRegion]? {
        let target = snapCoordinate(line.coordinate, axis: line.axis, in: regions)
        return move(line: line, in: regions, by: target - line.coordinate)
    }

    public static func snapCoordinate(
        _ coordinate: Double,
        axis: ZoneAxis,
        in regions: [TrackpadRegion]
    ) -> Double {
        var candidates = [0.0, 1.0 / 6, 0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 5.0 / 6, 1.0]
        for region in regions {
            switch axis {
            case .vertical:
                candidates.append(region.x)
                candidates.append(region.x + region.width)
            case .horizontal:
                candidates.append(region.y)
                candidates.append(region.y + region.height)
            }
        }
        // 当前坐标本身总会作为区域边出现；先排除它，否则永远吸附不到别的刻度。
        candidates.removeAll { abs($0 - coordinate) < 1e-6 }
        guard let nearest = candidates.min(by: { abs($0 - coordinate) < abs($1 - coordinate) }) else {
            return coordinate
        }
        return abs(nearest - coordinate) <= snapThreshold ? nearest : coordinate
    }

    // MARK: - 拆分与空位

    /// 在区域中间新增一条分割线；新区域使用 `newID`，原区域保留原 id 的左/上半。
    public static func split(
        regionID: String,
        axis: ZoneAxis,
        in regions: [TrackpadRegion],
        newID: String,
        newName: String
    ) -> [TrackpadRegion]? {
        guard regions.count < maximumRegions,
              let index = regions.firstIndex(where: { $0.id == regionID }) else { return nil }
        let region = regions[index]
        var result = regions
        let newRegion: TrackpadRegion
        switch axis {
        case .vertical:
            guard region.width >= minimumSize * 2 else { return nil }
            let half = region.width / 2
            result[index].width = half
            newRegion = TrackpadRegion(
                id: newID,
                name: newName,
                x: region.x + half,
                y: region.y,
                width: half,
                height: region.height
            )
        case .horizontal:
            guard region.height >= minimumSize * 2 else { return nil }
            let half = region.height / 2
            result[index].height = half
            newRegion = TrackpadRegion(
                id: newID,
                name: newName,
                x: region.x,
                y: region.y + half,
                width: region.width,
                height: half
            )
        }
        result.insert(newRegion, at: index + 1)
        return isValid(result) ? result : nil
    }

    /// 找到第一个能放下 `size` 正方形且不与现有区域重叠的位置。
    public static func freeSpot(
        in regions: [TrackpadRegion],
        size: Double = 0.16
    ) -> (x: Double, y: Double)? {
        let step = 0.02
        var y = 0.0
        while y + size <= 1.000_001 {
            var x = 0.0
            while x + size <= 1.000_001 {
                let candidate = TrackpadRegion(
                    id: "probe",
                    name: "probe",
                    x: x,
                    y: y,
                    width: size,
                    height: size
                )
                if !regions.contains(where: { $0.overlaps(candidate) }) {
                    return (x, y)
                }
                x += step
            }
            y += step
        }
        return nil
    }

    // MARK: - 合并

    /// 把若干区域合并成外接矩形。
    ///
    /// 只接受能拼成矩形的选择（区域面积和等于外接矩形面积）；保留外接矩形
    /// 左上角区域的 id 与名称，其余区域的 id 由 `absorbedIDs` 返回，供调用方迁移手势。
    public static func merge(
        _ regions: [TrackpadRegion],
        ids: [String]
    ) -> (regions: [TrackpadRegion], targetID: String, absorbedIDs: [String])? {
        var seen = Set<String>()
        let uniqueIDs = ids.filter { seen.insert($0).inserted }
        guard uniqueIDs.count >= 2 else { return nil }

        let selected = regions.filter { uniqueIDs.contains($0.id) }
        guard selected.count == uniqueIDs.count else { return nil }

        let minX = selected.map(\.x).min() ?? 0
        let minY = selected.map(\.y).min() ?? 0
        let maxX = selected.map { $0.x + $0.width }.max() ?? 0
        let maxY = selected.map { $0.y + $0.height }.max() ?? 0
        let width = maxX - minX
        let height = maxY - minY
        guard width >= minimumSize - 1e-9, height >= minimumSize - 1e-9 else { return nil }

        // 并集必须正好填满外接矩形；L 形、带洞的选择在这里被拒绝。
        let area = selected.reduce(0.0) { $0 + $1.width * $1.height }
        guard abs(area - width * height) <= 1e-6 else { return nil }

        guard let target = selected.first(where: {
            abs($0.x - minX) <= 1e-6 && abs($0.y - minY) <= 1e-6
        }) else { return nil }

        var result = regions
        guard let index = result.firstIndex(where: { $0.id == target.id }) else { return nil }
        result[index] = TrackpadRegion(
            id: target.id,
            name: target.name,
            x: minX,
            y: minY,
            width: width,
            height: height
        )
        let absorbed = selected
            .filter { $0.id != target.id }
            .map(\.id)
        result.removeAll { absorbed.contains($0.id) }
        guard isValid(result) else { return nil }
        return (result, target.id, absorbed)
    }

    // MARK: - 校验

    /// 只校验几何与 id，不校验手势引用；保存前仍由 ConfigValidator 兜底。
    public static func isValid(_ regions: [TrackpadRegion]) -> Bool {
        guard !regions.isEmpty, regions.count <= maximumRegions else { return false }
        var ids = Set<String>()
        for region in regions {
            guard !region.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  region.id != "any",
                  ids.insert(region.id).inserted,
                  !region.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  region.x >= 0, region.y >= 0,
                  region.width >= minimumSize - 1e-9, region.height >= minimumSize - 1e-9,
                  region.x + region.width <= 1.000_001,
                  region.y + region.height <= 1.000_001
            else { return false }
        }
        for index in regions.indices {
            for other in regions.indices.dropFirst(index + 1) where regions[index].overlaps(regions[other]) {
                return false
            }
        }
        return true
    }

    // MARK: - 内部

    private struct Builder {
        var axis: ZoneAxis
        var coordinate: Double
        var segments: [ClosedRange<Double>] = []
        var edges: [ZoneEdgeRef] = []
    }

    private static func addEdge(
        _ builders: inout [String: Builder],
        axis: ZoneAxis,
        coordinate: Double,
        segment: ClosedRange<Double>,
        ref: ZoneEdgeRef
    ) {
        let key = "\(axis.rawValue)-\(Int((coordinate * 10_000).rounded()))"
        var builder = builders[key] ?? Builder(axis: axis, coordinate: coordinate)
        builder.segments.append(segment)
        builder.edges.append(ref)
        builders[key] = builder
    }

    private static func merge(_ segments: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        let sorted = segments.sorted { $0.lowerBound < $1.lowerBound }
        guard var current = sorted.first else { return [] }
        var result: [ClosedRange<Double>] = []
        for segment in sorted.dropFirst() {
            if segment.lowerBound <= current.upperBound + 0.000_001 {
                current = current.lowerBound...max(current.upperBound, segment.upperBound)
            } else {
                result.append(current)
                current = segment
            }
        }
        result.append(current)
        return result
    }
}

private extension ZoneLineGroup {
    /// 竖线只约束纵向与其相交的区域；空隙另一侧的区域不应提前夹住拖动。
    func overlapsVertically(_ region: TrackpadRegion) -> Bool {
        segments.contains { region.y < $0.upperBound && region.y + region.height > $0.lowerBound }
    }

    func overlapsHorizontally(_ region: TrackpadRegion) -> Bool {
        segments.contains { region.x < $0.upperBound && region.x + region.width > $0.lowerBound }
    }
}

extension ZoneLayout {
    /// 用几何边界生成表格坐标，保持配置 id 与手势引用不变。
    public static func addresses(in regions: [TrackpadRegion]) -> [String: String] {
        func key(_ value: Double) -> Int { Int((value * 1_000_000).rounded()) }
        let xs = Set(regions.flatMap { [key($0.x), key($0.x + $0.width)] }).sorted()
        let ys = Set(regions.flatMap { [key($0.y), key($0.y + $0.height)] }).sorted()
        func column(_ index: Int) -> String {
            var value = index + 1
            var label = ""
            while value > 0 {
                value -= 1
                label = String(UnicodeScalar(65 + value % 26)!) + label
                value /= 26
            }
            return label
        }
        var result: [String: String] = [:]
        for region in regions {
            guard let x = xs.firstIndex(of: key(region.x)),
                  let y = ys.firstIndex(of: key(region.y)),
                  let right = xs.firstIndex(of: key(region.x + region.width)),
                  let bottom = ys.firstIndex(of: key(region.y + region.height)) else { continue }
            let first = "\(column(x))\(y + 1)"
            let last = "\(column(max(x, right - 1)))\(max(y + 1, bottom))"
            result[region.id] = first == last ? first : "\(first):\(last)"
        }
        return result
    }
}

extension ZoneLayout {
    /// 在一整行/列内插入分隔线；先验证所有跨线区域，避免只拆一部分。
    public static func insertingLine(in regions: [TrackpadRegion], axis: ZoneAxis, at coordinate: Double, newIDs: [String]) -> [TrackpadRegion]? {
        guard coordinate.isFinite, coordinate > 0, coordinate < 1 else { return nil }
        var result: [TrackpadRegion] = []
        var added = 0
        for region in regions {
            let start = axis == .vertical ? region.x : region.y
            let length = axis == .vertical ? region.width : region.height
            let end = start + length
            if coordinate <= start + 0.000001 || coordinate >= end - 0.000001 { result.append(region); continue }
            guard coordinate - start >= 0.08 - 0.000001, end - coordinate >= 0.08 - 0.000001,
                  newIDs.indices.contains(added) else { return nil }
            var first = region
            var second = region
            second.id = newIDs[added]; second.name = "新区域"; added += 1
            if axis == .vertical {
                first.width = coordinate - start; second.x = coordinate; second.width = end - coordinate
            } else {
                first.height = coordinate - start; second.y = coordinate; second.height = end - coordinate
            }
            result += [first, second]
        }
        guard added > 0, result.count <= maximumRegions, isValid(result) else { return nil }
        return result
    }

    /// 删除分隔线等价于沿线逐对合并；T 型边不能拼成矩形时拒绝。
    public static func removalPairs(in regions: [TrackpadRegion], axis: ZoneAxis, at coordinate: Double) -> [[String]]? {
        guard coordinate > 0.000001, coordinate < 0.999999 else { return nil }
        var pairs: [[String]] = []
        var working = regions
        let left = regions.filter {
            abs((axis == .vertical ? $0.x + $0.width : $0.y + $0.height) - coordinate) < 0.000001
        }
        for region in left {
            guard let other = regions.first(where: {
                abs((axis == .vertical ? $0.x : $0.y) - coordinate) < 0.000001
                    && abs((axis == .vertical ? $0.y : $0.x) - (axis == .vertical ? region.y : region.x)) < 0.000001
                    && abs((axis == .vertical ? $0.height : $0.width) - (axis == .vertical ? region.height : region.width)) < 0.000001
            }), let merged = merge(working, ids: [region.id, other.id]) else { return nil }
            pairs.append([region.id, other.id]); working = merged.regions
        }
        return pairs.isEmpty ? nil : pairs
    }
}
