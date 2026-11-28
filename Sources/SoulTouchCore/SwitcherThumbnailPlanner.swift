import Foundation

/// 缩略图抓取目标：选中卡 ±2；wrap 时按环形索引取，去重并保持偏移顺序。
public enum SwitcherThumbnailPlanner {
    public static func targets(selectedIndex: Int, count: Int, wrap: Bool = false) -> [Int] {
        guard count > 0 else { return [] }
        let selected = min(max(selectedIndex, 0), count - 1)
        var result: [Int] = []
        result.reserveCapacity(min(5, count))
        var seen = Set<Int>()
        for offset in -2...2 {
            let index = wrap
                ? ((selected + offset) % count + count) % count
                : selected + offset
            guard index >= 0, index < count, seen.insert(index).inserted else { continue }
            result.append(index)
        }
        return result
    }
}