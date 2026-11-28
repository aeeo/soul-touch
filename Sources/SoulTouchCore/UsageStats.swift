import Foundation

/// 一天的使用统计。只存区域 id 与次数；不存坐标、压力、窗口标题或时间点。
public struct UsageDay: Codable, Equatable, Identifiable {
    public var date: String
    public var total: Int
    public var zones: [String: Int]

    public var id: String { date }

    public init(date: String, total: Int = 0, zones: [String: Int] = [:]) {
        self.date = date
        self.total = total
        self.zones = zones
    }

    /// 合并/读取外部文件时做一次收敛：负数和空 id 丢掉，total 以区域和为准。
    public func normalized() -> UsageDay {
        var clean: [String: Int] = [:]
        for (rawID, rawCount) in zones {
            let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, id.count <= UsageArchive.maximumZoneIDLength, rawCount > 0 else { continue }
            clean[id, default: 0] += rawCount
        }
        // 读路径也执行「每天最多 12 个区域」，外部手改文件不能绕过这个上限。
        let capped = clean
            .sorted { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            .prefix(UsageArchive.maximumZonesPerDay)
        let cappedZones = Dictionary(uniqueKeysWithValues: capped.map { ($0.key, $0.value) })
        let cleanTotal = cappedZones.values.reduce(0, +)
        return UsageDay(date: date, total: cleanTotal, zones: cappedZones)
    }
}

/// 使用统计的落盘格式。固定 1 版，未知版本按损坏处理。
public struct UsageArchive: Codable, Equatable {
    public static let currentVersion = 1
    /// 热力图只看近一个月；只保留 30 个自然日，不维护更长历史。
    public static let retentionDays = 30
    public static let maximumZonesPerDay = 12
    public static let maximumZoneIDLength = 64

    public var version: Int
    public var days: [UsageDay]

    public static let empty = UsageArchive()

    public init(version: Int = UsageArchive.currentVersion, days: [UsageDay] = []) {
        self.version = version
        self.days = days
    }

    public var total: Int { days.reduce(0) { $0 + $1.total } }

    public var zoneTotals: [String: Int] {
        var result: [String: Int] = [:]
        for day in days {
            for (zone, count) in day.zones {
                result[zone, default: 0] += count
            }
        }
        return result
    }

    public func day(for key: String) -> UsageDay? {
        days.first { $0.date == key }
    }

    /// 记一次新的触摸会话。zoneID 为空/超长时直接忽略。
    @discardableResult
    public mutating func record(
        zoneID: String,
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        let id = zoneID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id.count <= Self.maximumZoneIDLength else { return false }

        let key = Self.dateKey(for: date, calendar: calendar)
        var day = self.day(for: key) ?? UsageDay(date: key)
        if day.zones[id] == nil, day.zones.count >= Self.maximumZonesPerDay {
            return false
        }
        day.zones[id, default: 0] += 1
        day.total = day.zones.values.reduce(0, +)

        if let index = days.firstIndex(where: { $0.date == key }) {
            days[index] = day
        } else {
            days.append(day)
            days.sort { $0.date < $1.date }
        }
        return true
    }

    /// 只保留最近 30 个自然日（含今天），并去掉坏日期/重复日期。
    public mutating func prune(now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let cutoffDate = calendar.date(byAdding: .day, value: -(Self.retentionDays - 1), to: today) ?? today
        let cutoff = Self.dateKey(for: cutoffDate, calendar: calendar)

        var merged: [String: UsageDay] = [:]
        for day in days {
            guard Self.isValidDateKey(day.date), day.date >= cutoff else { continue }
            let clean = day.normalized()
            guard clean.total > 0 else { continue }
            if let existing = merged[day.date] {
                var combined = existing
                for (zone, count) in clean.zones {
                    combined.zones[zone, default: 0] += count
                }
                merged[day.date] = combined.normalized()
            } else {
                merged[day.date] = clean
            }
        }
        days = merged.values.sorted { $0.date < $1.date }
    }

    /// 读取/保存前统一整理；未知版本返回 nil，交给调用方报错。
    public func normalized(now: Date = Date(), calendar: Calendar = .current) -> UsageArchive? {
        guard version == Self.currentVersion else { return nil }
        var copy = self
        copy.prune(now: now, calendar: calendar)
        return copy
    }

    // MARK: - 日期键

    public static func dateKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 1970,
            parts.month ?? 1,
            parts.day ?? 1
        )
    }

    public static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        guard isValidDateKey(key) else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return calendar.date(from: components)
    }

    public static func isValidDateKey(_ key: String) -> Bool {
        guard key.count == 10 else { return false }
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              parts.allSatisfy { $0.allSatisfy { $0.isNumber } },
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else { return false }
        guard year >= 2000, (1...12).contains(month), (1...31).contains(day) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return false }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        return check.year == year && check.month == month && check.day == day
    }
}

/// 一次触摸会话只记一次：从「没有触点」到「有触点」算新会话，
/// 同一会话里移动/换手指数都不重复计数。
public struct UsageSessionTracker {
    private var activeDevices: Set<Int32> = []

    public init() {}

    public mutating func reset() {
        activeDevices.removeAll()
    }

    /// 返回本次新会话命中的区域 id；没有新会话、或落点在空隙时返回 nil。
    public mutating func consume(_ frame: TouchFrame, trackpad: TrackpadConfig) -> String? {
        let touching = frame.touchingContacts
        guard !touching.isEmpty else {
            activeDevices.remove(frame.deviceID)
            return nil
        }
        guard !activeDevices.contains(frame.deviceID) else { return nil }
        activeDevices.insert(frame.deviceID)

        let count = Double(touching.count)
        let x = touching.reduce(0.0) { $0 + Double($1.x) } / count
        let y = touching.reduce(0.0) { $0 + Double($1.y) } / count
        return trackpad.region(atX: x, y: y)?.id
    }
}
/// 绝对次数的对数刻度：首次触摸即有颜色，累积后逐渐变热，不受其他区域计数影响。
public enum UsageHeatScale {
    public static func intensity(count: Int) -> Double {
        guard count > 0 else { return 0 }
        return min(1, log1p(Double(count)) / log1p(100))
    }
}
