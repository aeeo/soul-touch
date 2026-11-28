import Foundation

/// 只存固定网格的累计访问次数，不存逐次触摸、设备或时间轨迹。
public struct SpatialHeatmap: Codable, Equatable {
    public static let columns = 200
    public static let rows = 100
    public let version: Int
    public private(set) var bins: [UInt32]
    public init() { version = 1; bins = Array(repeating: 0, count: Self.columns * Self.rows) }
    public var isValid: Bool { version == 1 && bins.count == Self.columns * Self.rows }
    public var total: UInt64 { bins.reduce(0) { $0 + UInt64($1) } }
    public static func index(x: Double, y: Double) -> Int? {
        guard x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else { return nil }
        return min(rows - 1, Int(y * Double(rows))) * columns + min(columns - 1, Int(x * Double(columns)))
    }
    public mutating func record(index: Int) {
        guard bins.indices.contains(index), bins[index] < UInt32.max else { return }
        bins[index] += 1
    }
}

/// 每个触点进入新像素格才累加一次，避免静止停留和不同刷新率改变计数。
public struct SpatialHeatmapTracker {
    private var previous: [Int32: [Int32: Int]] = [:]
    private var timestamps: [Int32: Double] = [:]
    public init() {}
    public mutating func consume(_ frame: TouchFrame, into map: inout SpatialHeatmap) -> Bool {
        if let stamp = timestamps[frame.deviceID], abs(frame.timestamp - stamp) > 1 { previous.removeValue(forKey: frame.deviceID) }
        timestamps[frame.deviceID] = frame.timestamp
        let old = previous[frame.deviceID] ?? [:]
        var next: [Int32: Int] = [:]
        var changed = false
        for contact in frame.touchingContacts {
            guard let index = SpatialHeatmap.index(x: Double(contact.x), y: 1 - Double(contact.y)) else { continue }
            next[contact.id] = index
            if old[contact.id] != index { map.record(index: index); changed = true }
        }
        if next.isEmpty { previous.removeValue(forKey: frame.deviceID); timestamps.removeValue(forKey: frame.deviceID) }
        else { previous[frame.deviceID] = next }
        return changed
    }
}
