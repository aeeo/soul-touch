import Foundation

// MARK: - 枚举

public enum SwitcherScope: String, Codable, CaseIterable, Equatable {
    case appFirst
    case space
    case appOnly
}

public enum SwitcherScrollMode: String, Codable, CaseIterable, Equatable {
    /// 卡片条滚动，选中卡固定在中心。
    case windows
    /// 高亮在静止的卡片组内移动。
    case selector
}

public enum SwitcherScreen: String, Codable, CaseIterable, Equatable {
    case pointer
    case main
}

/// 切换器在屏幕上的纵向位置。默认居中；顶部/底部会避让菜单栏与 Dock。
public enum SwitcherPosition: String, Codable, CaseIterable, Equatable {
    case top
    case center
    case bottom
}

/// 单张卡片的大/中/小档位。尺寸含标题行；卡片越小，同样屏幕能排下的行列越多。
public enum SwitcherCardSize: String, Codable, CaseIterable, Equatable {
    case small
    case medium
    case large
}

public enum GestureAxis: String, Codable, CaseIterable, Equatable {
    case horizontal
    case vertical
}

public enum SwipeDirection: String, Codable, CaseIterable, Equatable {
    case left
    case right
    case up
    case down
    case upLeft, upRight, downRight, downLeft

    public static let compass: [SwipeDirection] = [.left, .upLeft, .up, .upRight, .right, .downRight, .down, .downLeft]
    public var arrow: String {
        switch self {
        case .left: return "←"; case .upLeft: return "↖"; case .up: return "↑"; case .upRight: return "↗"
        case .right: return "→"; case .downRight: return "↘"; case .down: return "↓"; case .downLeft: return "↙"
        }
    }
    public static func from(dx: Double, dy: Double) -> SwipeDirection {
        let angle = atan2(dy, dx)
        let index = (Int(floor((angle + Double.pi / 8) / (Double.pi / 4))) + 8) % 8
        return [.right, .upRight, .up, .upLeft, .left, .downLeft, .down, .downRight][index]
    }
}

/// 压力档。取整段触摸里触点的最大压力，再按阈值归一化到三档。
public enum PressLevel: String, Codable, CaseIterable, Equatable {
    case any
    case light
    case hard
}

// MARK: - 手势形态

/// Swift 预设与画布预览使用的构造简写；配置只保存 operations。
/// 与手指数、区域、压力一起构成 `GestureTrigger`。
public enum GesturePattern: Equatable {
    case sequence([GestureOperation])
    case tap(count: Int)
    case hold
    case swipe(axis: GestureAxis?, direction: SwipeDirection?)

    /// 同一触发器的规范化字符串，用于重复检测与事件标签。
    public var canonicalKey: String {
        switch self {
        case .sequence(let operations): return operations.map(\.canonicalKey).joined(separator: ">")
        case .tap(let count):
            return "tap:\(count)"
        case .hold:
            return "hold"
        case .swipe(let axis, let direction):
            if let direction { return "swipe:\(direction.rawValue)" }
            if let axis { return "swipe:\(axis.rawValue)" }
            return "swipe:none"
        }
    }

    public var typeName: String {
        switch self {
        case .sequence: return "sequence"
        case .tap: return "tap"
        case .hold: return "hold"
        case .swipe: return "swipe"
        }
    }
}

// MARK: - 触发器

/// One physical contact: down through the last finger lifting. Empty directions means stationary.
public struct GestureOperation: Codable, Equatable {
    public var press: PressLevel
    public var systemPress: PressLevel
    public var long: Bool
    public var swipe: Bool
    public var directions: [SwipeDirection]

    public init(press: PressLevel = .any, systemPress: PressLevel = .any,
                long: Bool = false, swipe: Bool = false, directions: [SwipeDirection] = []) {
        self.press = press; self.systemPress = systemPress
        self.long = long; self.swipe = swipe; self.directions = directions
    }
    public init(from decoder: Decoder) throws {
        try requireFields(decoder, allowed: ["press", "systemPress", "long", "swipe", "directions"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        press = try values.decode(PressLevel.self, forKey: .press)
        systemPress = try values.decode(PressLevel.self, forKey: .systemPress)
        long = try values.decode(Bool.self, forKey: .long)
        swipe = try values.decode(Bool.self, forKey: .swipe)
        directions = try values.decode([SwipeDirection].self, forKey: .directions)
    }
    public var canonicalKey: String {
        "\(press.rawValue)/\(systemPress.rawValue)/\(long)/\(swipe)/" + directions.map(\.rawValue).sorted().joined(separator: ",")
    }
}

public struct GestureTrigger: Codable, Equatable {
    public var fingers: Int
    public var region: String
    public var operations: [GestureOperation]

    public init(fingers: Int, region: String = "any", operations: [GestureOperation]) {
        self.fingers = fingers; self.region = region; self.operations = operations
    }

    public init(from decoder: Decoder) throws {
        try requireFields(decoder, allowed: ["fingers", "region", "operations"])
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fingers = try values.decode(Int.self, forKey: .fingers)
        region = try values.decode(String.self, forKey: .region)
        operations = try values.decode([GestureOperation].self, forKey: .operations)
    }
    // Swift construction shorthand; the on-disk contract is operations only.
    public init(fingers: Int, region: String = "any", press: PressLevel = .any,
                systemPress: PressLevel = .any, pattern: GesturePattern) {
        self.init(fingers: fingers, region: region, operations: [])
        self.pattern = pattern
        self.press = press; self.systemPress = systemPress
    }
    public var press: PressLevel {
        get { operations.last?.press ?? .any }
        set { for index in operations.indices { operations[index].press = newValue } }
    }
    public var systemPress: PressLevel {
        get { operations.last?.systemPress ?? .any }
        set { for index in operations.indices { operations[index].systemPress = newValue } }
    }
    public var requiresSystemPress: Bool { operations.contains { $0.systemPress != .any } }
    public var pattern: GesturePattern {
        get {
            guard let last = operations.last else { return .sequence([]) }
            if operations.allSatisfy({ !$0.long && !$0.swipe && $0 == last }) { return .tap(count: operations.count) }
            if operations.count == 1 {
                if last.long && !last.swipe { return .hold }
                if last.swipe && !last.long {
                    if Set(last.directions) == Set([.left, .right]) { return .swipe(axis: .horizontal, direction: nil) }
                    if Set(last.directions) == Set([.up, .down]) { return .swipe(axis: .vertical, direction: nil) }
                    if last.directions.count == 1 { return .swipe(axis: nil, direction: last.directions[0]) }
                }
            }
            return .sequence(operations)
        }
        set {
            let old = operations.last ?? GestureOperation()
            switch newValue {
            case .sequence(let steps): operations = steps
            case .tap(let count): operations = Array(repeating: GestureOperation(press: old.press, systemPress: old.systemPress), count: max(0, count))
            case .hold: operations = [GestureOperation(press: old.press, systemPress: old.systemPress, long: true)]
            case .swipe(let axis, let direction):
                let directions: [SwipeDirection] = direction.map { [$0] } ?? (axis == .horizontal ? [.left, .right] : axis == .vertical ? [.up, .down] : [])
                operations = [GestureOperation(press: old.press, systemPress: old.systemPress, swipe: true, directions: directions)]
            }
        }
    }
    public var canonicalKey: String { "\(fingers)|\(region)|" + operations.map(\.canonicalKey).joined(separator: ">") }
    public var baseKey: String { "\(fingers)|\(region)" }
}

// MARK: - 触控板区域与阈值

public struct TrackpadRegion: Codable, Equatable {
    public var id: String
    public var name: String
    /// 归一化坐标，原点左上，y 向下。
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(id: String, name: String, x: Double, y: Double, width: Double, height: Double) {
        self.id = id
        self.name = name
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public func contains(x pointX: Double, y pointY: Double) -> Bool {
        pointX >= x && pointX <= x + width && pointY >= y && pointY <= y + height
    }

    public func overlaps(_ other: TrackpadRegion) -> Bool {
        let overlapWidth = min(x + width, other.x + other.width) - max(x, other.x)
        let overlapHeight = min(y + height, other.y + other.height) - max(y, other.y)
        return overlapWidth > 0.001 && overlapHeight > 0.001
    }
}

public struct TrackpadSize: Codable, Equatable {
    public var width: Double
    public var height: Double

    public init(width: Double = 157.0, height: Double = 97.0) {
        self.width = width
        self.height = height
    }
}

public struct TrackpadThresholds: Codable, Equatable {
    public var multiTapMs: Int
    /// 短/长按压的分界线：未按满算短操作，按满算长操作。
    public var holdMs: Int
    public var swipeMillimeters: Int
    public var dragMillimeters: Int
    public var pinchRatio: Double
    public var rotateDegrees: Int
    public var pressureLight: Double
    public var pressureHard: Double
    public var palmTravelRatio: Double
    /// 硬件原始压力的归一化上限；实测值因机型而异，默认 100。
    public var pressureRawMax: Int

    public init(
        multiTapMs: Int = 300,
        holdMs: Int = 500,
        swipeMillimeters: Int = 6,
        dragMillimeters: Int = 12,
        pinchRatio: Double = 0.18,
        rotateDegrees: Int = 18,
        pressureLight: Double = 0.35,
        pressureHard: Double = 0.75,
        palmTravelRatio: Double = 0.33,
        pressureRawMax: Int = 100
    ) {
        self.multiTapMs = multiTapMs
        self.holdMs = holdMs
        self.swipeMillimeters = swipeMillimeters
        self.dragMillimeters = dragMillimeters
        self.pinchRatio = pinchRatio
        self.rotateDegrees = rotateDegrees
        self.pressureLight = pressureLight
        self.pressureHard = pressureHard
        self.palmTravelRatio = palmTravelRatio
        self.pressureRawMax = pressureRawMax
    }

    private enum CodingKeys: String, CodingKey {
        case multiTapMs, holdMs, swipeMillimeters, dragMillimeters
        case pinchRatio, rotateDegrees, pressureLight, pressureHard
        case palmTravelRatio, pressureRawMax
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = TrackpadThresholds()
        multiTapMs = try container.decodeIfPresent(Int.self, forKey: .multiTapMs) ?? defaults.multiTapMs
        holdMs = try container.decodeIfPresent(Int.self, forKey: .holdMs) ?? defaults.holdMs
        swipeMillimeters = try container.decodeIfPresent(Int.self, forKey: .swipeMillimeters) ?? defaults.swipeMillimeters
        dragMillimeters = try container.decodeIfPresent(Int.self, forKey: .dragMillimeters) ?? defaults.dragMillimeters
        pinchRatio = try container.decodeIfPresent(Double.self, forKey: .pinchRatio) ?? defaults.pinchRatio
        rotateDegrees = try container.decodeIfPresent(Int.self, forKey: .rotateDegrees) ?? defaults.rotateDegrees
        pressureLight = try container.decodeIfPresent(Double.self, forKey: .pressureLight) ?? defaults.pressureLight
        pressureHard = try container.decodeIfPresent(Double.self, forKey: .pressureHard) ?? defaults.pressureHard
        palmTravelRatio = try container.decodeIfPresent(Double.self, forKey: .palmTravelRatio) ?? defaults.palmTravelRatio
        pressureRawMax = try container.decodeIfPresent(Int.self, forKey: .pressureRawMax) ?? defaults.pressureRawMax
    }
}

public struct TrackpadConfig: Codable, Equatable {
    public var sizeMillimeters: TrackpadSize
    public var regions: [TrackpadRegion]
    public var thresholds: TrackpadThresholds

    public init(
        sizeMillimeters: TrackpadSize = TrackpadSize(),
        regions: [TrackpadRegion] = TrackpadConfig.defaultRegions,
        thresholds: TrackpadThresholds = TrackpadThresholds()
    ) {
        self.sizeMillimeters = sizeMillimeters
        self.regions = regions
        self.thresholds = thresholds
    }

    private enum CodingKeys: String, CodingKey {
        case sizeMillimeters, regions, thresholds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sizeMillimeters = try container.decodeIfPresent(TrackpadSize.self, forKey: .sizeMillimeters)
            ?? TrackpadSize()
        regions = try container.decodeIfPresent([TrackpadRegion].self, forKey: .regions)
            ?? TrackpadConfig.defaultRegions
        thresholds = try container.decodeIfPresent(TrackpadThresholds.self, forKey: .thresholds)
            ?? TrackpadThresholds()
    }

    /// 默认九宫格：8 个环形区 + 中间触摸区；环带 0.22，中间 56%×56%。
    public static let defaultRegions: [TrackpadRegion] = ZoneLayout.defaultRegions()

    /// 质心命中的区域；`any` 与未命中都返回 nil。
    public func region(atX x: Double, y: Double) -> TrackpadRegion? {
        regions.first { $0.contains(x: x, y: y) }
    }
}

// MARK: - 手势动作

/// 手势最终触发的动作。JSON 用 `type` 区分，未知 type 解码失败。
public enum GestureAction: Equatable, Codable {
    case switcher
    case shortcut(keys: String)
    case system(name: String)
    case app(bundleId: String)
    case url(url: String)
    case run(program: String, args: [String])

    private enum CodingKeys: String, CodingKey {
        case type
        case keys
        case name
        case bundleId
        case url
        case program
        case args
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "switcher":
            self = .switcher
        case "shortcut":
            self = .shortcut(keys: try container.decode(String.self, forKey: .keys))
        case "system":
            self = .system(name: try container.decode(String.self, forKey: .name))
        case "app":
            self = .app(bundleId: try container.decode(String.self, forKey: .bundleId))
        case "url":
            self = .url(url: try container.decode(String.self, forKey: .url))
        case "run":
            let program = try container.decode(String.self, forKey: .program)
            let args = try container.decodeIfPresent([String].self, forKey: .args) ?? []
            self = .run(program: program, args: args)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "未知的手势动作类型: \(type)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .switcher:
            try container.encode("switcher", forKey: .type)
        case .shortcut(let keys):
            try container.encode("shortcut", forKey: .type)
            try container.encode(keys, forKey: .keys)
        case .system(let name):
            try container.encode("system", forKey: .type)
            try container.encode(name, forKey: .name)
        case .app(let bundleId):
            try container.encode("app", forKey: .type)
            try container.encode(bundleId, forKey: .bundleId)
        case .url(let url):
            try container.encode("url", forKey: .type)
            try container.encode(url, forKey: .url)
        case .run(let program, let args):
            try container.encode("run", forKey: .type)
            try container.encode(program, forKey: .program)
            try container.encode(args, forKey: .args)
        }
    }
}

// MARK: - 配置结构

public struct GestureBinding: Codable, Equatable {
    public var id: String
    public var enabled: Bool
    public var trigger: GestureTrigger
    public var action: GestureAction

    private enum CodingKeys: String, CodingKey {
        case id
        case enabled
        case trigger
        case action
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        trigger = try container.decode(GestureTrigger.self, forKey: .trigger)
        action = try container.decode(GestureAction.self, forKey: .action)
    }

    public init(
        id: String,
        enabled: Bool = true,
        trigger: GestureTrigger,
        action: GestureAction
    ) {
        self.id = id
        self.enabled = enabled
        self.trigger = trigger
        self.action = action
    }

    /// 快捷构造：只给手指数与形态，其余用默认值。
    public init(
        id: String,
        enabled: Bool = true,
        fingers: Int,
        pattern: GesturePattern,
        action: GestureAction,
        region: String = "any",
        press: PressLevel = .any
    ) {
        self.init(
            id: id,
            enabled: enabled,
            trigger: GestureTrigger(fingers: fingers, region: region, press: press, pattern: pattern),
            action: action
        )
    }
}

/// 检测到与系统手势竞争时，soul-touch 自己的执行策略。
/// `systemFirst` 退让（默认）；`warnOnly` 只提示，继续尝试执行。
public enum SystemConflictPolicy: String, Codable, CaseIterable, Equatable {
    case systemFirst
    case warnOnly
}

public struct EngineConfig: Codable, Equatable {
    public var enabled: Bool
    /// 实验性：只在有明确滑动绑定候选的会话里抑制滚动；默认关闭。
    public var blockScrollWhileSwiping: Bool
    /// 是否识别 1 指；默认关闭。1 指会与原生点击/拖动同时发生。
    public var enableOneFinger: Bool
    /// 是否识别 2 指；默认关闭。2 指会与右键/滚动同时发生。
    public var enableTwoFinger: Bool
    /// 与系统手势竞争时的策略；默认 systemFirst。
    public var systemConflictPolicy: SystemConflictPolicy

    public init(
        enabled: Bool = true,
        blockScrollWhileSwiping: Bool = false,
        enableOneFinger: Bool = false,
        enableTwoFinger: Bool = false,
        systemConflictPolicy: SystemConflictPolicy = .systemFirst
    ) {
        self.enabled = enabled
        self.blockScrollWhileSwiping = blockScrollWhileSwiping
        self.enableOneFinger = enableOneFinger
        self.enableTwoFinger = enableTwoFinger
        self.systemConflictPolicy = systemConflictPolicy
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case blockScrollWhileSwiping
        case enableOneFinger
        case enableTwoFinger
        case systemConflictPolicy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        blockScrollWhileSwiping = try container.decodeIfPresent(Bool.self, forKey: .blockScrollWhileSwiping) ?? false
        enableOneFinger = try container.decodeIfPresent(Bool.self, forKey: .enableOneFinger) ?? false
        enableTwoFinger = try container.decodeIfPresent(Bool.self, forKey: .enableTwoFinger) ?? false
        systemConflictPolicy = try container.decodeIfPresent(
            SystemConflictPolicy.self,
            forKey: .systemConflictPolicy
        ) ?? .systemFirst
    }

    /// 识别引擎允许的最小手指数。
    public var minimumFingers: Int {
        if enableOneFinger { return 1 }
        if enableTwoFinger { return 2 }
        return 3
    }
}

public struct SwitcherConfig: Codable, Equatable {
    public var scope: SwitcherScope
    /// 首尾是否环绕：false 时线性排列，到边界不补尾；true 时 06 → 01 环形补位。
    public var wrap: Bool
    /// 视觉滚动语义：windows = 卡片条滚动；selector = 高亮在卡片间移动。
    public var scrollMode: SwitcherScrollMode
    public var stepMillimeters: Int
    public var quickFlick: Bool
    public var screen: SwitcherScreen
    /// 纵向位置：顶部 / 居中 / 底部。仅单行模式有意义，多行占满高度后不再使用。
    public var position: SwitcherPosition
    public var thumbnails: Bool
    public var includeMinimized: Bool
    public var maxCards: Int
    /// 是否在每张卡片下显示窗口标题（不只是选中那张）。
    public var showTitles: Bool
    /// 是否按应用分组：每行一个应用，应用可有多个窗口。
    public var groupByApp: Bool
    /// 同时可见的列数上限；实际值还会被屏幕 80% 宽 ÷ 卡片宽夹住。
    public var columns: Int
    /// 同时可见的行数上限；实际值还会被屏幕 70% 高 ÷ 卡片高夹住。
    public var rows: Int
    /// 单张卡片的大/中/小档位。
    public var cardSize: SwitcherCardSize

    public init(
        scope: SwitcherScope = .appFirst,
        wrap: Bool = false,
        scrollMode: SwitcherScrollMode = .windows,
        stepMillimeters: Int = 10,
        quickFlick: Bool = true,
        screen: SwitcherScreen = .pointer,
        position: SwitcherPosition = .center,
        thumbnails: Bool = true,
        includeMinimized: Bool = false,
        maxCards: Int = 12,
        showTitles: Bool = true,
        groupByApp: Bool = true,
        columns: Int = 7,
        rows: Int = 4,
        cardSize: SwitcherCardSize = .medium
    ) {
        self.scope = scope
        self.wrap = wrap
        self.scrollMode = scrollMode
        self.stepMillimeters = stepMillimeters
        self.quickFlick = quickFlick
        self.screen = screen
        self.position = position
        self.thumbnails = thumbnails
        self.includeMinimized = includeMinimized
        self.maxCards = maxCards
        self.showTitles = showTitles
        self.groupByApp = groupByApp
        self.columns = columns
        self.rows = rows
        self.cardSize = cardSize
    }

    private enum CodingKeys: String, CodingKey {
        case scope
        case wrap
        case scrollMode
        case stepMillimeters
        case quickFlick
        case screen
        case position
        case thumbnails
        case includeMinimized
        case maxCards
        case showTitles
        case groupByApp
        case columns
        case rows
        case cardSize
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scope = try container.decodeIfPresent(SwitcherScope.self, forKey: .scope) ?? .appFirst
        wrap = try container.decodeIfPresent(Bool.self, forKey: .wrap) ?? false
        scrollMode = try container.decodeIfPresent(SwitcherScrollMode.self, forKey: .scrollMode) ?? .windows
        stepMillimeters = try container.decodeIfPresent(Int.self, forKey: .stepMillimeters) ?? 10
        quickFlick = try container.decodeIfPresent(Bool.self, forKey: .quickFlick) ?? true
        screen = try container.decodeIfPresent(SwitcherScreen.self, forKey: .screen) ?? .pointer
        position = try container.decodeIfPresent(SwitcherPosition.self, forKey: .position) ?? .center
        thumbnails = try container.decodeIfPresent(Bool.self, forKey: .thumbnails) ?? true
        includeMinimized = try container.decodeIfPresent(Bool.self, forKey: .includeMinimized) ?? false
        maxCards = try container.decodeIfPresent(Int.self, forKey: .maxCards) ?? 12
        showTitles = try container.decodeIfPresent(Bool.self, forKey: .showTitles) ?? true
        groupByApp = try container.decodeIfPresent(Bool.self, forKey: .groupByApp) ?? true
        columns = try container.decodeIfPresent(Int.self, forKey: .columns) ?? 7
        rows = try container.decodeIfPresent(Int.self, forKey: .rows) ?? 4
        cardSize = try container.decodeIfPresent(SwitcherCardSize.self, forKey: .cardSize) ?? .medium
    }
}

public struct DecodedConfig: Equatable {
    public var config: SoulTouchConfig

    public init(config: SoulTouchConfig) {
        self.config = config
    }
}

public struct SoulTouchConfig: Codable, Equatable {
    public var version: Int
    public var engine: EngineConfig
    public var trackpad: TrackpadConfig
    public var switcher: SwitcherConfig
    public var gestures: [GestureBinding]

    public init(
        version: Int = 4,
        engine: EngineConfig = EngineConfig(),
        trackpad: TrackpadConfig = TrackpadConfig(),
        switcher: SwitcherConfig = SwitcherConfig(),
        gestures: [GestureBinding] = []
    ) {
        self.version = version
        self.engine = engine
        self.trackpad = trackpad
        self.switcher = switcher
        self.gestures = gestures
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case engine
        case trackpad
        case switcher
        case gestures
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
        engine = try container.decodeIfPresent(EngineConfig.self, forKey: .engine) ?? EngineConfig()
        trackpad = try container.decodeIfPresent(TrackpadConfig.self, forKey: .trackpad) ?? TrackpadConfig()
        switcher = try container.decodeIfPresent(SwitcherConfig.self, forKey: .switcher) ?? SwitcherConfig()
        gestures = try container.decodeIfPresent([GestureBinding].self, forKey: .gestures) ?? []
    }

    /// 配置模板，也是 `config.example.json` 的内容。
    public static let example = SoulTouchConfig(
        version: 4,
        engine: EngineConfig(),
        trackpad: TrackpadConfig(),
        switcher: SwitcherConfig(),
        gestures: [
            GestureBinding(
                id: "window-switcher",
                fingers: 4,
                pattern: .swipe(axis: .horizontal, direction: nil),
                action: .switcher
            ),
            GestureBinding(
                id: "mission-control",
                fingers: 4,
                pattern: .swipe(axis: nil, direction: .up),
                action: .system(name: "missionControl")
            ),
            GestureBinding(
                id: "app-expose",
                fingers: 4,
                pattern: .swipe(axis: nil, direction: .down),
                action: .system(name: "appExpose")
            ),
            GestureBinding(
                id: "show-desktop",
                fingers: 4,
                pattern: .tap(count: 1),
                action: .system(name: "showDesktop"),
                press: .hard
            ),
            GestureBinding(
                id: "lock-screen",
                enabled: false,
                fingers: 4,
                pattern: .hold,
                action: .system(name: "lockScreen"),
                press: .hard
            ),
            GestureBinding(
                id: "tab-next",
                fingers: 3,
                pattern: .swipe(axis: nil, direction: .left),
                action: .shortcut(keys: "ctrl+tab")
            ),
            GestureBinding(
                id: "corner-screenshot",
                enabled: false,
                fingers: 1,
                pattern: .tap(count: 1),
                action: .system(name: "screenshotArea"),
                region: "top-right",
                press: .light
            ),
        ]
    )

    public static func decoder() -> JSONDecoder {
        JSONDecoder()
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// 单一格式入口：不读取或迁移旧格式。
    public static func decode(from data: Data) throws -> DecodedConfig {
        let decoder = SoulTouchConfig.decoder()
        let probe = try decoder.decode(VersionProbe.self, from: data)
        guard probe.version == 4 else {
            throw ConfigValidationError(path: "version", message: "只支持操作序列配置版本 4，请重新配置手势")
        }
        return DecodedConfig(config: try decoder.decode(SoulTouchConfig.self, from: data))
    }

    private struct VersionProbe: Decodable {
        var version: Int?
    }
}

// MARK: - SwiftUI 列表标识

extension TrackpadRegion: Identifiable {}
extension GestureBinding: Identifiable {}
extension PressLevel: Hashable {}
extension GestureAxis: Hashable {}
extension SwitcherPosition: Hashable {}
extension SwitcherScope: Hashable {}
extension SwitcherScreen: Hashable {}
extension SwitcherScrollMode: Hashable {}

private struct OperationField: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
private func requireFields(_ decoder: Decoder, allowed: Set<String>) throws {
    let values = try decoder.container(keyedBy: OperationField.self)
    if let unknown = values.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [unknown], debugDescription: "未知字段 \(unknown.stringValue)"))
    }
}
