import Foundation

/// 手势状态机的可调参数。长度单位是毫米，时间单位是秒。
public struct GestureRules {
    public var trackpad: TrackpadConfig
    public var stepMillimeters: Int
    public var minimumFingers: Int
    public var enableOneFinger: Bool
    public var enableTwoFinger: Bool
    public var horizontalDominance: Double
    public var quickFlickWindow: Double
    public var settleSeconds: Double

    public init(
        trackpad: TrackpadConfig = TrackpadConfig(),
        stepMillimeters: Int = 10,
        minimumFingers: Int = 3,
        enableOneFinger: Bool = false,
        enableTwoFinger: Bool = false,
        horizontalDominance: Double = 1.6,
        quickFlickWindow: Double = 0.22,
        settleSeconds: Double = 0.035
    ) {
        self.trackpad = trackpad
        self.stepMillimeters = stepMillimeters
        self.minimumFingers = max(1, min(5, minimumFingers))
        self.enableOneFinger = enableOneFinger
        self.enableTwoFinger = enableTwoFinger
        self.horizontalDominance = horizontalDominance
        self.quickFlickWindow = quickFlickWindow
        self.settleSeconds = settleSeconds
    }

    /// 从整份配置取识别参数：阈值来自 trackpad，步长与手势门控来自 engine/switcher。
    public init(config: SoulTouchConfig) {
        self.init(
            trackpad: config.trackpad,
            stepMillimeters: config.switcher.stepMillimeters,
            minimumFingers: config.engine.minimumFingers,
            enableOneFinger: config.engine.enableOneFinger,
            enableTwoFinger: config.engine.enableTwoFinger
        )
    }

    public var thresholds: TrackpadThresholds { trackpad.thresholds }
    public var trackpadWidthMillimeters: Double { trackpad.sizeMillimeters.width }
    public var trackpadHeightMillimeters: Double { trackpad.sizeMillimeters.height }

    public var multiTapSeconds: Double { Double(thresholds.multiTapMs) / 1000 }
    public var holdSeconds: Double { Double(thresholds.holdMs) / 1000 }
    public var swipeMillimeters: Double { Double(thresholds.swipeMillimeters) }
    public var dragMillimeters: Double { Double(thresholds.dragMillimeters) }
    public var tapMaxTravelMillimeters: Double { 3.0 }
    public var pressureLight: Double { thresholds.pressureLight }
    public var pressureHard: Double { thresholds.pressureHard }
    public var pressureRawMax: Double { Double(max(thresholds.pressureRawMax, 1)) }

    /// 原始压力 → 0..2 的档位。阈值实现与面板共用 `TrackpadThresholds`。
    public func pressureStage(_ rawPressure: Float) -> Int {
        thresholds.pressureStage(rawPressure: rawPressure)
    }
}

/// 状态机只描述「发生了什么」，不负责窗口索引、排序或激活。
public enum GestureEvent: Equatable {
    case switcherOpened(axis: GestureAxis)
    case switcherMoved(steps: Int)
    case switcherCommitted(steps: Int, quickFlick: Bool)
    case switcherCancelled
    /// 一条具体绑定被匹配；Coordinator 按 id 找回 binding 再执行动作。
    case recognized(bindingID: String)
}

/// 供实时可视化读取的会话快照。调用方只展示，不重算识别。
public struct LiveSessionSnapshot: Equatable {
    public var fingers: Int
    public var region: String
    public var press: PressLevel
    public var elapsedMilliseconds: Int
    public var consumed: Bool
    public var candidates: [String]
    public var lastEvent: String?

    public init(
        fingers: Int,
        region: String,
        press: PressLevel,
        elapsedMilliseconds: Int,
        consumed: Bool,
        candidates: [String],
        lastEvent: String?
    ) {
        self.fingers = fingers
        self.region = region
        self.press = press
        self.elapsedMilliseconds = elapsedMilliseconds
        self.consumed = consumed
        self.candidates = candidates
        self.lastEvent = lastEvent
    }
}

/// 纯 Swift 手势识别器：无 AppKit、无私有 API、无定时器。
/// 所有状态按 deviceID 隔离，多台触控板互不影响。
public final class GestureRecognizer {
    private struct Point {
        var x: Float
        var y: Float
    }

    private struct SwitcherState {
        var axis: GestureAxis
        var bindingID: String
        var openedAt: Double
        var lastSteps: Int
        var progress: Double = 0
        var baseProgress: Double = 0
        var action: GestureAction = .switcher
        /// 第二个轴的进度：横向换窗口、纵向换应用时两轴要同时跟踪。
        var crossProgress: Double = 0
        var crossBaseProgress: Double = 0
    }

    private struct OperationEvidence {
        var pressStage: Int
        var systemStage: Int
        var duration: Double
        var travel: Double
        var direction: SwipeDirection?
        var longReady: Set<String>
        var longBeforeMovement: Set<String>
    }
    private struct PendingSequence {
        var fingers: Int
        var region: String
        var operations: [OperationEvidence]
        var deadline: Double
        var completed: GestureBinding?
    }

    private enum Phase: Equatable {
        case idle
        case candidate
        case session
        case rejected
        case awaitingLift
    }

    private struct DeviceState {
        var phase: Phase = .idle
        var firstSeen: [Int32: Point] = [:]
        var lastSeen: [Int32: Point] = [:]
        var candidateStart: Double = 0
        var maxCount: Int = 0
        var expectedFingers: Int = 0
        var candidates: [GestureBinding] = []
        var baselineSpread: Float = 0
        var baselineAngle: Double = 0
        var baselineCentroid = Point(x: 0, y: 0)
        var switcher: SwitcherState?
        var actionConsumed = false
        var maxTravel: Double = 0
        var lockedDirection: SwipeDirection?
        var qualifyingSince: [String: Double] = [:]
        var longReady: Set<String> = []
        var longBeforeMovement: Set<String> = []
        var movementStarted = false
        var sessionContactIDs: Set<Int32> = []
        var lastFrameTimestamp: Double = 0
        var lastTouchingCount: Int = 0
        var sessionRegion = ""
        var currentSystemPressStage = 0
        var peakSystemPressStage = 0
        var currentPressure: Float = 0
        var peakPressure: Float = 0
        var lastEventID: String?
    }

    public let rules: GestureRules
    private let bindings: [GestureBinding]
    private var states: [Int32: DeviceState] = [:]
    private var pendingTaps: [Int32: PendingSequence] = [:]

    public init(bindings: [GestureBinding], rules: GestureRules = .init()) {
        self.bindings = bindings.filter(\.enabled)
        self.rules = rules
    }

    /// 是否还有等待连击窗口的轻点；Coordinator 用它决定要不要排一次 flush 定时器。
    public var hasPendingTap: Bool {
        pendingTaps.keys.contains { !continuationActive(deviceID: $0) }
    }

    /// 每次轻点等待状态变化都会 +1；Coordinator 只在它变化时重排 flush 定时器，
    /// 避免「有一根手指一直按着、每帧都重排」把单击动作无限延后。
    public private(set) var pendingTapGeneration = 0

    /// 连击窗口的时长，供 Coordinator 排 timer。
    public var multiTapWindowSeconds: Double {
        rules.multiTapSeconds
    }

    public func handle(_ frame: TouchFrame) -> [GestureEvent] {
        let touching = frame.contacts.filter(\.isTouching)
        var state = states[frame.deviceID] ?? DeviceState()

        if state.phase == .idle && shouldStartSession(touching: touching) {
            state = DeviceState()
            state.phase = .candidate
            state.candidateStart = frame.timestamp
            state.maxCount = touching.count
        }

        track(touching, in: &state)
        if !touching.isEmpty { state.currentPressure = peakPressure(touching) }
        state.peakPressure = max(state.peakPressure, peakPressure(touching))
        updateOperationEvidence(state: &state, timestamp: frame.timestamp, touching: touching)

        var events: [GestureEvent] = []
        if let pending = pendingTaps[frame.deviceID], frame.timestamp > pending.deadline,
           state.candidateStart > pending.deadline || state.phase == .idle {
            events += finishPending(deviceID: frame.deviceID)
        }
        switch state.phase {
        case .idle:
            break
        case .candidate:
            events += handleCandidate(frame: frame, touching: touching, state: &state)
        case .session:
            events += advanceSession(frame: frame, touching: touching, state: &state)
        case .rejected, .awaitingLift:
            if touching.isEmpty {
                state = DeviceState()
            }
        }

        state.lastFrameTimestamp = frame.timestamp
        state.lastTouchingCount = touching.count
        states[frame.deviceID] = state
        return events
    }

    /// Esc 等外部取消。清空全部设备状态与等待中的连击。
    public func cancel() -> [GestureEvent] {
        let events = states.keys.sorted().compactMap { deviceID -> GestureEvent? in
            guard states[deviceID]?.switcher != nil else { return nil }
            return .switcherCancelled
        }
        states.removeAll()
        pendingTaps.removeAll()
        pendingTapGeneration += 1
        return events
    }

    /// 该设备当前 switcher 的连续进度（轴向毫米 / stepMillimeters，带符号）。
    public func switcherProgress(deviceID: Int32) -> Double? {
        states[deviceID]?.switcher?.progress
    }

    /// 二维导航用：按屏幕绝对轴返回进度，与切换器用哪条绑定打开无关。
    ///
    /// 调用方不该猜「主轴是 x 还是 y」——纵向绑定打开时主轴是 y，
    /// 若原样透传会让横滑变成换应用。任一轴没在滑动会话里时返回 nil。
    public func switcherProgress2D(deviceID: Int32) -> (horizontal: Double, vertical: Double)? {
        guard let switcher = states[deviceID]?.switcher else { return nil }
        // progress 沿 axis，crossProgress 沿另一条轴。
        return switcher.axis == .horizontal
            ? (switcher.progress, switcher.crossProgress)
            : (switcher.crossProgress, switcher.progress)
    }

    /// 打开切换器的绑定 id；用于松手提交前复核冲突策略是否仍允许。
    public func switcherBindingID(deviceID: Int32) -> String? {
        states[deviceID]?.switcher?.bindingID
    }

    /// 当前会话是否已有明确的四指及以上滑动绑定候选，并且方向已锁定。
    /// ScrollGuard 只在它为 true 时抑制滚动，避免「落下四指就开始吞」。
    public func swipeCandidateActive(deviceID: Int32) -> Bool {
        guard let state = states[deviceID], state.phase == .session,
              state.expectedFingers >= 4,
              state.lockedDirection != nil else { return false }
        return state.candidates.contains { $0.trigger.operations.last?.swipe == true }
    }

    /// 该设备最近一帧的时间戳与 touching 手指数；Coordinator 用它区分真正抬指与掉帧。
    public func lastFrameInfo(deviceID: Int32) -> (timestamp: Double, touchingCount: Int)? {
        guard let state = states[deviceID] else { return nil }
        return (state.lastFrameTimestamp, state.lastTouchingCount)
    }

    /// System stages are evidence only. Only the final finger lift completes an operation.
    @discardableResult
    public func updateSystemPress(deviceID: Int32, stage: Int, timestamp: Double? = nil) -> [GestureEvent] {
        guard var state = states[deviceID], state.phase == .candidate || state.phase == .session else { return [] }
        let eventTime = timestamp ?? state.lastFrameTimestamp
        for (key, since) in state.qualifyingSince where eventTime - since >= rules.holdSeconds { state.longReady.insert(key) }
        state.currentSystemPressStage = min(2, max(0, stage))
        state.peakSystemPressStage = max(state.peakSystemPressStage, state.currentSystemPressStage)
        let contacts = state.lastSeen.map { TouchContact(id: $0.key, state: 4, x: $0.value.x, y: $0.value.y, pressure: state.currentPressure) }
        updateOperationEvidence(state: &state, timestamp: timestamp ?? state.lastFrameTimestamp, touching: contacts)
        states[deviceID] = state
        return []
    }

    public func liveSnapshot(deviceID: Int32) -> LiveSessionSnapshot? {
        guard let state = states[deviceID], state.phase == .session else { return nil }
        let press: PressLevel
        switch rules.pressureStage(state.peakPressure) {
        case 2: press = .hard
        case 1: press = .light
        default: press = .any
        }
        return LiveSessionSnapshot(
            fingers: state.expectedFingers,
            region: state.sessionRegion,
            press: press,
            elapsedMilliseconds: Int(max(0, state.lastFrameTimestamp - state.candidateStart) * 1000),
            consumed: state.actionConsumed,
            candidates: state.candidates.map(\.id),
            lastEvent: state.lastEventID
        )
    }

    private func continuationActive(deviceID: Int32) -> Bool {
        guard let pending = pendingTaps[deviceID], let state = states[deviceID] else { return false }
        return (state.phase == .candidate || state.phase == .session) && state.candidateStart <= pending.deadline
    }

    public func flushPendingTaps() -> [GestureEvent] {
        pendingTaps.keys.sorted().filter { !continuationActive(deviceID: $0) }
            .flatMap { finishPending(deviceID: $0) }
    }

    /// 没有末帧时由 Coordinator 的 watchdog 调用。
    public func forceFinish(deviceID: Int32? = nil) -> [GestureEvent] {
        var events: [GestureEvent] = []
        let deviceIDs = deviceID.map { [$0] } ?? Array(states.keys).sorted()
        for deviceID in deviceIDs {
            guard let state = states[deviceID], state.phase == .session || state.phase == .candidate else {
                continue
            }

            if state.lastTouchingCount > 0 {
                if state.switcher != nil {
                    events.append(.switcherCancelled)
                }
                pendingTaps.removeValue(forKey: deviceID)
                pendingTapGeneration += 1
                var awaiting = DeviceState()
                awaiting.phase = .awaitingLift
                awaiting.lastFrameTimestamp = state.lastFrameTimestamp
                states[deviceID] = awaiting
                continue
            }

            if let event = commitEvent(for: state, timestamp: state.lastFrameTimestamp) {
                events.append(event)
            }
            states[deviceID] = DeviceState()
        }
        return events
    }

    // MARK: - Candidate / settle

    private func shouldStartSession(touching: [TouchContact]) -> Bool {
        let count = touching.count
        guard count >= rules.minimumFingers, count <= maximumConfiguredFingers + 1 else { return false }
        guard isFingerCountEnabled(count) else { return false }
        // 允许第 4/5 指晚到：先用较少的手指开 candidate，beginSession 找不到对应
        // 绑定就会继续等，手指数到齐后再真正开会话。
        return true
    }

    /// 1 指/2 指必须由 engine 的显式开关放行；3 指以上始终允许。
    private func isFingerCountEnabled(_ count: Int) -> Bool {
        if count <= 1 { return rules.enableOneFinger }
        if count == 2 { return rules.enableTwoFinger }
        return true
    }

    private var maximumConfiguredFingers: Int {
        bindings.map(\.trigger.fingers).max() ?? rules.minimumFingers
    }

    private func handleCandidate(
        frame: TouchFrame,
        touching: [TouchContact],
        state: inout DeviceState
    ) -> [GestureEvent] {
        if touching.isEmpty {
            let previous = state.lastSeen.map { TouchContact(id: $0.key, state: 4, x: $0.value.x, y: $0.value.y, pressure: state.peakPressure) }
            if beginSession(count: state.maxCount, touching: previous, state: &state) {
                return finishSession(frame: frame, state: &state)
            }
            state = DeviceState()
            return []
        }
        guard touching.count >= rules.minimumFingers else { return [] }

        state.maxCount = max(state.maxCount, touching.count)
        let candidateCount = max(state.maxCount, touching.count)
        let moved = maxTravelMM(touching: touching, state: state)

        var began = false
        if moved > rules.swipeMillimeters {
            began = beginSession(count: candidateCount, touching: touching, state: &state)
        } else if frame.timestamp - state.candidateStart >= rules.settleSeconds {
            began = beginSession(count: candidateCount, touching: touching, state: &state)
        } else {
            return []
        }

        guard began, state.phase == .session else { return [] }
        return advanceSession(frame: frame, touching: touching, state: &state)
    }

    @discardableResult
    private func beginSession(
        count: Int,
        touching: [TouchContact],
        state: inout DeviceState
    ) -> Bool {
        var expected = count
        var matches = bindings.filter { $0.trigger.fingers == count }

        // 只容忍「多出一根手掌」这一种情况：5 指退回 4 指（6 指退回 5 指）。
        // 不能把 4 指退回 3 指，否则 3 指绑定会被第 4 指误触发。
        if matches.isEmpty, count >= 5, count - 1 >= 4, isFingerCountEnabled(count - 1) {
            expected = count - 1
            matches = bindings.filter { $0.trigger.fingers == expected }
        }

        guard !matches.isEmpty, isFingerCountEnabled(expected) else {
            state.phase = .candidate
            state.candidates = []
            state.sessionContactIDs = []
            return false
        }

        state.phase = .session
        state.expectedFingers = expected
        state.candidates = matches
        state.baselineSpread = xSpread(touching)
        state.baselineCentroid = centroid(touching)
        state.baselineAngle = contactAngle(touching)
        state.actionConsumed = false
        state.switcher = nil
        state.lastEventID = nil
        let selected = activeContacts(touching: touching, expected: expected, state: state)
            ?? Array(touching.prefix(expected))
        state.sessionRegion = regionID(for: selected, expected: expected)
        state.sessionContactIDs = Set(selected.prefix(expected).map(\.id))
        return true
    }

    // MARK: - Session

    private func advanceSession(
        frame: TouchFrame,
        touching: [TouchContact],
        state: inout DeviceState
    ) -> [GestureEvent] {
        guard state.phase == .session else { return [] }
        let expected = state.expectedFingers

        if touching.isEmpty {
            return finishSession(frame: frame, state: &state)
        }

        let active: [TouchContact]
        var didRebindContacts = false
        if state.switcher != nil {
            let tracked = touching.filter { state.sessionContactIDs.contains($0.id) }
            if tracked.count >= expected {
                active = Array(tracked.prefix(expected))
            } else if touching.count == expected {
                state.sessionContactIDs = Set(touching.map(\.id))
                active = touching
                didRebindContacts = true
            } else {
                return []
            }
        } else {
            guard touching.count >= expected else { return [] }

            if hasMovingExtraContacts(touching: touching, expected: expected, state: state) {
                state.phase = .rejected
                state.candidates = []
                state.switcher = nil
                return []
            }

            if touching.count == expected,
               state.baselineSpread >= 0.01,
               isPinching(touching, state: state) {
                state.phase = .rejected
                state.candidates = []
                state.switcher = nil
                return []
            }

            guard let selected = activeContacts(
                touching: touching,
                expected: expected,
                state: state
            ) else {
                return []
            }
            active = selected
        }

        let delta = meanDisplacement(of: active, state: state)
        let dxMm = Double(delta.x) * rules.trackpadWidthMillimeters
        let dyMm = Double(delta.y) * rules.trackpadHeightMillimeters

        if let switcher = state.switcher {
            let step = Double(rules.stepMillimeters)
            let primaryRaw = switcher.axis == .horizontal ? dxMm : dyMm
            let crossRaw = switcher.axis == .horizontal ? dyMm : dxMm
            let primaryRawProgress = step > 0 ? primaryRaw / step : 0
            let crossRawProgress = step > 0 ? crossRaw / step : 0
            if didRebindContacts {
                state.switcher?.baseProgress = primaryRawProgress - switcher.progress
                state.switcher?.crossBaseProgress = crossRawProgress - switcher.crossProgress
            }
            let baseProgress = state.switcher?.baseProgress ?? switcher.baseProgress
            let crossBase = state.switcher?.crossBaseProgress ?? switcher.crossBaseProgress
            let progress = primaryRawProgress - baseProgress
            state.switcher?.progress = progress
            state.switcher?.crossProgress = crossRawProgress - crossBase

            let steps = steps(for: progress * step)
            if steps != switcher.lastSteps {
                state.switcher?.lastSteps = steps
                return [.switcherMoved(steps: steps)]
            }
            return []
        }

        // Only the window switcher starts before release; ordinary actions are discrete.
        guard !state.actionConsumed, let direction = state.lockedDirection else { return [] }
        let region = state.sessionRegion
        let evidence = operationEvidence(state: state, timestamp: frame.timestamp)
        let options = matchingSingleOperations(state: state, evidence: evidence)
        // Apply region/subset precedence across all actions before allowing a preview.
        guard pendingTaps[frame.deviceID] == nil,
              let binding = GestureConflict.best(options, region: region),
              case .switcher = binding.action,
              let operation = binding.trigger.operations.first else { return [] }
        let axis: GestureAxis = Set(operation.directions) == Set([SwipeDirection.left, .right]) ? .horizontal : .vertical
        let raw = axis == .horizontal ? dxMm : dyMm
        let crossRaw = axis == .horizontal ? dyMm : dxMm
        let step = Double(rules.stepMillimeters)
        let base = step > 0 ? raw / step : 0
        let crossBase = step > 0 ? crossRaw / step : 0
        state.sessionContactIDs = Set(active.map(\.id))
        state.switcher = SwitcherState(
            axis: axis,
            bindingID: binding.id,
            openedAt: frame.timestamp,
            lastSteps: 0,
            progress: 0,
            baseProgress: base,
            crossProgress: 0,
            crossBaseProgress: crossBase
        )
        state.actionConsumed = true
        return [.switcherOpened(axis: axis), .switcherMoved(steps: 0)]
    }

    private static func qualifierKey(_ operation: GestureOperation) -> String {
        "\(operation.press.rawValue)/\(operation.systemPress.rawValue)"
    }

    private func updateOperationEvidence(state: inout DeviceState, timestamp: Double, touching: [TouchContact]) {
        guard state.phase == .candidate || state.phase == .session else { return }
        for (key, since) in state.qualifyingSince where timestamp - since >= rules.holdSeconds { state.longReady.insert(key) }
        state.maxTravel = max(state.maxTravel, maxTravelMM(touching: touching, state: state))
        let moving = state.maxTravel >= rules.tapMaxTravelMillimeters
        if moving && !state.movementStarted {
            state.movementStarted = true
            state.longBeforeMovement = state.longReady
        }
        if !moving && !touching.isEmpty {
            let pressure = rules.pressureStage(peakPressure(touching))
            // 短/长都要计时：短绑定靠「还没按满」成立，所以它同样需要知道力度维持了多久。
            for operation in bindings.flatMap({ $0.trigger.operations }) {
                let key = Self.qualifierKey(operation)
                if ActionMatcher.pressMatches(operation.press, stage: pressure)
                    && ActionMatcher.systemPressMatches(operation.systemPress, stage: state.currentSystemPressStage) {
                    if state.qualifyingSince[key] == nil { state.qualifyingSince[key] = timestamp }
                    if timestamp - state.qualifyingSince[key]! >= rules.holdSeconds { state.longReady.insert(key) }
                } else { state.qualifyingSince.removeValue(forKey: key) }
            }
        }
        if state.lockedDirection == nil, !touching.isEmpty {
            let delta = meanDisplacement(of: touching, state: state)
            let dx = Double(delta.x) * rules.trackpadWidthMillimeters
            let dy = Double(delta.y) * rules.trackpadHeightMillimeters
            if hypot(dx, dy) >= rules.swipeMillimeters { state.lockedDirection = .from(dx: dx, dy: dy) }
        }
    }

    private func matches(_ operation: GestureOperation, evidence: OperationEvidence) -> Bool {
        guard ActionMatcher.pressMatches(operation.press, stage: evidence.pressStage),
              ActionMatcher.systemPressMatches(operation.systemPress, stage: evidence.systemStage) else { return false }
        let key = Self.qualifierKey(operation)
        if operation.swipe {
            guard let direction = evidence.direction, operation.directions.contains(direction) else { return false }
            return !operation.long || evidence.longBeforeMovement.contains(key)
        }
        guard evidence.travel < rules.tapMaxTravelMillimeters else { return false }
        // 短/长互为补集，共用同一个「力度档位已维持多久」的时钟：按满算长，没按满算短。
        // 用两个独立阈值判短/长会在中间留出谁都不匹配的真空，真实重触会掉进去。
        return operation.long == evidence.longReady.contains(key)
    }

    private func operationEvidence(state: DeviceState, timestamp: Double) -> OperationEvidence {
        OperationEvidence(pressStage: rules.pressureStage(state.peakPressure), systemStage: state.peakSystemPressStage,
            duration: timestamp - state.candidateStart, travel: state.maxTravel, direction: state.lockedDirection,
            longReady: state.longReady, longBeforeMovement: state.longBeforeMovement)
    }

    private func matchingSingleOperations(state: DeviceState, evidence: OperationEvidence) -> [GestureBinding] {
        state.candidates.filter { binding in
            binding.trigger.operations.count == 1
                && ActionMatcher.regionMatches(binding.trigger.region, observed: state.sessionRegion)
                && matches(binding.trigger.operations[0], evidence: evidence)
        }
    }

    private func finishSession(frame: TouchFrame, state: inout DeviceState) -> [GestureEvent] {
        let evidence = operationEvidence(state: state, timestamp: frame.timestamp)
        let events: [GestureEvent]
        if let commit = commitEvent(for: state, timestamp: frame.timestamp) {
            // Pressure can become more specific after preview begins. Recheck before activating any window.
            let chosen = GestureConflict.best(matchingSingleOperations(state: state, evidence: evidence), region: state.sessionRegion)
            if let chosen, case .switcher = chosen.action { events = [commit] }
            else if let chosen { events = [.switcherCancelled, .recognized(bindingID: chosen.id)] }
            else { events = [.switcherCancelled] }
        } else if !state.actionConsumed {
            events = recordOperation(evidence, deviceID: frame.deviceID, fingers: state.expectedFingers,
                                     region: state.sessionRegion, timestamp: frame.timestamp)
        } else { events = [] }
        state = DeviceState()
        return events
    }

    private func recordOperation(_ evidence: OperationEvidence, deviceID: Int32, fingers: Int,
                                 region: String, timestamp: Double, retry: Bool = true) -> [GestureEvent] {
        var events: [GestureEvent] = []
        if let previous = pendingTaps[deviceID], previous.fingers != fingers {
            events += finishPending(deviceID: deviceID)
        }
        let previous = pendingTaps[deviceID]
        let originRegion = previous?.region ?? region
        let observed = (previous?.operations ?? []) + [evidence]
        let candidates = bindings.filter { binding in
            let trigger = binding.trigger
            guard trigger.fingers == fingers, ActionMatcher.regionMatches(trigger.region, observed: originRegion),
                  trigger.operations.count >= observed.count else { return false }
            return zip(trigger.operations, observed).allSatisfy { matches($0, evidence: $1) }
        }
        guard !candidates.isEmpty else {
            events += finishPending(deviceID: deviceID)
            if previous != nil && retry {
                events += recordOperation(evidence, deviceID: deviceID, fingers: fingers, region: region,
                                          timestamp: timestamp, retry: false)
            }
            return events
        }
        let complete = candidates.filter { $0.trigger.operations.count == observed.count }
        let chosen = GestureConflict.best(complete, region: originRegion)
        if candidates.contains(where: { $0.trigger.operations.count > observed.count }) {
            pendingTaps[deviceID] = PendingSequence(fingers: fingers, region: originRegion, operations: observed,
                deadline: timestamp + rules.multiTapSeconds, completed: chosen ?? previous?.completed)
            pendingTapGeneration += 1
        } else {
            pendingTaps.removeValue(forKey: deviceID)
            pendingTapGeneration += 1
            if let chosen { events.append(.recognized(bindingID: chosen.id)) }
        }
        return events
    }

    private func finishPending(deviceID: Int32) -> [GestureEvent] {
        guard let pending = pendingTaps.removeValue(forKey: deviceID) else { return [] }
        pendingTapGeneration += 1
        return pending.completed.map { [.recognized(bindingID: $0.id)] } ?? []
    }

    private func commitEvent(for state: DeviceState, timestamp: Double) -> GestureEvent? {
        guard let switcher = state.switcher else { return nil }
        let quickFlick = timestamp - switcher.openedAt <= rules.quickFlickWindow && abs(switcher.lastSteps) >= 1
        return .switcherCommitted(steps: switcher.lastSteps, quickFlick: quickFlick)
    }

    // MARK: - 手指过滤与几何

    private func track(_ touching: [TouchContact], in state: inout DeviceState) {
        for contact in touching {
            let point = Point(x: contact.x, y: contact.y)
            if state.firstSeen[contact.id] == nil {
                state.firstSeen[contact.id] = point
            }
            state.lastSeen[contact.id] = point
        }
    }

    private func hasMovingExtraContacts(
        touching: [TouchContact],
        expected: Int,
        state: DeviceState
    ) -> Bool {
        guard touching.count > expected else { return false }
        let ranked = touching
            .map { (contact: $0, travel: travelMM(contact: $0, state: state)) }
            .sorted { $0.travel > $1.travel }
        guard let maxTravel = ranked.first?.travel, maxTravel > 0 else { return false }
        return ranked.dropFirst(expected).contains {
            $0.travel >= maxTravel * rules.trackpad.thresholds.palmTravelRatio
        }
    }

    private func activeContacts(
        touching: [TouchContact],
        expected: Int,
        state: DeviceState
    ) -> [TouchContact]? {
        if touching.count == expected { return touching }
        guard touching.count > expected else { return nil }
        let travel = touching.map { contact in
            (contact: contact, travel: travelMM(contact: contact, state: state))
        }
        return travel
            .sorted { lhs, rhs in
                if lhs.travel == rhs.travel { return lhs.contact.id < rhs.contact.id }
                return lhs.travel > rhs.travel
            }
            .prefix(expected)
            .map(\.contact)
    }

    private func meanDisplacement(of contacts: [TouchContact], state: DeviceState) -> Point {
        guard !contacts.isEmpty else { return Point(x: 0, y: 0) }
        var sumX: Float = 0
        var sumY: Float = 0
        for contact in contacts {
            let origin = state.firstSeen[contact.id] ?? Point(x: contact.x, y: contact.y)
            sumX += contact.x - origin.x
            sumY += contact.y - origin.y
        }
        let count = Float(contacts.count)
        return Point(x: sumX / count, y: sumY / count)
    }

    private func travelMM(contact: TouchContact, state: DeviceState) -> Double {
        guard let origin = state.firstSeen[contact.id] else { return 0 }
        let dx = Double(contact.x - origin.x) * rules.trackpadWidthMillimeters
        let dy = Double(contact.y - origin.y) * rules.trackpadHeightMillimeters
        return (dx * dx + dy * dy).squareRoot()
    }

    private func maxTravelMM(touching: [TouchContact], state: DeviceState) -> Double {
        touching.map { travelMM(contact: $0, state: state) }.max() ?? 0
    }

    private func sessionMaxTravelMM(state: DeviceState) -> Double {
        var maximum: Double = 0
        for (id, origin) in state.firstSeen {
            guard let last = state.lastSeen[id] else { continue }
            let dx = Double(last.x - origin.x) * rules.trackpadWidthMillimeters
            let dy = Double(last.y - origin.y) * rules.trackpadHeightMillimeters
            maximum = max(maximum, (dx * dx + dy * dy).squareRoot())
        }
        return maximum
    }

    private func xSpread(_ contacts: [TouchContact]) -> Float {
        guard let minimum = contacts.map(\.x).min(),
              let maximum = contacts.map(\.x).max() else { return 0 }
        return maximum - minimum
    }

    private func centroid(_ contacts: [TouchContact]) -> Point {
        guard !contacts.isEmpty else { return Point(x: 0, y: 0) }
        let count = Float(contacts.count)
        let sumX = contacts.reduce(Float(0)) { $0 + $1.x }
        let sumY = contacts.reduce(Float(0)) { $0 + $1.y }
        return Point(x: sumX / count, y: sumY / count)
    }

    private func contactAngle(_ contacts: [TouchContact]) -> Double {
        let sorted = contacts.sorted { $0.id < $1.id }
        guard sorted.count >= 2 else { return 0 }
        return atan2(
            Double(sorted[1].y - sorted[0].y),
            Double(sorted[1].x - sorted[0].x)
        )
    }

    private func peakPressure(_ contacts: [TouchContact]) -> Float {
        contacts.map(\.pressure).max() ?? 0
    }

    /// 质心 → 配置区域 id；没命中返回空串（只有 region=any 的绑定能匹配）。
    private func regionID(for contacts: [TouchContact], expected: Int) -> String {
        let selected = Array(contacts.prefix(expected))
        guard !selected.isEmpty else { return "" }
        let center = centroid(selected)
        // 配置坐标原点左上、y 向下；MultitouchSupport 的归一化 y 向上。
        let x = Double(center.x)
        let yDown = 1 - Double(center.y)
        return rules.trackpad.region(atX: x, y: yDown)?.id ?? ""
    }

    private func isPinching(_ touching: [TouchContact], state: DeviceState) -> Bool {
        let spread = xSpread(touching)
        let spreadChange = abs(Double(spread - state.baselineSpread)) / Double(state.baselineSpread)
        guard spreadChange > 0.15 else { return false }

        let center = centroid(touching)
        let dx = Double(center.x - state.baselineCentroid.x) * rules.trackpadWidthMillimeters
        let dy = Double(center.y - state.baselineCentroid.y) * rules.trackpadHeightMillimeters
        return (dx * dx + dy * dy).squareRoot() < rules.swipeMillimeters
    }

    private func steps(for millimeters: Double) -> Int {
        guard rules.stepMillimeters > 0 else { return 0 }
        return Int(millimeters / Double(rules.stepMillimeters))
    }
}