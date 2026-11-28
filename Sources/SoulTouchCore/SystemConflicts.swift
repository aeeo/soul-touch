import Foundation

// MARK: - 原始值

/// 系统偏好原始值。保留类型与取值，解释结果单独存放在 `SystemSettingItem.state`。
public struct PreferenceRaw: Codable, Equatable {
    public enum Kind: String, Codable, Equatable {
        case boolean
        case integer
        case text
    }

    public var kind: Kind
    public var bool: Bool?
    public var int: Int?
    public var text: String?

    public init(bool: Bool) {
        self.kind = .boolean
        self.bool = bool
    }

    public init(int: Int) {
        self.kind = .integer
        self.int = int
    }

    public init(text: String) {
        self.kind = .text
        self.text = text
    }

    /// 便于日志与面板展示的原始值文本。
    public var display: String {
        switch kind {
        case .boolean: return bool == true ? "true" : "false"
        case .integer: return String(int ?? 0)
        case .text: return "\"\(text ?? "")\""
        }
    }

    /// 只按值本身解释成布尔，不做键语义推断；不认识的类型返回 nil。
    public var boolValue: Bool? {
        switch kind {
        case .boolean: return bool
        case .integer:
            guard let int else { return nil }
            return int != 0
        case .text: return nil
        }
    }
}

/// 系统设置项的三种解释状态。`unknown` 不能被当成关闭。
public enum PreferenceState: String, Codable, Equatable {
    case on
    case off
    case unknown
}

// MARK: - 偏好域

public enum SystemPreferenceDomain {
    public static let builtInTrackpad = "com.apple.AppleMultitouchTrackpad"
    public static let bluetoothTrackpad = "com.apple.driver.AppleBluetoothMultitouch.trackpad"
    public static let dock = "com.apple.dock"

    public static let trackpadDomains = [builtInTrackpad, bluetoothTrackpad]
    public static let all = [builtInTrackpad, bluetoothTrackpad, dock]
}

public struct SystemDomainSnapshot: Codable, Equatable {
    public var domain: String
    /// 只包含白名单键，不落整份偏好域。
    public var values: [String: PreferenceRaw]
    public var error: String?

    public init(domain: String, values: [String: PreferenceRaw] = [:], error: String? = nil) {
        self.domain = domain
        self.values = values
        self.error = error
    }
}

/// ISO8601 时间戳；用字符串而不是 Date，保证 runtime.json 与 MCP 输出一致。
public enum SystemConflictClock {
    public static func timestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

public struct SystemPreferenceSnapshot: Codable, Equatable {
    public var generation: Int
    public var capturedAt: String
    /// false 表示这是一次失败/超时后保留的旧快照；只能用于展示，不能当作 fresh。
    public var fresh: Bool
    public var durationMilliseconds: Int
    public var domains: [String: SystemDomainSnapshot]
    public var notes: [String]

    public init(
        generation: Int,
        capturedAt: String = SystemConflictClock.timestamp(),
        fresh: Bool = true,
        durationMilliseconds: Int = 0,
        domains: [String: SystemDomainSnapshot] = [:],
        notes: [String] = []
    ) {
        self.generation = generation
        self.capturedAt = capturedAt
        self.fresh = fresh
        self.durationMilliseconds = durationMilliseconds
        self.domains = domains
        self.notes = notes
    }

    /// 还没有任何读取结果（初始或读取失败且没有旧快照）。
    public static func unavailable(generation: Int, note: String) -> SystemPreferenceSnapshot {
        SystemPreferenceSnapshot(
            generation: generation,
            fresh: false,
            domains: [:],
            notes: [note]
        )
    }

    /// 保留旧值用于展示，但明确标成过期。
    public func markedStale(note: String) -> SystemPreferenceSnapshot {
        var copy = self
        copy.fresh = false
        copy.notes.append(note)
        return copy
    }

    public func rawValue(key: String, domain: String) -> PreferenceRaw? {
        domains[domain]?.values[key]
    }

    public var domainErrors: [String: String] {
        var out: [String: String] = [:]
        for (name, domain) in domains {
            if let error = domain.error { out[name] = error }
        }
        return out
    }
}

// MARK: - 设置项

/// 一条系统设置项的读取 + 解释结果。原始值与解释结果分开保存。
public struct SystemSettingItem: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var key: String
    /// 适用的偏好域（设备来源未确认时两个触控板域并列）。
    public var domains: [String]
    /// 解释依据：设置入口与取值含义的来源。
    public var evidence: String
    public var state: PreferenceState
    /// 解释出的模式，例如「三指轻点」「在全屏应用之间轻扫」「调度中心」。
    public var mode: String?
    /// 状态映射是否经过当前系统版本验证；false 表示只有键名与取值形态的证据。
    public var verified: Bool
    public var rawValues: [String: PreferenceRaw]
    public var notes: [String]

    public init(
        id: String,
        name: String,
        key: String,
        domains: [String],
        evidence: String,
        state: PreferenceState,
        mode: String? = nil,
        verified: Bool,
        rawValues: [String: PreferenceRaw] = [:],
        notes: [String] = []
    ) {
        self.id = id
        self.name = name
        self.key = key
        self.domains = domains
        self.evidence = evidence
        self.state = state
        self.mode = mode
        self.verified = verified
        self.rawValues = rawValues
        self.notes = notes
    }

    public var stateText: String {
        switch state {
        case .on:
            guard let mode, mode != "开启" else { return "开启" }
            return "开启（\(mode)）"
        case .off: return "关闭"
        case .unknown: return "未确定"
        }
    }
}

// MARK: - 映射表

/// 取值解释方式。键的语义写在这里，不靠「非零就是同一种开启」。
enum SettingInterpretation {
    /// 布尔：true = on。
    case booleanFlag
    /// 反相布尔：false = on（例如 ForceSuppressed）。
    case invertedBooleanFlag
    /// 数字模式：0 = off；列出的值 = on 并带模式名；其他数字 = unknown。
    case numberMode([Int: String])
    /// 数字开关：0 = off；任何非零 = on，已知模式带名字。
    case numberSwitch([Int: String])
}

struct SystemGestureSettingRule {
    let id: String
    let name: String
    let key: String
    let domains: [String]
    /// 缺失键时是否有当前系统版本验证过的默认规则；有就给出，没有就 unknown。
    let missingDefault: DefaultExplanation?
    let interpretation: SettingInterpretation
    /// 状态映射是否已经验证；false 的解释最多只能支撑 `potential`。
    let verified: Bool
    let evidence: String

    struct DefaultExplanation {
        var state: PreferenceState
        var mode: String?
        var note: String
        var verified: Bool
    }
}

public enum SystemGestureSettings {
    /// 白名单：只读这些键，不把整个偏好域上传或落盘。
    static let rules: [SystemGestureSettingRule] = [
        SystemGestureSettingRule(
            id: "threeFingerDrag",
            name: "三指拖移",
            key: "TrackpadThreeFingerDrag",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "开启"]),
            verified: false,
            evidence: "辅助功能 → 指针控制 → 触控板选项；0 关闭，1 开启（取值语义待本机逐步验证）"
        ),
        SystemGestureSettingRule(
            id: "threeFingerTap",
            name: "查询与数据检测（三指轻点）",
            key: "TrackpadThreeFingerTapGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberMode([2: "用三指轻点"]),
            verified: false,
            evidence: "触控板 → 光标与点按；0 关闭，2 用三指轻点，其他值未验证"
        ),
        SystemGestureSettingRule(
            id: "threeFingerHorizontalSwipe",
            name: "三指左右轻扫",
            key: "TrackpadThreeFingerHorizSwipeGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "在页面间轻扫", 2: "在全屏应用之间轻扫"]),
            verified: false,
            evidence: "触控板 → 更多手势；0 关闭，1/2 为两种轻扫模式"
        ),
        SystemGestureSettingRule(
            id: "threeFingerVerticalSwipe",
            name: "三指上下轻扫",
            key: "TrackpadThreeFingerVertSwipeGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "调度中心或 App Exposé", 2: "调度中心或 App Exposé"]),
            verified: false,
            evidence: "触控板 → 更多手势；0 关闭，非零表示三指上下轻扫参与系统手势"
        ),
        SystemGestureSettingRule(
            id: "fourFingerHorizontalSwipe",
            name: "四指左右轻扫",
            key: "TrackpadFourFingerHorizSwipeGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "在页面间轻扫", 2: "在全屏应用之间轻扫"]),
            verified: false,
            evidence: "触控板 → 更多手势；0 关闭，1/2 为两种轻扫模式"
        ),
        SystemGestureSettingRule(
            id: "fourFingerVerticalSwipe",
            name: "四指上下轻扫",
            key: "TrackpadFourFingerVertSwipeGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "调度中心或 App Exposé", 2: "调度中心或 App Exposé"]),
            verified: false,
            evidence: "触控板 → 更多手势；0 关闭，非零表示四指上下轻扫参与系统手势"
        ),
        SystemGestureSettingRule(
            id: "twoFingerSmartZoom",
            name: "智能缩放（双指轻点两下）",
            key: "TrackpadTwoFingerDoubleTapGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "开启"]),
            verified: false,
            evidence: "触控板 → 滚动与缩放；0 关闭，1 开启"
        ),
        SystemGestureSettingRule(
            id: "twoFingerRightEdgeSwipe",
            name: "通知中心（双指从右边缘轻扫）",
            key: "TrackpadTwoFingerFromRightEdgeSwipeGesture",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([2: "通知中心"]),
            verified: false,
            evidence: "触控板 → 更多手势；0 关闭，非零为通知中心模式"
        ),
        SystemGestureSettingRule(
            id: "secondaryClick",
            name: "辅助点按",
            key: "TrackpadRightClick",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberSwitch([1: "用双指轻点", 2: "用双指点按"]),
            verified: false,
            evidence: "触控板 → 光标与点按；0 关闭，1/2 为两种辅助点按方式"
        ),
        SystemGestureSettingRule(
            id: "cornerClick",
            name: "角落辅助点按",
            key: "TrackpadCornerSecondaryClick",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .numberMode([1: "左下角", 2: "右下角"]),
            verified: false,
            evidence: "触控板 → 光标与点按；0 关闭，1 左下角，2 右下角"
        ),
        SystemGestureSettingRule(
            id: "forceClick",
            name: "用力点按与触感反馈",
            key: "ForceSuppressed",
            domains: SystemPreferenceDomain.trackpadDomains,
            missingDefault: nil,
            interpretation: .invertedBooleanFlag,
            verified: false,
            evidence: "ForceSuppressed 为 false 时用力点按开启；键名方向与直觉相反"
        ),
        SystemGestureSettingRule(
            id: "dockMissionControl",
            name: "调度中心手势",
            key: "showMissionControlGestureEnabled",
            domains: [SystemPreferenceDomain.dock],
            missingDefault: SystemGestureSettingRule.DefaultExplanation(
                state: .on,
                mode: "默认开启",
                note: "com.apple.dock 未写入该键；按系统默认开启解释，尚未在本机逐步验证",
                verified: false
            ),
            interpretation: .booleanFlag,
            verified: false,
            evidence: "系统设置 → 触控板 → 更多手势 → 调度中心"
        ),
        SystemGestureSettingRule(
            id: "dockAppExpose",
            name: "App Exposé 手势",
            key: "showAppExposeGestureEnabled",
            domains: [SystemPreferenceDomain.dock],
            missingDefault: SystemGestureSettingRule.DefaultExplanation(
                state: .on,
                mode: "默认开启",
                note: "com.apple.dock 未写入该键；按系统默认开启解释，尚未在本机逐步验证",
                verified: false
            ),
            interpretation: .booleanFlag,
            verified: false,
            evidence: "系统设置 → 触控板 → 更多手势 → App Exposé"
        ),
        SystemGestureSettingRule(
            id: "dockShowDesktop",
            name: "显示桌面手势",
            key: "showDesktopGestureEnabled",
            domains: [SystemPreferenceDomain.dock],
            missingDefault: SystemGestureSettingRule.DefaultExplanation(
                state: .on,
                mode: "默认开启",
                note: "com.apple.dock 未写入该键；按系统默认开启解释，尚未在本机逐步验证",
                verified: false
            ),
            interpretation: .booleanFlag,
            verified: false,
            evidence: "系统设置 → 触控板 → 更多手势 → 显示桌面"
        ),
        SystemGestureSettingRule(
            id: "dockLaunchpad",
            name: "启动台手势",
            key: "showLaunchpadGestureEnabled",
            domains: [SystemPreferenceDomain.dock],
            missingDefault: SystemGestureSettingRule.DefaultExplanation(
                state: .on,
                mode: "默认开启",
                note: "com.apple.dock 未写入该键；按系统默认开启解释，尚未在本机逐步验证",
                verified: false
            ),
            interpretation: .booleanFlag,
            verified: false,
            evidence: "系统设置 → 触控板 → 更多手势 → 启动台"
        ),
    ]

    /// 只保留白名单键的读取结果；不接受域里的其他键。
    public static var whitelistedKeys: [String: [String]] {
        var out: [String: [String]] = [:]
        for rule in rules {
            for domain in rule.domains {
                out[domain, default: []].append(rule.key)
            }
        }
        return out
    }

    public static func derive(from snapshot: SystemPreferenceSnapshot) -> [SystemSettingItem] {
        rules.map { item(for: $0, snapshot: snapshot) }
    }

    static func interpret(
        _ raw: PreferenceRaw?,
        rule: SystemGestureSettingRule
    ) -> (state: PreferenceState, mode: String?, note: String?) {
        guard let raw else {
            // 只有经过当前系统版本验证的默认规则才能解释缺失值；否则保持 unknown。
            if let fallback = rule.missingDefault, fallback.verified {
                return (fallback.state, fallback.mode, fallback.note)
            }
            if let fallback = rule.missingDefault {
                return (.unknown, nil, "\(fallback.note)；默认规则未验证，按 unknown 处理")
            }
            return (.unknown, nil, "键缺失，且没有经过验证的默认值规则")
        }

        switch rule.interpretation {
        case .booleanFlag:
            switch raw.kind {
            case .boolean:
                guard let value = raw.bool else { return (.unknown, nil, "布尔值缺失") }
                return (value ? .on : .off, value ? "开启" : nil, nil)
            case .integer:
                guard let value = raw.int else { return (.unknown, nil, "整数值缺失") }
                if value == 0 { return (.off, nil, nil) }
                if value == 1 { return (.on, "开启", nil) }
                return (.unknown, nil, "值 \(value) 不是布尔或 0/1")
            case .text:
                return (.unknown, nil, "值是字符串，无法按布尔开关解释")
            }

        case .invertedBooleanFlag:
            switch raw.kind {
            case .boolean:
                guard let value = raw.bool else { return (.unknown, nil, "布尔值缺失") }
                return (value ? .off : .on, value ? nil : "开启", nil)
            case .integer:
                guard let value = raw.int else { return (.unknown, nil, "整数值缺失") }
                if value == 1 { return (.off, nil, nil) }
                if value == 0 { return (.on, "开启", nil) }
                return (.unknown, nil, "值 \(value) 不是反相布尔或 0/1")
            case .text:
                return (.unknown, nil, "值是字符串，无法按反相布尔解释")
            }

        case .numberMode(let modes):
            guard let value = numericValue(raw) else {
                return (.unknown, nil, "值类型不受支持：\(raw.display)")
            }
            if value == 0 { return (.off, nil, nil) }
            if let mode = modes[value] { return (.on, mode, nil) }
            return (.unknown, nil, "值 \(value) 的含义未在当前系统验证")

        case .numberSwitch(let modes):
            guard let value = numericValue(raw) else {
                return (.unknown, nil, "值类型不受支持：\(raw.display)")
            }
            if value == 0 { return (.off, nil, nil) }
            return (.on, modes[value] ?? "开启（值 \(value)）", nil)
        }
    }

    private static func numericValue(_ raw: PreferenceRaw) -> Int? {
        switch raw.kind {
        case .boolean: return raw.bool == true ? 1 : 0
        case .integer: return raw.int
        case .text: return nil
        }
    }

    private static func item(
        for rule: SystemGestureSettingRule,
        snapshot: SystemPreferenceSnapshot
    ) -> SystemSettingItem {
        var rawValues: [String: PreferenceRaw] = [:]
        var notes: [String] = []
        var contributions: [(domain: String, state: PreferenceState, mode: String?, note: String?)] = []

        for domain in rule.domains {
            if let domainError = snapshot.domains[domain]?.error {
                notes.append("\(domain) 读取失败：\(domainError)")
                contributions.append((domain, .unknown, nil, domainError))
                continue
            }
            guard let raw = snapshot.domains[domain]?.values[rule.key] else {
                if snapshot.domains[domain] == nil {
                    notes.append("\(domain) 没有读取结果")
                    contributions.append((domain, .unknown, nil, "没有读取结果"))
                }
                continue
            }
            rawValues[domain] = raw
            let interpreted = interpret(raw, rule: rule)
            contributions.append((domain, interpreted.state, interpreted.mode, interpreted.note))
            if let note = interpreted.note { notes.append("\(domain)：\(note)") }
        }

        if contributions.isEmpty {
            // 两个域都没有显式值：只有验证过的默认规则才能解释缺失。
            if let fallback = rule.missingDefault, fallback.verified {
                notes.append(fallback.note)
                return SystemSettingItem(
                    id: rule.id,
                    name: rule.name,
                    key: rule.key,
                    domains: rule.domains,
                    evidence: rule.evidence,
                    state: fallback.state,
                    mode: fallback.mode,
                    verified: fallback.verified,
                    rawValues: rawValues,
                    notes: notes
                )
            }
            if let fallback = rule.missingDefault {
                notes.append("\(fallback.note)；默认规则未验证，按 unknown 处理")
            }
            if snapshot.domains.isEmpty {
                notes.append("尚未读取系统偏好")
            } else {
                notes.append("所有适用偏好域都没有该键，且没有验证过的默认值规则")
            }
            return SystemSettingItem(
                id: rule.id,
                name: rule.name,
                key: rule.key,
                domains: rule.domains,
                evidence: rule.evidence,
                state: .unknown,
                mode: nil,
                verified: false,
                rawValues: rawValues,
                notes: notes
            )
        }

        let states = contributions.map(\.state)
        if states.contains(.on) {
            let on = contributions.filter { $0.state == .on }
            if on.count > 1, Set(on.map { $0.mode ?? "" }).count > 1 {
                notes.append("两个偏好域取值不同，按保守并集取开启")
            }
            return SystemSettingItem(
                id: rule.id,
                name: rule.name,
                key: rule.key,
                domains: rule.domains,
                evidence: rule.evidence,
                state: .on,
                mode: on.compactMap(\.mode).first,
                verified: rule.verified,
                rawValues: rawValues,
                notes: notes
            )
        }
        if states.contains(.unknown) {
            return SystemSettingItem(
                id: rule.id,
                name: rule.name,
                key: rule.key,
                domains: rule.domains,
                evidence: rule.evidence,
                state: .unknown,
                mode: nil,
                verified: false,
                rawValues: rawValues,
                notes: notes
            )
        }
        return SystemSettingItem(
            id: rule.id,
            name: rule.name,
            key: rule.key,
            domains: rule.domains,
            evidence: rule.evidence,
            state: .off,
            mode: nil,
            verified: rule.verified,
            rawValues: rawValues,
            notes: notes
        )
    }
}

// MARK: - 绑定评估

public enum SystemConflictVerdict: String, Codable, Equatable {
    /// 已验证映射显示动作重叠。
    case conflict
    /// 有已知交叉识别风险但无法精确证明。
    case potential
    /// 相关配置无法确定。
    case unknown
    /// 当前覆盖规则没发现冲突；不等于系统保证安全。
    case noKnownConflict

    public var severity: Int {
        switch self {
        case .conflict: return 3
        case .potential: return 2
        case .unknown: return 1
        case .noKnownConflict: return 0
        }
    }

    public var label: String {
        switch self {
        case .conflict: return "冲突"
        case .potential: return "潜在竞争"
        case .unknown: return "未确定"
        case .noKnownConflict: return "未发现已知冲突"
        }
    }
}

public struct SystemConflictAssessment: Codable, Equatable {
    public var bindingId: String
    /// 用户配置里的启用意图；冲突阻断不改写它。
    public var configuredEnabled: Bool
    /// 结合策略后的实际可执行状态。
    public var effectiveEnabled: Bool
    public var verdict: SystemConflictVerdict
    public var settingIds: [String]
    public var reasons: [String]
    /// 当前规则没有覆盖到的手势族；随结论一起展示，避免被当成安全。
    public var coverageNotes: [String]
    public var blocked: Bool

    public init(
        bindingId: String,
        configuredEnabled: Bool,
        effectiveEnabled: Bool,
        verdict: SystemConflictVerdict,
        settingIds: [String],
        reasons: [String],
        coverageNotes: [String] = [],
        blocked: Bool
    ) {
        self.bindingId = bindingId
        self.configuredEnabled = configuredEnabled
        self.effectiveEnabled = effectiveEnabled
        self.verdict = verdict
        self.settingIds = settingIds
        self.reasons = reasons
        self.coverageNotes = coverageNotes
        self.blocked = blocked
    }
}

public struct SystemConflictReport: Codable, Equatable {
    public var policy: SystemConflictPolicy
    public var snapshotGeneration: Int
    public var capturedAt: String
    public var evaluatedAt: String
    /// false 表示用的是旧快照；旧结果不能当作 fresh 放行。
    public var fresh: Bool
    public var deviceScope: String
    public var deviceScopeNote: String
    public var settings: [SystemSettingItem]
    public var assessments: [SystemConflictAssessment]
    public var blockedBindingIds: [String]
    public var riskCoverage: [String]
    public var domainErrors: [String: String]
    public var snapshotNotes: [String]

    public init(
        policy: SystemConflictPolicy,
        snapshotGeneration: Int,
        capturedAt: String,
        evaluatedAt: String,
        fresh: Bool,
        deviceScope: String,
        deviceScopeNote: String,
        settings: [SystemSettingItem],
        assessments: [SystemConflictAssessment],
        blockedBindingIds: [String],
        riskCoverage: [String],
        domainErrors: [String: String],
        snapshotNotes: [String]
    ) {
        self.policy = policy
        self.snapshotGeneration = snapshotGeneration
        self.capturedAt = capturedAt
        self.evaluatedAt = evaluatedAt
        self.fresh = fresh
        self.deviceScope = deviceScope
        self.deviceScopeNote = deviceScopeNote
        self.settings = settings
        self.assessments = assessments
        self.blockedBindingIds = blockedBindingIds
        self.riskCoverage = riskCoverage
        self.domainErrors = domainErrors
        self.snapshotNotes = snapshotNotes
    }

    public func assessment(for bindingId: String) -> SystemConflictAssessment? {
        assessments.first { $0.bindingId == bindingId }
    }

    public var isBlocked: Set<String> { Set(blockedBindingIds) }

    /// 只保留可执行的绑定，供识别器使用。
    public func effectiveBindings(_ bindings: [GestureBinding]) -> [GestureBinding] {
        let blocked = isBlocked
        return bindings.filter { !blocked.contains($0.id) }
    }
}

public enum SystemConflictEvaluator {
    public static let deviceScopeNote =
        "设备来源未确认：没有用新的私有 API 区分内置与蓝牙触控板，按两个偏好域的保守并集判断潜在竞争"

    /// 绑定依赖的系统设置项。`gates` 为额外前置开关（例如调度中心手势总开关）。
    struct SettingRef: Equatable {
        let settingId: String
        let gates: [String]
        let reason: String
    }

    public static func report(
        config: SoulTouchConfig,
        snapshot: SystemPreferenceSnapshot,
        policy: SystemConflictPolicy? = nil,
        now: Date = Date()
    ) -> SystemConflictReport {
        report(
            bindings: config.gestures,
            policy: policy ?? config.engine.systemConflictPolicy,
            snapshot: snapshot,
            now: now
        )
    }

    public static func report(
        bindings: [GestureBinding],
        policy: SystemConflictPolicy,
        snapshot: SystemPreferenceSnapshot,
        now: Date = Date()
    ) -> SystemConflictReport {
        let settings = SystemGestureSettings.derive(from: snapshot)
        var lookup: [String: SystemSettingItem] = [:]
        for item in settings { lookup[item.id] = item }

        var assessments: [SystemConflictAssessment] = []
        var blocked: [String] = []
        var coverage = baseCoverage(bindings: bindings)

        for binding in bindings {
            let assessment = assess(
                binding,
                policy: policy,
                lookup: lookup,
                fresh: snapshot.fresh
            )
            assessments.append(assessment)
            if assessment.blocked { blocked.append(binding.id) }
            if binding.enabled {
                for note in unmappedFamilies(binding.trigger) where !coverage.contains(note) {
                    coverage.append(note)
                }
            }
        }

        return SystemConflictReport(
            policy: policy,
            snapshotGeneration: snapshot.generation,
            capturedAt: snapshot.capturedAt,
            evaluatedAt: SystemConflictClock.timestamp(now),
            fresh: snapshot.fresh,
            deviceScope: "unknown",
            deviceScopeNote: deviceScopeNote,
            settings: settings,
            assessments: assessments,
            blockedBindingIds: blocked,
            riskCoverage: coverage,
            domainErrors: snapshot.domainErrors,
            snapshotNotes: snapshot.notes
        )
    }

    static func assess(
        _ binding: GestureBinding,
        policy: SystemConflictPolicy,
        lookup: [String: SystemSettingItem],
        fresh: Bool
    ) -> SystemConflictAssessment {
        let coverage = unmappedFamilies(binding.trigger)
        guard binding.enabled else {
            return SystemConflictAssessment(
                bindingId: binding.id,
                configuredEnabled: false,
                effectiveEnabled: false,
                verdict: .noKnownConflict,
                settingIds: [],
                reasons: ["已停用，不参与执行"],
                coverageNotes: coverage,
                blocked: false
            )
        }

        let refs = relevance(for: binding.trigger)
        var settingIds: [String] = []
        var reasons: [String] = []
        var worst: SystemConflictVerdict = .noKnownConflict

        for ref in refs {
            guard let item = lookup[ref.settingId] else { continue }
            if !settingIds.contains(item.id) { settingIds.append(item.id) }

            var gateUnknown: String?
            var gateOff: String?
            for gate in ref.gates {
                guard let gateItem = lookup[gate] else { continue }
                if !settingIds.contains(gateItem.id) { settingIds.append(gateItem.id) }
                switch gateItem.state {
                case .off: gateOff = gateItem.name
                case .unknown: gateUnknown = gateItem.name
                case .on: break
                }
            }

            if let gateOff {
                reasons.append("系统「\(gateOff)」已关闭，\(ref.reason)")
                continue
            }
            if let gateUnknown {
                worst = worse(worst, .unknown)
                reasons.append("无法确定系统「\(gateUnknown)」的状态；\(ref.reason)")
                continue
            }

            switch item.state {
            case .off:
                continue
            case .unknown:
                worst = worse(worst, .unknown)
                let detail = item.notes.first.map { "（\($0)）" } ?? ""
                reasons.append("无法确定系统「\(item.name)」的状态\(detail)；\(ref.reason)")
            case .on:
                let verdict: SystemConflictVerdict = item.verified ? .conflict : .potential
                worst = worse(worst, verdict)
                let mode = item.mode.map { "，模式：\($0)" } ?? ""
                if item.verified {
                    reasons.append("系统「\(item.name)」已开启\(mode)；\(ref.reason)")
                } else {
                    reasons.append("系统「\(item.name)」显示开启\(mode)，但取值含义尚未在当前系统验证；\(ref.reason)")
                }
            }
        }

        // 相关设置项一条都没读到：按 unknown 处理，不当作安全。
        if !refs.isEmpty && settingIds.isEmpty {
            worst = worse(worst, .unknown)
            reasons.append("相关系统设置项没有读取结果")
        }
        // 快照过期（读取失败或超时）：旧值不能当作 fresh 放行任何绑定。
        if !fresh {
            worst = worse(worst, .unknown)
            reasons.append("系统手势快照已过期（读取失败或超时），结论按 unknown 处理；显示的是上一次成功读取的值")
        }

        let blocked = policy == .systemFirst && worst.severity > 0
        if blocked {
            reasons.append("按 systemConflictPolicy=systemFirst 暂缓本绑定；可在设置里选择 warnOnly 继续尝试")
        }
        if reasons.isEmpty {
            reasons.append("当前覆盖规则没有发现已知冲突，不代表系统保证安全")
        }

        return SystemConflictAssessment(
            bindingId: binding.id,
            configuredEnabled: true,
            effectiveEnabled: !blocked,
            verdict: worst,
            settingIds: settingIds,
            reasons: reasons,
            coverageNotes: coverage,
            blocked: blocked
        )
    }

    private static func worse(
        _ a: SystemConflictVerdict,
        _ b: SystemConflictVerdict
    ) -> SystemConflictVerdict {
        a.severity >= b.severity ? a : b
    }

    static func relevance(for trigger: GestureTrigger) -> [SettingRef] {
        var refs: [SettingRef] = []
        func add(_ id: String, gates: [String] = [], reason: String) {
            let ref = SettingRef(settingId: id, gates: gates, reason: reason)
            if !refs.contains(ref) { refs.append(ref) }
        }

        let fingers = trigger.fingers
        let operations = trigger.operations
        guard !operations.isEmpty else { return refs }

        for operation in operations {
            if operation.systemPress != .any {
                add("forceClick", reason: "本操作要求系统按压阶段，可能与用力点按同时识别")
            }

            switch fingers {
            case 3:
                add("threeFingerDrag", reason: "系统三指拖移会接管三指接触，本绑定只在系统未开启拖移时才不重叠")
                if operation.swipe {
                    if hasHorizontal(operation.directions) {
                        add("threeFingerHorizontalSwipe", reason: "三指横向滑动会与系统三指左右轻扫同时识别")
                    }
                    if hasVertical(operation.directions) {
                        if operation.directions.contains(.up) {
                            add("threeFingerVerticalSwipe", gates: ["dockMissionControl"],
                                reason: "三指上滑会与系统调度中心手势同时识别")
                        }
                        if operation.directions.contains(.down) {
                            add("threeFingerVerticalSwipe", gates: ["dockAppExpose"],
                                reason: "三指下滑会与系统 App Exposé 手势同时识别")
                        }
                        if operation.directions.contains(where: { $0 == .upLeft || $0 == .upRight || $0 == .downLeft || $0 == .downRight }) {
                            add("threeFingerVerticalSwipe", reason: "斜向滑动包含纵向分量")
                        }
                    }
                } else {
                    add("threeFingerTap", reason: "三指轻点/长按会与系统查询与数据检测同时识别")
                }

            case 4:
                if operation.swipe {
                    if hasHorizontal(operation.directions) {
                        add("fourFingerHorizontalSwipe", reason: "四指横向滑动会与系统四指左右轻扫（切换桌面或全屏应用）同时识别")
                    }
                    if operation.directions.contains(.up) || operation.directions.contains(.upLeft) || operation.directions.contains(.upRight) {
                        add("fourFingerVerticalSwipe", gates: ["dockMissionControl"],
                            reason: "四指上滑会与系统调度中心手势同时识别")
                    }
                    if operation.directions.contains(.down) || operation.directions.contains(.downLeft) || operation.directions.contains(.downRight) {
                        add("fourFingerVerticalSwipe", gates: ["dockAppExpose"],
                            reason: "四指下滑会与系统 App Exposé 手势同时识别")
                    }
                }

            case 2:
                if operation.swipe {
                    if operation.directions.contains(.right) || operation.directions.contains(.upRight) || operation.directions.contains(.downRight) {
                        add("twoFingerRightEdgeSwipe", reason: "双指向右滑动会与系统通知中心轻扫同时识别")
                    }
                } else {
                    add("twoFingerSmartZoom", reason: "双指轻点两下会与系统智能缩放同时识别")
                    add("secondaryClick", reason: "双指轻点/长按会与系统辅助点按同时识别")
                }

            case 1:
                if !operation.swipe {
                    add("cornerClick", reason: "单指在角落点按会与系统角落辅助点按同时识别（区域不是无冲突证据）")
                }

            default:
                break
            }
        }

        return refs
    }

    private static func hasHorizontal(_ directions: [SwipeDirection]) -> Bool {
        directions.contains { $0 != .up && $0 != .down }
    }

    private static func hasVertical(_ directions: [SwipeDirection]) -> Bool {
        directions.contains { $0 != .left && $0 != .right }
    }

    /// 覆盖范围之外的手势族：必须显式说明，不能默认当成安全。
    static func unmappedFamilies(_ trigger: GestureTrigger) -> [String] {
        var notes: [String] = []
        if trigger.fingers >= 5 {
            notes.append("五指组合未覆盖：没有验证过的五指系统手势映射，结论只代表当前规则")
        }
        if trigger.fingers == 4, trigger.operations.contains(where: { !$0.swipe }) {
            notes.append("四指轻点/长按未覆盖：系统是否有同类动作尚未验证")
        }
        return notes
    }

    private static func baseCoverage(bindings: [GestureBinding]) -> [String] {
        var notes = [
            "已覆盖：三指（拖移、查询轻点、左右/上下轻扫）、四指轻扫、二指（智能缩放、通知中心、辅助点按）、单指角落点按、系统按压（用力点按）",
            "未覆盖：捏合与旋转动作（配置 v4 不提供）、三指以上非滑动组合、系统键盘/鼠标触发的同类动作",
            "`unknown` 只说明读取或映射不确定，不等于关闭；`noKnownConflict` 只说明当前规则没发现冲突，未覆盖的组合会单列在绑定上",
            "设备热插拔没有可靠的系统通知；依赖 App 回到前台、系统唤醒与手动「重新检测」",
        ]
        if bindings.contains(where: { $0.trigger.fingers >= 5 }) {
            notes.append("本次配置包含五指绑定，五指系统手势没有验证过的映射")
        }
        return notes
    }
}
extension SystemConflictReport {
    /// 供 CLI / MCP 对照的 JSON 字典。字段名与 `lib/conflicts.mjs` 保持一致。
    public func jsonObject() -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return object
    }
}
