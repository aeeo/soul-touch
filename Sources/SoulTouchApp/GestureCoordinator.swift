import SoulTouchCore
import SoulTouchPlatform
import AppKit
import ApplicationServices
import Foundation

/// 帧 → 手势事件 → 面板/激活 的桥梁。
///
/// MultitouchSupport 回调和手势识别都在私有串行队列上；识别结果 hop 回主线程
/// 才碰 AppKit、AX 与 runtime.json。激活本身会阻塞几百毫秒，另起队列执行。
final class GestureCoordinator {
    private let gestureQueue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.gesture",
        qos: .userInteractive
    )
    private let activationQueue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.activation",
        qos: .userInitiated
    )

    private let switcher: SwitcherController
    private let windowCache: WindowCache
    private let mru: MRUStore
    private let runtime: RuntimeStatus
    private let scrollGuard: ScrollGuard
    private let heatmapStore: SpatialHeatmapStore?
    private let usageStore: UsageStore
    private var usageTracker = UsageSessionTracker()
    private var systemPressAssociation = SystemPressAssociation()
    private var systemPressEnabled: Bool
    private var trackpad = TrackpadConfig()
    private let thumbnails = ThumbnailService()
    private let actionRunner = ActionRunner(log: { message in AppLog.warn(message) })
    /// 原生面板的实时画布；只有勾选实时叠加且窗口可见时才开启投递。
    private let visualizationLock = NSLock()
    private var visualizationHandler: ((TrackpadScene) -> Void)?
    private var visualizationEnabled = false
    /// 只在手势队列读写；空帧只在「上一帧还有触点」时放行，避免抬指后刷屏。
    private var lastVisualizationHadContacts = false

    private let isAccessibilityTrusted: () -> Bool
    private let onAccessibilityRequired: () -> Void
    private let onMenuRefresh: () -> Void

    private typealias FrameInfo = (timestamp: Double, touchingCount: Int)
    private static let frameWatchdogDelay: TimeInterval = 0.2

    // 手势队列独占
    private var recognizer: GestureRecognizer
    private var paused: Bool
    private var blockScroll: Bool
    private var frameWatchdogs: [Int32: DispatchWorkItem] = [:]
    private var watchdogGenerations: [Int32: Int] = [:]
    /// 连击窗口结束后把等待中的轻点交出去；只在手势队列上读写。
    private var tapFlushWorkItem: DispatchWorkItem?
    /// recognizer.pendingTapGeneration 的本地镜像；只在手势队列上读写。
    private var lastTapGeneration = 0

    // 主线程独占
    private var switcherConfig: SwitcherConfig
    private var bindings: [GestureBinding]
    private var openToken = 0
    /// 当前被系统手势冲突策略暂缓的绑定；只在主线程读写，提交前复核。
    private var blockedBindingIDs: Set<String> = []
    /// 当前切换器由哪条绑定打开；松手提交前要复核它是否仍允许执行。
    private var activeSwitcherBindingID: String?
    var onGestureRecognized: ((GestureBinding) -> Void)?


    init(
        config: SoulTouchConfig,
        paused: Bool,
        switcher: SwitcherController,
        windowCache: WindowCache,
        mru: MRUStore,
        runtime: RuntimeStatus,
        scrollGuard: ScrollGuard,
        usageStore: UsageStore,
        heatmapStore: SpatialHeatmapStore? = nil,
        isAccessibilityTrusted: @escaping () -> Bool,
        onAccessibilityRequired: @escaping () -> Void,
        onMenuRefresh: @escaping () -> Void
    ) {
        self.switcher = switcher
        self.windowCache = windowCache
        self.mru = mru
        self.runtime = runtime
        self.scrollGuard = scrollGuard
        self.systemPressEnabled = config.gestures.contains { $0.enabled && $0.trigger.requiresSystemPress }
        self.usageStore = usageStore
        self.heatmapStore = heatmapStore
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onAccessibilityRequired = onAccessibilityRequired
        self.onMenuRefresh = onMenuRefresh

        self.switcherConfig = config.switcher
        self.bindings = config.gestures
        self.trackpad = config.trackpad
        self.paused = paused
        self.blockScroll = config.engine.blockScrollWhileSwiping
        self.recognizer = GestureCoordinator.makeRecognizer(config, bindings: config.gestures)

        scrollGuard.setSessionEnabled(!paused && config.engine.blockScrollWhileSwiping)

        switcher.onVisibilityChanged = { [weak self] visible in
            self?.runtime.setSwitcherVisible(visible)
            self?.onMenuRefresh()
            if !visible {
                self?.activeSwitcherBindingID = nil
                self?.cancelFrameWatchdog()
                self?.thumbnails.cancelPending()
            }
        }
        switcher.onThumbnailTargetsChanged = { [weak self] windowIDs in
            guard let self else { return }
            self.requestThumbnails(windowIDs, token: self.openToken)
        }
        switcher.onEscape = { [weak self] in
            guard let self, self.switcher.isVisible else { return }
            self.switcher.hide()
            self.openToken += 1
            self.scrollGuard.cancelSession()
            self.gestureQueue.async { [weak self] in
                _ = self?.recognizer.cancel()
                self?.cancelFrameWatchdogLocked()
            }
            self.runtime.recordEvent("切换器已取消（Esc）")
            self.onMenuRefresh()
        }
    }

    /// 面板可见性变化时调用；主线程。handler 固定，enabled 才决定是否投递。
    func setVisualizationHandler(_ handler: ((TrackpadScene) -> Void)?) {
        visualizationLock.lock()
        visualizationHandler = handler
        visualizationLock.unlock()
    }

    func setVisualizationEnabled(_ enabled: Bool) {
        visualizationLock.lock()
        visualizationEnabled = enabled
        visualizationLock.unlock()
    }

    /// 配置热加载 / 启动时应用。会结束当前切换器会话，避免旧状态机跨配置提交。
    /// 退出前清理：取消还没触发的单击 flush。
    func shutdown() {
        gestureQueue.sync {
            tapFlushWorkItem?.cancel()
            tapFlushWorkItem = nil
        }
    }

    func apply(config: SoulTouchConfig, paused: Bool) {
        switcherConfig = config.switcher
        bindings = config.gestures
        switcher.updateSettings(
            wrap: config.switcher.wrap,
            scrollMode: config.switcher.scrollMode,
            position: config.switcher.position,
            config: config.switcher
        )

        if switcher.isVisible {
            switcher.hide()
        }
        openToken += 1

        // 冲突阻断只过滤识别器的有效绑定，不改写用户配置里的 enabled。
        let effective = effectiveBindings(config.gestures)
        gestureQueue.async { [weak self] in
            guard let self else { return }
            self.recognizer = Self.makeRecognizer(config, bindings: effective)
            self.systemPressAssociation = SystemPressAssociation()
            self.systemPressEnabled = config.gestures.contains { $0.enabled && $0.trigger.requiresSystemPress }
            self.cancelTapFlushLocked()
            self.paused = paused
            self.trackpad = config.trackpad
            self.blockScroll = config.engine.blockScrollWhileSwiping
            self.cancelFrameWatchdogLocked()
            self.scrollGuard.setSessionEnabled(!paused && self.blockScroll)
            self.scrollGuard.cancelSession()
        }
    }

    /// 系统手势快照刷新后调用（主线程）。
    ///
    /// 只有「被阻断的绑定集合发生变化」才重建识别器并取消进行中的会话，
    /// 避免每次刷新都打断用户正在做的手势。所有执行路径仍会在提交前复核。
    func applyConflictReport(_ report: SystemConflictReport, config: SoulTouchConfig) {
        let blocked = report.isBlocked
        let changed = blocked != blockedBindingIDs
        blockedBindingIDs = blocked
        guard changed else { return }

        // 识别器会被重建，当前会话必然失去资格：可见的切换器与滚动抑制都要一起取消，
        // 否则面板会悬挂、抬指也不会再产生提交事件。
        if switcher.isVisible || activeSwitcherBindingID != nil {
            if switcher.isVisible { switcher.hide() }
            activeSwitcherBindingID = nil
            scrollGuard.cancelSession()
            runtime.recordEvent("系统手势策略更新：进行中的切换器已取消", level: .warning)
        }
        openToken += 1

        let effective = effectiveBindings(config.gestures)
        gestureQueue.async { [weak self] in
            guard let self else { return }
            _ = self.recognizer.cancel()
            self.recognizer = Self.makeRecognizer(config, bindings: effective)
            self.cancelFrameWatchdogLocked()
            self.cancelTapFlushLocked()
            self.scrollGuard.cancelSession()
        }
    }

    private func effectiveBindings(_ all: [GestureBinding]) -> [GestureBinding] {
        let blocked = blockedBindingIDs
        return all.filter { !blocked.contains($0.id) }
    }

    func setPaused(_ paused: Bool) {
        self.paused = paused
        if paused, switcher.isVisible {
            switcher.hide()
        }
        openToken += 1

        gestureQueue.async { [weak self] in
            guard let self else { return }
            _ = self.recognizer.cancel()
            self.cancelFrameWatchdogLocked()
            self.cancelTapFlushLocked()
            self.paused = paused
            self.scrollGuard.setSessionEnabled(!paused && self.blockScroll)
            self.scrollGuard.cancelSession()
        }
    }

    func suspendForSleep() {
        openToken += 1
        if switcher.isVisible {
            switcher.hide()
        }
        gestureQueue.async { [weak self] in
            guard let self else { return }
            _ = self.recognizer.cancel()
            self.cancelFrameWatchdogLocked()
            self.cancelTapFlushLocked()
            self.scrollGuard.cancelSession()
        }
    }

    func permissionsRevoked() {
        if switcher.isVisible {
            switcher.hide()
        }
        openToken += 1
        gestureQueue.async { [weak self] in
            _ = self?.recognizer.cancel()
            self?.cancelFrameWatchdogLocked()
            self?.cancelTapFlushLocked()
            self?.scrollGuard.setSessionEnabled(false)
            self?.scrollGuard.cancelSession()
        }
        runtime.recordEvent("辅助功能权限被收回，已清空手势会话", level: .warning)
        onMenuRefresh()
    }

    // MARK: - 输入

    /// 在 MultitouchSupport 线程被调用：只投递到串行队列。
    func ingestSystemPress(stage: Int, timestamp: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        guard timestamp.isFinite, abs(now - timestamp) <= 0.25 else { return }
        let actionToken = openToken
        gestureQueue.async { [weak self] in
            guard let self, !self.paused, self.systemPressEnabled, let device = self.systemPressAssociation.device(at: timestamp) else { return }
            guard let frameTime = self.systemPressAssociation.frameTimestamp(for: device, at: timestamp) else { return }
            let events = self.recognizer.updateSystemPress(deviceID: device, stage: stage, timestamp: frameTime)
            if !events.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.openToken == actionToken else { return }
                    self.process(events, frameInfo: nil, switcherBindingID: nil)
                }
            }
            self.scheduleTapFlushLocked()
        }
    }

    func ingest(_ frame: TouchFrame) {
        gestureQueue.async { [weak self] in
            guard let self else { return }

            self.systemPressAssociation.observe(frame, at: ProcessInfo.processInfo.systemUptime)
            self.heatmapStore?.record(frame)
            // 使用统计只记新触摸会话命中的区域；暂停手势也计数。
            if let zone = self.usageTracker.consume(frame, trackpad: self.trackpad) {
                self.usageStore.record(zoneID: zone)
            }
            guard !self.paused else {
                // 暂停手势时仍允许看实时触摸；画布只读，不参与识别。
                self.deliverVisualization(frame, snapshot: nil)
                return
            }

            let events = self.recognizer.handle(frame)
            if self.blockScroll {
                // 只有已进入「有明确滑动绑定候选 + 方向已锁定」的四指会话才进入抑制。
                self.scrollGuard.noteSession(
                    touchingCount: frame.touchingContacts.count,
                    candidate: self.recognizer.swipeCandidateActive(deviceID: frame.deviceID)
                )
            } else {
                self.scrollGuard.cancelSession()
            }
            let snapshot = self.isVisualizationEnabled()
                ? self.recognizer.liveSnapshot(deviceID: frame.deviceID)
                : nil
            self.deliverVisualization(frame, snapshot: snapshot)
            self.scheduleTapFlushLocked()
            let progress2D = self.recognizer.switcherProgress2D(deviceID: frame.deviceID)
            let frameInfo = self.recognizer.lastFrameInfo(deviceID: frame.deviceID)
            let switcherBinding = self.recognizer.switcherBindingID(deviceID: frame.deviceID)

            if frame.touchingContacts.isEmpty || Self.containsTerminalEvent(events) {
                self.cancelFrameWatchdogLocked(deviceID: frame.deviceID)
            } else {
                self.scheduleFrameWatchdogLocked(deviceID: frame.deviceID)
            }

            guard !events.isEmpty || progress2D != nil else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.process(events, frameInfo: frameInfo, switcherBindingID: switcherBinding)
                guard self.switcher.isVisible else { return }
                // 面板始终按网格渲染并导航（单行就是 1 行的网格）。
                if let progress2D {
                    self.switcher.moveGrid(horizontal: progress2D.horizontal, vertical: progress2D.vertical)
                }
            }
        }
    }

    private func isVisualizationEnabled() -> Bool {
        visualizationLock.lock()
        defer { visualizationLock.unlock() }
        return visualizationEnabled
    }

    /// 手势队列调用：只在勾选实时叠加时把场景丢给主线程。
    /// 抬指后的空帧只放行一次；轨迹淡出由 LiveTouchModel 自己处理。
    private func deliverVisualization(_ frame: TouchFrame, snapshot: LiveSessionSnapshot?) {
        visualizationLock.lock()
        let enabled = visualizationEnabled
        let handler = visualizationHandler
        visualizationLock.unlock()
        guard enabled, let handler else { return }

        let isEmpty = frame.touchingContacts.isEmpty
        if isEmpty && !lastVisualizationHadContacts { return }
        lastVisualizationHadContacts = !isEmpty

        let scene = TrackpadScene.make(
            frame: frame,
            trackpad: trackpad,
            session: snapshot
        )
        DispatchQueue.main.async {
            handler(scene)
        }
    }

    // MARK: - 事件（主线程）

    private func process(
        _ events: [GestureEvent],
        frameInfo: FrameInfo?,
        switcherBindingID: String? = nil
    ) {
        guard !paused else { return }
        for event in events {
            switch event {
            case .switcherOpened(let axis):
                activeSwitcherBindingID = switcherBindingID
                if let id = switcherBindingID, blockedBindingIDs.contains(id) {
                    runtime.recordEvent("已按系统冲突策略暂缓切换器（\(id)）", level: .warning)
                    continue
                }
                if let binding = bindings.first(where: { $0.id == switcherBindingID }) {
                    onGestureRecognized?(binding)
                }
                openSwitcher(axis: axis)
            case .switcherMoved(let steps):
                // 兼容事件：选择已由连续 progress 驱动，这里只留日志。
                if steps != 0 {
                    AppLog.info("switcher moved steps=\(steps)（兼容日志）")
                }
            case .switcherCommitted(_, let quickFlick):
                cancelFrameWatchdog()
                if let id = activeSwitcherBindingID, blockedBindingIDs.contains(id) {
                    if switcher.isVisible { switcher.hide() }
                    activeSwitcherBindingID = nil
                    runtime.recordEvent("系统冲突策略更新：已阻止切换器提交（\(id)）", level: .warning)
                    continue
                }
                commit(quickFlick: quickFlick, frameInfo: frameInfo)
            case .switcherCancelled:
                cancelFrameWatchdog()
                activeSwitcherBindingID = nil
                scrollGuard.cancelSession()
                if switcher.isVisible {
                    switcher.hide()
                    runtime.recordEvent("切换器已取消")
                }
            case .recognized(let bindingID):
                // 延迟轻点、多步序列完成都在这里落地：提交前复核当前冲突策略。
                guard !blockedBindingIDs.contains(bindingID) else {
                    AppLog.info("忽略 \(bindingID)：系统手势冲突策略暂缓")
                    runtime.recordEvent("已按系统冲突策略暂缓手势（\(bindingID)）", level: .warning)
                    continue
                }
                guard let binding = bindings.first(where: { $0.id == bindingID && $0.enabled }) else {
                    AppLog.warn("识别到未知绑定 \(bindingID)，已忽略")
                    continue
                }
                onGestureRecognized?(binding)
                perform(binding, trigger: Self.triggerLabel(binding))
            }
        }
    }

    private func perform(_ binding: GestureBinding, trigger: String) {
        guard !switcher.isVisible else {
            AppLog.info("忽略 \(trigger)：切换器可见")
            return
        }
        if case .switcher = binding.action {
            AppLog.warn("\(trigger) 绑定 \(binding.id) 的 switcher 动作只能由 switcher 手势触发")
            return
        }
        guard isAccessibilityTrusted() else {
            let message = "辅助功能未授权：拒绝执行手势动作（\(trigger)）"
            AppLog.warn(message)
            runtime.recordError(message)
            onAccessibilityRequired()
            return
        }

        AppLog.info("执行手势 \(trigger) binding=\(binding.id)")
        actionRunner.run(binding.action) { [weak self] result in
            guard let self else { return }
            if case .failure(let error) = result {
                self.runtime.recordError("手势动作失败（\(binding.id)）：\(error.description)")
            }
        }
    }

    private func openSwitcher(axis: GestureAxis) {
        guard !switcher.isVisible else { return }

        guard isAccessibilityTrusted() else {
            let message = "辅助功能未授权：无法枚举或切换窗口"
            AppLog.warn(message)
            runtime.recordError(message)
            onAccessibilityRequired()
            return
        }

        let cards = windowCache.cards(config: switcherConfig)
        guard !cards.isEmpty else {
            AppLog.warn("没有可切换的窗口，不显示切换器")
            runtime.recordEvent("没有可切换的窗口，未显示切换器", level: .warning)
            return
        }

        let screen = switcher.screen(for: switcherConfig.screen)
        guard switcher.show(
            cards: cards,
            wrap: switcherConfig.wrap,
            scrollMode: switcherConfig.scrollMode,
            position: switcherConfig.position,
            on: screen
        ) else {
            return
        }

        openToken += 1
        let token = openToken
        AppLog.info("切换器显示（\(axis.rawValue)），\(cards.count) 个窗口")

        // 占位图已经显示；后台抓当前可见窗口，完成后按 token 原地替换。
        switcher.emitNewThumbnailTargets()

        // 面板使用缓存立即出现；随后刷新一次，仍打开时原地更新。
        windowCache.refresh { [weak self] in
            guard let self,
                  self.switcher.isVisible,
                  self.openToken == token else {
                return
            }
            let updated = self.windowCache.cards(config: self.switcherConfig)
            self.switcher.update(cards: updated)
        }
    }

    private func requestThumbnails(_ windowIDs: [UInt32], token: Int) {
        guard switcherConfig.thumbnails, !windowIDs.isEmpty else { return }

        thumbnails.request(windowIDs: windowIDs) { [weak self] windowID, image in
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.switcher.isVisible,
                      self.openToken == token else {
                    return
                }
                self.switcher.applyThumbnail(id: windowID, image: image)
            }
        }
    }

    private func commit(quickFlick: Bool, frameInfo: FrameInfo?) {
        defer { activeSwitcherBindingID = nil }
        guard switcher.isVisible else { return }

        let touchingCount = frameInfo.map { "\($0.touchingCount)" } ?? "unknown"
        let lastFrameAt = frameInfo.map { String(format: "%.3f", $0.timestamp) } ?? "unknown"
        AppLog.info(
            "switcher commit quickFlick=\(quickFlick) selected=\(switcher.selectedIndex) "
                + "grid=\(switcher.gridSelection.row),\(switcher.gridSelection.column) cards=\(switcher.cards.count) "
                + "lastTouchingCount=\(touchingCount) lastFrameAt=\(lastFrameAt)"
        )

        let cards = switcher.cards
        let targetIndex: Int
        if quickFlick, switcherConfig.quickFlick, cards.count > 1 {
            targetIndex = 1
        } else {
            // 选中事实源是 selectedIndex：二维导航只维护它，松手按它提交。
            targetIndex = switcher.selectedIndex
        }

        switcher.hide()

        guard cards.indices.contains(targetIndex) else { return }

        if targetIndex == 0 {
            runtime.recordEvent("切换器提交：保留当前窗口")
            AppLog.info("提交 index 0，只关闭面板")
            return
        }

        let target = cards[targetIndex]
        guard let window = windowCache.cachedWindows().first(where: { $0.id == target.id }) else {
            let message = "切换目标窗口 \(target.id) 已不在当前窗口列表中"
            AppLog.error(message)
            runtime.recordError(message)
            return
        }
        activate(window)
    }

    private func activate(_ window: WindowItem) {
        AppLog.info("准备激活窗口 \(window.id)（\(window.appName) — \(window.title)）")
        runtime.recordEvent("准备激活窗口 \(window.id)")

        activationQueue.async { [weak self] in
            let result = WindowActivator.activate(window)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }

                self.runtime.recordActivation(window: window, result: result)
                if result.success {
                    self.mru.note(pid: window.pid, windowID: window.id)
                    AppLog.info("激活成功：\(result.message)")
                } else {
                    AppLog.error("激活失败：\(result.message)")
                }
                self.windowCache.refresh()
                self.onMenuRefresh()
            }
        }
    }


    // MARK: - 末帧 watchdog

    private static func triggerLabel(_ binding: GestureBinding) -> String {
        let region = binding.trigger.region == "any" ? "任意区域" : binding.trigger.region
        let press = binding.trigger.press == .any ? "" : "/\(binding.trigger.press.rawValue)"
        return "\(binding.trigger.fingers)指 \(binding.trigger.pattern.typeName)\(press) region=\(region)"
    }

    private static func containsTerminalEvent(_ events: [GestureEvent]) -> Bool {
        events.contains { event in
            switch event {
            case .switcherCommitted, .switcherCancelled:
                return true
            default:
                return false
            }
        }
    }

    /// 每帧/进度重置；0.2s 无新帧时在 gestureQueue 上 forceFinish 并提交。
    private func scheduleFrameWatchdogLocked(deviceID: Int32) {
        let generation = (watchdogGenerations[deviceID] ?? 0) + 1
        watchdogGenerations[deviceID] = generation
        frameWatchdogs[deviceID]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.watchdogGenerations[deviceID] == generation else { return }
            self.frameWatchdogs.removeValue(forKey: deviceID)
            let info = self.recognizer.lastFrameInfo(deviceID: deviceID)
            let events = self.recognizer.forceFinish(deviceID: deviceID)
            self.scheduleTapFlushLocked()
            if !events.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.process(events, frameInfo: info) }
            }
        }
        frameWatchdogs[deviceID] = work
        gestureQueue.asyncAfter(deadline: .now() + Self.frameWatchdogDelay, execute: work)
    }

    private func cancelFrameWatchdogLocked(deviceID: Int32? = nil) {
        let ids = deviceID.map { [$0] } ?? Array(frameWatchdogs.keys)
        for id in ids {
            // An asynchronous hide from the previous session cannot cancel a new switcher.
            if deviceID == nil && recognizer.switcherProgress(deviceID: id) != nil { continue }
            watchdogGenerations[id] = (watchdogGenerations[id] ?? 0) + 1
            frameWatchdogs.removeValue(forKey: id)?.cancel()
        }
    }

    /// 每次喂帧后重排一次：连击窗口从「最后一帧」开始算。
    private func scheduleTapFlushLocked() {
        guard recognizer.hasPendingTap else {
            cancelTapFlushLocked()
            lastTapGeneration = recognizer.pendingTapGeneration
            return
        }
        // 只有「等待中的轻点发生变化」才重排；持续触摸帧不应该无限推迟单击动作。
        guard recognizer.pendingTapGeneration != lastTapGeneration || tapFlushWorkItem == nil else {
            return
        }
        cancelTapFlushLocked()
        lastTapGeneration = recognizer.pendingTapGeneration
        let delay = recognizer.multiTapWindowSeconds + 0.02
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.switcher.isVisible {
                    // 切窗面板还开着时不能 flush：perform 会因面板可见直接丢掉轻点。
                    // 把 flush 推后，等面板隐藏再执行。
                    self.gestureQueue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        guard let self else { return }
                        self.tapFlushWorkItem = nil
                        self.scheduleTapFlushLocked()
                    }
                    return
                }
                self.gestureQueue.async { [weak self] in
                    guard let self else { return }
                    let events = self.recognizer.flushPendingTaps()
                    self.tapFlushWorkItem = nil
                    guard !events.isEmpty else { return }
                    DispatchQueue.main.async { [weak self] in
                        self?.process(events, frameInfo: nil)
                    }
                }
            }
        }
        tapFlushWorkItem = item
        gestureQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelTapFlushLocked() {
        tapFlushWorkItem?.cancel()
        tapFlushWorkItem = nil
    }

    /// 主线程/其他队列调用：把取消投递到 gestureQueue。
    private func cancelFrameWatchdog() {
        gestureQueue.async { [weak self] in
            self?.cancelFrameWatchdogLocked()
        }
    }

    private static func makeRecognizer(
        _ config: SoulTouchConfig,
        bindings: [GestureBinding]
    ) -> GestureRecognizer {
        GestureRecognizer(
            bindings: bindings,
            rules: GestureRules(config: config)
        )
    }
}
