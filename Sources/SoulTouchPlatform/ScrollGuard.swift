import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

/// 滑动会话中的 scrollWheel 吞掉器（实验性，默认关闭）。
///
/// 只在「用户已开启抑制」+「已进入有明确滑动绑定候选的四指及以上会话」之后
/// 吞掉连续滚动事件。会话结束后只继续吞**惯性（momentum）**事件，且限 200ms；
/// 新的普通滚动会话与离散滚轮事件立即放行。没有辅助功能权限时完全不安装。
///
/// tap 被系统禁用（超时/用户输入）时会重建；额外用 350ms 无候选帧的超时兜底，
/// 避免驱动没送来抬帧时长期吞滚动。
public final class ScrollGuard {
    public static let cooldown: TimeInterval = 0.2
    public static let frameTimeout: TimeInterval = 0.35
    /// 首版候选范围：四指及以上滑动；不扩展到一二三指拖动。
    public static let minimumCandidateFingers = 4

    private let lock = NSLock()
    private var sessionEnabled = true
    private var candidateActive = false
    private var lastCandidateAt: TimeInterval = 0
    /// 会话结束（抬指 / 掉指 / 取消）的时刻；只用于判断惯性事件是否可关联。
    private var sessionEndedAt: TimeInterval = 0
    private var repairScheduled = false
    private var repairAttempts = 0

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public private(set) var isInstalled = false
    /// 单调时钟；测试注入可控实现，生产用系统 uptime。
    private let clock: () -> TimeInterval

    public init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    /// 是否处于候选会话内（正在吞连续滚动）。会话结束后的惯性尾巴不算 active，
    /// 但 `shouldSwallow` 仍会在 200ms 内继续吞带惯性阶段的事件。
    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return candidateActive
    }

    /// 由手势串行队列在每帧调用。
    ///
    /// - `touchingCount`：当前按下的手指数；
    /// - `candidate`：这一帧所在会话是否已有明确的滑动绑定候选
    ///   （手指数达标、命中滑动绑定、方向已锁定）。
    public func noteSession(touchingCount: Int, candidate: Bool) {
        lock.lock()
        defer { lock.unlock() }

        guard sessionEnabled else {
            resetLocked()
            return
        }

        let now = clock()
        if candidate, touchingCount >= Self.minimumCandidateFingers {
            candidateActive = true
            lastCandidateAt = now
            sessionEndedAt = 0
            return
        }
        if touchingCount == 0 {
            if candidateActive {
                candidateActive = false
                sessionEndedAt = now
            }
            lastCandidateAt = 0
            return
        }
        if touchingCount < Self.minimumCandidateFingers, candidateActive {
            // 手指数掉到候选范围之外：会话已不成立，立即停止吞事件。
            candidateActive = false
            lastCandidateAt = 0
            sessionEndedAt = now
        }
        // 1...3 指且没有候选：保持当前状态，等全部抬起或超时兜底，
        // 避免随后正常的双指滚动被无限延长。
    }

    /// 暂停手势 / 关闭配置 / 权限撤销时调用。清空会话与冷却。
    public func setSessionEnabled(_ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        sessionEnabled = enabled
        if !enabled { resetLocked() }
    }

    /// 会话被取消（Esc、丢帧、阻断、配置变更）：立即放行，不留冷却。
    public func cancelSession() {
        lock.lock()
        defer { lock.unlock() }
        resetLocked()
    }

    /// 候选会话内吞连续滚动；会话结束后只吞可关联的惯性事件。
    ///
    /// - `isContinuous`：离散滚轮事件始终放行；
    /// - `momentum`：会话结束后 200ms 内、且带惯性阶段的连续滚动仍可能来自同一次滑动。
    ///   新的普通滚动（非惯性）立即放行，避免把用户随后的正常滚动当成旧会话吞掉。
    public func shouldSwallow(isContinuous: Bool, momentum: Bool) -> Bool {
        guard isContinuous else { return false }

        lock.lock()
        defer { lock.unlock() }
        guard sessionEnabled else { return false }

        let now = clock()
        if candidateActive, now - lastCandidateAt > Self.frameTimeout {
            // 驱动没送来抬帧：以最后一次候选帧作为会话结束，随后只放行惯性尾巴。
            candidateActive = false
            sessionEndedAt = lastCandidateAt
        }
        if candidateActive { return true }
        guard momentum, sessionEndedAt > 0 else { return false }
        return now - sessionEndedAt <= Self.cooldown
    }

    private func resetLocked() {
        candidateActive = false
        lastCandidateAt = 0
        sessionEndedAt = 0
    }

    // MARK: - Event tap

    @discardableResult
    public func install() -> Bool {
        guard tap == nil else { return true }
        guard AXIsProcessTrusted() else {
            log("辅助功能未授权，跳过 scroll guard")
            return false
        }

        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: soulTouchScrollTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log("创建 CGEventTap 失败（系统可能拒绝了辅助功能事件监听）")
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            CFMachPortInvalidate(created)
            log("创建 CGEventTap run loop source 失败")
            return false
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)

        tap = created
        runLoopSource = source
        isInstalled = true
        repairAttempts = 0
        log("CGEventTap 已安装（scrollWheel）")
        return true
    }

    public func uninstall() {
        teardown()
    }

    /// 系统禁用 tap 后的重建入口；必须在主线程调用。有界重试，不做无限重装。
    public func repair() {
        lock.lock()
        repairScheduled = false
        lock.unlock()

        guard isInstalled else { return }
        if let tap, CGEvent.tapIsEnabled(tap: tap) {
            return
        }

        repairAttempts += 1
        guard repairAttempts <= Self.maximumRepairAttempts else {
            log("CGEventTap 连续被禁用，停止重建并保持放行")
            teardown()
            return
        }

        log("CGEventTap 被系统禁用，重建（第 \(repairAttempts) 次）")
        teardown()
        if !install() {
            log("CGEventTap 重建失败，scroll guard 暂时不可用")
        }
    }

    static let maximumRepairAttempts = 3

    deinit {
        teardown()
    }

    // MARK: - Helpers

    fileprivate func handleTapDisabled() {
        lock.lock()
        if repairScheduled {
            lock.unlock()
            return
        }
        repairScheduled = true
        lock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.repair()
        }
    }

    private func teardown() {
        guard let tap else {
            runLoopSource = nil
            isInstalled = false
            return
        }

        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        self.runLoopSource = nil
        isInstalled = false
        lock.lock()
        resetLocked()
        lock.unlock()
        log("CGEventTap 已移除")
    }

    private func log(_ message: String) {
        FileHandle.standardError.write(Data(("scroll-guard: " + message + "\n").utf8))
    }
}

/// 顶层 C 回调。不要在这里做任何耗时工作：只读事件字段与常量级状态。
private func soulTouchScrollTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let guardObject = Unmanaged<ScrollGuard>
        .fromOpaque(userInfo)
        .takeUnretainedValue()

    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        guardObject.handleTapDisabled()
        return Unmanaged.passUnretained(event)
    case .scrollWheel:
        // 离散滚轮事件始终放行；连续滚动字段只说明形态，不能证明一定来自触控板
        // （Magic Mouse / 平滑滚动软件也可能产生连续滚动），限制写在设置说明里。
        let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
        return guardObject.shouldSwallow(isContinuous: continuous, momentum: momentum)
            ? nil
            : Unmanaged.passUnretained(event)
    default:
        return Unmanaged.passUnretained(event)
    }
}