import Foundation

/// 只把系统阶段交给近期唯一活跃的触控板；多设备同时触摸时不猜归属。
public struct SystemPressAssociation {
    private var active: [Int32: Double] = [:]
    private var started: [Int32: Double] = [:]
    private var frameClocks: [Int32: Double] = [:]
    private var counts: [Int32: Int] = [:]
    public init() {}
    public mutating func observe(_ frame: TouchFrame, at now: Double) {
        let count = frame.touchingContacts.count
        if count == 0 {
            active.removeValue(forKey: frame.deviceID); started.removeValue(forKey: frame.deviceID); counts.removeValue(forKey: frame.deviceID)
        } else {
            if counts[frame.deviceID] != count || now - (active[frame.deviceID] ?? -.infinity) > 0.25 {
                started[frame.deviceID] = now
            }
            active[frame.deviceID] = now; counts[frame.deviceID] = count
        }
        if count > 0 { frameClocks[frame.deviceID] = frame.timestamp }
        active = active.filter { now - $0.value <= 0.25 }
        started = started.filter { active[$0.key] != nil }
        frameClocks = frameClocks.filter { active[$0.key] != nil }
        counts = counts.filter { active[$0.key] != nil }
    }

    /// Quartz uses uptime; raw touch frames may use another epoch. Translate by the latest paired sample.
    public func frameTimestamp(for deviceID: Int32, at uptime: Double) -> Double? {
        guard let sampleTime = active[deviceID], let frameTime = frameClocks[deviceID] else { return nil }
        return frameTime + uptime - sampleTime
    }

    public func device(at now: Double) -> Int32? {
        let recent = active.filter { abs(now - $0.value) <= 0.25 && now >= (started[$0.key] ?? .infinity) - 0.02 }
        return recent.count == 1 ? recent.keys.first : nil
    }
}
