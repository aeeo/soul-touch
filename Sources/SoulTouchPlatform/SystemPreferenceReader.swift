import CoreFoundation
import Foundation
import SoulTouchCore

/// 系统偏好只读读取器。
///
/// 边界：
/// - 只读白名单键（`SystemGestureSettings.whitelistedKeys`），不导出整份偏好域；
/// - 用 CFPreferences 结构化取值，类型来自系统 API，不靠文本正则猜类型；
/// - 只读，不写、不申请权限、不触发展开面板；
/// - 必须由调用方放在工作队列上执行，不能在触摸帧或主线程里调用。
public enum SystemPreferenceReader {
    public static let defaultTimeoutMilliseconds = 2000

    /// 同步读取一次快照。调用方负责放到工作线程。
    public static func read(
        generation: Int,
        domains: [String] = SystemPreferenceDomain.all
    ) -> SystemPreferenceSnapshot {
        let started = ProcessInfo.processInfo.systemUptime
        let whitelist = SystemGestureSettings.whitelistedKeys
        var snapshots: [String: SystemDomainSnapshot] = [:]
        var notes: [String] = []

        for domain in domains {
            let keys = whitelist[domain] ?? []
            let available = CFPreferencesCopyKeyList(
                domain as CFString,
                kCFPreferencesCurrentUser,
                kCFPreferencesAnyHost
            )
            guard available != nil else {
                snapshots[domain] = SystemDomainSnapshot(
                    domain: domain,
                    error: "无法读取偏好域（可能不存在或没有读取权限）"
                )
                continue
            }

            var values: [String: PreferenceRaw] = [:]
            for key in keys {
                guard let raw = CFPreferencesCopyValue(
                    key as CFString,
                    domain as CFString,
                    kCFPreferencesCurrentUser,
                    kCFPreferencesAnyHost
                ) else { continue }
                if let converted = convert(raw) {
                    values[key] = converted
                } else {
                    notes.append("\(domain).\(key) 的值类型不受支持，按 unknown 处理")
                }
            }
            snapshots[domain] = SystemDomainSnapshot(domain: domain, values: values)
        }

        let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
        if elapsed > defaultTimeoutMilliseconds {
            notes.append("读取耗时 \(elapsed)ms，超过 \(defaultTimeoutMilliseconds)ms 上限")
        }
        let failedDomains = snapshots.values.filter { $0.error != nil }.map(\.domain).sorted()
        if !failedDomains.isEmpty {
            notes.append("读取失败的偏好域：\(failedDomains.joined(separator: "、"))")
        }

        return SystemPreferenceSnapshot(
            generation: generation,
            capturedAt: SystemConflictClock.timestamp(),
            fresh: elapsed <= defaultTimeoutMilliseconds && failedDomains.isEmpty,
            durationMilliseconds: elapsed,
            domains: snapshots,
            notes: notes
        )
    }

    /// CF 值 → 原始值。未知类型返回 nil（调用方记录为 unknown）。
    private static func convert(_ value: CFPropertyList) -> PreferenceRaw? {
        let typeID = CFGetTypeID(value)
        if typeID == CFBooleanGetTypeID(), let number = value as? NSNumber {
            return PreferenceRaw(bool: number.boolValue)
        }
        if typeID == CFNumberGetTypeID(), let number = value as? NSNumber {
            let double = number.doubleValue
            if double == double.rounded(), abs(double) < 1e9 {
                return PreferenceRaw(int: Int(double))
            }
            return PreferenceRaw(text: number.stringValue)
        }
        if typeID == CFStringGetTypeID(), let text = value as? String {
            return PreferenceRaw(text: text)
        }
        return nil
    }
}

/// 偏好快照的唯一读取调度方：串行队列读取、代次单调递增、连发合并、
/// 过时结果不覆盖新快照、失败保留旧值但标成过期。
public final class SystemPreferenceStore {
    public static let defaultWatchdogSeconds: TimeInterval = 2

    private let queue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.system-preferences",
        qos: .utility
    )
    private let lock = NSLock()
    private var current: SystemPreferenceSnapshot
    private var generation = 0
    private var refreshQueued = false
    private var refreshInFlight = false

    private let read: (Int) -> SystemPreferenceSnapshot
    private let watchdog: TimeInterval

    /// 刷新开始（主线程）；面板用它显示「检测中」。
    public var onStart: (() -> Void)?
    /// 刷新结果（主线程）。
    public var onUpdate: ((SystemPreferenceSnapshot) -> Void)?

    /// `read` 默认真实 CFPreferences 读取；测试注入可控实现。
    public init(
        generation: Int = 0,
        watchdog: TimeInterval = SystemPreferenceStore.defaultWatchdogSeconds,
        read: @escaping (Int) -> SystemPreferenceSnapshot = { SystemPreferenceReader.read(generation: $0) }
    ) {
        self.current = SystemPreferenceSnapshot.unavailable(
            generation: 0,
            note: "尚未读取系统手势设置"
        )
        self.generation = generation
        self.read = read
        self.watchdog = watchdog
    }

    public var snapshot: SystemPreferenceSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// 让当前快照立即失效（离开 App / 打开系统设置）。旧值仍可查看，但不能当作 fresh。
    public func invalidate(reason: String) {
        lock.lock()
        let previous = current
        let next = previous.domains.isEmpty
            ? SystemPreferenceSnapshot.unavailable(generation: previous.generation, note: reason)
            : previous.markedStale(note: reason)
        current = next
        lock.unlock()
        deliver(next)
    }

    /// 触发一次刷新。主线程或任意线程调用；连发只排一次。
    public func refresh(reason: String) {
        lock.lock()
        if refreshInFlight {
            refreshQueued = true
            lock.unlock()
            return
        }
        refreshInFlight = true
        generation += 1
        let target = generation
        let start = onStart
        lock.unlock()

        DispatchQueue.main.async { start?() }
        scheduleWatchdog(for: target, reason: reason)
        queue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.read(target)
            self.publish(snapshot, reason: reason)
        }
    }

    private func scheduleWatchdog(for target: Int, reason: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + watchdog) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let pending = self.refreshInFlight && self.generation == target
            let previous = self.current
            self.lock.unlock()
            guard pending else { return }
            let timeoutText = String(format: "%.1fs", self.watchdog)
            let stale = previous.domains.isEmpty
                ? SystemPreferenceSnapshot.unavailable(
                    generation: target,
                    note: "读取系统手势设置超时（\(timeoutText)，\(reason)）"
                )
                : previous.markedStale(note: "读取超时（\(timeoutText)），显示的是上一次成功读取的值")
            self.storeIfCurrent(stale, generation: target)
            self.deliver(stale)
        }
    }

    /// 写入当前快照：失败结果只替换读取成功的域，其余保留上一次成功值并标过期。
    private func storeIfCurrent(_ snapshot: SystemPreferenceSnapshot, generation target: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == target else { return }
        current = merge(previous: current, incoming: snapshot)
    }

    private func merge(
        previous: SystemPreferenceSnapshot,
        incoming: SystemPreferenceSnapshot
    ) -> SystemPreferenceSnapshot {
        let incomingFailed = incoming.domains.values.contains { $0.error != nil }
        guard !incoming.fresh || incomingFailed else {
            return incoming
        }
        guard !previous.domains.isEmpty else {
            return incoming.markedStale(
                note: "读取失败或超时，没有可回退的旧快照；相关绑定按 unknown 处理"
            )
        }

        var mergedDomains = previous.domains
        for (name, domain) in incoming.domains where domain.error == nil && !domain.values.isEmpty {
            mergedDomains[name] = domain
        }
        return SystemPreferenceSnapshot(
            generation: incoming.generation,
            capturedAt: incoming.capturedAt,
            fresh: false,
            durationMilliseconds: incoming.durationMilliseconds,
            domains: mergedDomains,
            notes: incoming.notes + ["读取失败或超时：保留上一次成功读取的域值，状态标为过期"]
        )
    }

    private func publish(_ snapshot: SystemPreferenceSnapshot, reason: String) {
        lock.lock()
        let superseded = snapshot.generation != generation
        let shouldRepeat = refreshQueued
        refreshQueued = false
        refreshInFlight = shouldRepeat
        if shouldRepeat { generation += 1 }
        let nextGeneration = generation
        let previous = current
        if !superseded {
            current = merge(previous: previous, incoming: snapshot)
        }
        let merged = current
        lock.unlock()

        guard !superseded else { return }
        deliver(merged)

        if shouldRepeat {
            scheduleWatchdog(for: nextGeneration, reason: "连发合并")
            queue.async { [weak self] in
                guard let self else { return }
                let next = self.read(nextGeneration)
                self.publish(next, reason: "连发合并")
            }
        }
    }

    private func deliver(_ snapshot: SystemPreferenceSnapshot) {
        let callback = onUpdate
        DispatchQueue.main.async {
            callback?(snapshot)
        }
    }
}
