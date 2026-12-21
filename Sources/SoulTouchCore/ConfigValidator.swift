import Foundation

/// 配置校验失败。`path` 指向 JSON 中的字段，便于原生面板或调用方直接定位。
public struct ConfigValidationError: Error, Equatable, CustomStringConvertible {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }

    public var description: String {
        "\(path): \(message)"
    }
}

/// 纯配置校验：不读文件、不依赖 AppKit。默认值在解码阶段补齐，
/// 这里只负责拒绝越界与自相矛盾的组合。
public enum ConfigValidator {
    /// 单一操作序列配置版本。
    public static let supportedVersion = 4
    public static let supportedVersions: Set<Int> = [4]
    private static let reservedRegionID = "any"
    private static let minimumRegionSize = 0.08

    public static func validate(_ config: SoulTouchConfig) throws {
        guard supportedVersions.contains(config.version) else {
            throw ConfigValidationError(
                path: "version",
                message: "只支持操作序列配置版本 4，当前为 \(config.version)"
            )
        }

        try validateSwitcher(config.switcher)
        try validateTrackpad(config.trackpad)

        guard !config.gestures.isEmpty else {
            throw ConfigValidationError(path: "gestures", message: "至少需要一条手势绑定")
        }

        var seenIDs: [String: Int] = [:]
        var triggers: [String: Int] = [:]
        var enabledSwitchers = 0

        for (index, binding) in config.gestures.enumerated() {
            let path = "gestures[\(index)]"

            guard !isBlank(binding.id) else {
                throw ConfigValidationError(path: "\(path).id", message: "id 不能为空")
            }
            if let firstIndex = seenIDs[binding.id] {
                throw ConfigValidationError(
                    path: "\(path).id",
                    message: "id「\(binding.id)」与 gestures[\(firstIndex)] 重复"
                )
            }
            seenIDs[binding.id] = index

            let trigger = binding.trigger
            guard (1...5).contains(trigger.fingers) else {
                throw ConfigValidationError(
                    path: "\(path).trigger.fingers",
                    message: "手指数必须在 1...5 之间，当前为 \(trigger.fingers)"
                )
            }

            if trigger.region != reservedRegionID,
               !config.trackpad.regions.contains(where: { $0.id == trigger.region }) {
                throw ConfigValidationError(
                    path: "\(path).trigger.region",
                    message: "区域「\(trigger.region)」不存在"
                )
            }

            let operations = trigger.operations
            guard (1...3).contains(operations.count) else {
                throw ConfigValidationError(path: "\(path).trigger.operations", message: "操作次数必须为 1/2/3")
            }
            for (offset, operation) in operations.enumerated() {
                guard operation.swipe ? (!operation.directions.isEmpty && Set(operation.directions).count == operation.directions.count) : operation.directions.isEmpty else {
                    throw ConfigValidationError(path: "\(path).trigger.operations[\(offset)].directions", message: "滑动至少选一个方向且不能重复；非滑动不得保留方向")
                }
                if offset < operations.count - 1 && operation.swipe {
                    throw ConfigValidationError(path: "\(path).trigger.operations", message: "只有最后操作可以滑动")
                }
            }
            if operations.count == 3 && operations[0] != operations[1] {
                throw ConfigValidationError(path: "\(path).trigger.operations", message: "前面操作必须共用条件")
            }
            try validateAction(binding.action, path: "\(path).action")

            if case .switcher = binding.action {
                let operation = operations[0]
                let directions = Set(operation.directions)
                guard operations.count == 1, operation.swipe, !operation.long,
                      operation.press == .any, operation.systemPress == .any,
                      directions == Set([SwipeDirection.left, .right]) || directions == Set([SwipeDirection.up, .down]) else {
                    throw ConfigValidationError(path: "\(path).trigger.operations", message: "窗口切换器需要单次普通滑动、不限力度、左右或上下成对方向；请使用切换器手势预设")
                }
            }

            if binding.enabled {
                let triggerKey = trigger.canonicalKey
                if let firstIndex = triggers[triggerKey] {
                    throw ConfigValidationError(
                        path: path,
                        message: "触发器与 gestures[\(firstIndex)] 重复：\(triggerKey)"
                    )
                }
                triggers[triggerKey] = index

                if case .switcher = binding.action {
                    enabledSwitchers += 1
                }
            }
        }

        if let (a, b) = GestureConflict.ambiguousPair(config.gestures) {
            throw ConfigValidationError(path: "gestures", message: "手势「\(a.id)」与「\(b.id)」的条件交叉或重复，请编辑已有手势或停用其中一条")
        }
        guard enabledSwitchers <= 1 else {
            throw ConfigValidationError(
                path: "gestures",
                message: "最多只能启用一条 switcher 绑定，当前启用了 \(enabledSwitchers) 条"
            )
        }
    }

    /// 只提示、不拒绝：可能和系统手势冲突的组合。
    public static func warnings(for config: SoulTouchConfig) -> [String] {
        var warnings: [String] = []

        for (index, binding) in config.gestures.enumerated() where binding.enabled {
            let path = "gestures[\(index)]"
            let trigger = binding.trigger

            if trigger.fingers == 4 && trigger.operations.contains(where: { $0.swipe && $0.directions.contains(where: { $0 != .left && $0 != .right }) }) {
                warnings.append("\(path): 4 指垂直滑动可能与 Mission Control 或 App Exposé 同时执行")
            }
            if trigger.fingers == 3 {
                warnings.append("\(path): 3 指手势可能与系统三指手势（含三指拖移）同时执行")
            }
            if trigger.requiresSystemPress {
                warnings.append("\(path): 系统按压可能与系统点按/用力点按同时执行，请检查系统设置")
            }
            if trigger.fingers <= 2 {
                warnings.append("\(path): \(trigger.fingers) 指手势会和原生点击/滚动同时发生，需要 engine.enableOneFinger/enableTwoFinger")
            }
        }

        return warnings
    }

    // MARK: - Helpers

    private static func validateSwitcher(_ switcher: SwitcherConfig) throws {
        guard (5...25).contains(switcher.stepMillimeters) else {
            throw ConfigValidationError(
                path: "switcher.stepMillimeters",
                message: "步长必须在 5...25 毫米之间，当前为 \(switcher.stepMillimeters)"
            )
        }
        guard (1...50).contains(switcher.maxCards) else {
            throw ConfigValidationError(
                path: "switcher.maxCards",
                message: "卡片上限必须在 1...50 之间，当前为 \(switcher.maxCards)"
            )
        }
        guard (1...12).contains(switcher.columns) else {
            throw ConfigValidationError(
                path: "switcher.columns",
                message: "可见列数必须在 1...12 之间，当前为 \(switcher.columns)"
            )
        }
        guard (1...8).contains(switcher.rows) else {
            throw ConfigValidationError(
                path: "switcher.rows",
                message: "可见行数必须在 1...8 之间，当前为 \(switcher.rows)"
            )
        }
    }

    private static func validateTrackpad(_ trackpad: TrackpadConfig) throws {
        let regions = trackpad.regions
        guard !regions.isEmpty else {
            throw ConfigValidationError(path: "trackpad.regions", message: "至少需要一个区域")
        }
        guard regions.count <= 12 else {
            throw ConfigValidationError(path: "trackpad.regions", message: "最多 12 个区域")
        }

        var seen: Set<String> = []
        for (index, region) in regions.enumerated() {
            let path = "trackpad.regions[\(index)]"
            guard !isBlank(region.id) else {
                throw ConfigValidationError(path: "\(path).id", message: "区域 id 不能为空")
            }
            guard region.id != reservedRegionID else {
                throw ConfigValidationError(path: "\(path).id", message: "区域 id 不能占用保留字「any」")
            }
            guard seen.insert(region.id).inserted else {
                throw ConfigValidationError(path: "\(path).id", message: "区域 id「\(region.id)」重复")
            }
            guard !isBlank(region.name) else {
                throw ConfigValidationError(path: "\(path).name", message: "区域名称不能为空")
            }
            guard (0...1).contains(region.x), (0...1).contains(region.y) else {
                throw ConfigValidationError(path: path, message: "区域原点必须在 0...1")
            }
            guard region.width >= minimumRegionSize, region.height >= minimumRegionSize else {
                throw ConfigValidationError(path: path, message: "区域宽高不能小于 \(minimumRegionSize)")
            }
            guard region.x + region.width <= 1.0001, region.y + region.height <= 1.0001 else {
                throw ConfigValidationError(path: path, message: "区域不能超出触控板边界")
            }
        }

        for (index, region) in regions.enumerated() {
            for other in regions.dropFirst(index + 1) where region.overlaps(other) {
                throw ConfigValidationError(
                    path: "trackpad.regions",
                    message: "区域「\(region.name)」与「\(other.name)」重叠"
                )
            }
        }

        let size = trackpad.sizeMillimeters
        guard (80...250).contains(size.width), (50...180).contains(size.height) else {
            throw ConfigValidationError(path: "trackpad.sizeMillimeters", message: "触控板尺寸必须在 80–250 × 50–180 毫米")
        }

        let t = trackpad.thresholds
        try requireRange(t.multiTapMs, 120, 700, "trackpad.thresholds.multiTapMs")
        try requireRange(t.holdMs, 250, 1600, "trackpad.thresholds.holdMs")
        try requireRange(t.swipeMillimeters, 3, 30, "trackpad.thresholds.swipeMillimeters")
        try requireRange(t.dragMillimeters, 5, 50, "trackpad.thresholds.dragMillimeters")
        try requireRange(t.rotateDegrees, 5, 60, "trackpad.thresholds.rotateDegrees")
        try requireRange(t.pressureRawMax, 10, 1000, "trackpad.thresholds.pressureRawMax")
        guard (0.05...0.6).contains(t.pinchRatio) else {
            throw ConfigValidationError(path: "trackpad.thresholds.pinchRatio", message: "捏合比例必须在 0.05...0.6")
        }
        guard (0.05...0.9).contains(t.pressureLight) else {
            throw ConfigValidationError(path: "trackpad.thresholds.pressureLight", message: "轻压阈值必须在 0.05...0.9")
        }
        guard (0.1...1).contains(t.pressureHard) else {
            throw ConfigValidationError(path: "trackpad.thresholds.pressureHard", message: "重压阈值必须在 0.1...1")
        }
        guard t.pressureHard > t.pressureLight else {
            throw ConfigValidationError(path: "trackpad.thresholds.pressureHard", message: "重压阈值必须大于轻压阈值")
        }
        guard (0.1...0.9).contains(t.palmTravelRatio) else {
            throw ConfigValidationError(path: "trackpad.thresholds.palmTravelRatio", message: "手掌过滤比例必须在 0.1...0.9")
        }
    }

    private static func validateAction(_ action: GestureAction, path: String) throws {
        switch action {
        case .switcher:
            break
        case .shortcut(let keys):
            guard !isBlank(keys) else {
                throw ConfigValidationError(path: "\(path).keys", message: "快捷键不能为空")
            }
            do {
                _ = try ShortcutParser.parse(keys)
            } catch {
                throw ConfigValidationError(path: "\(path).keys", message: "快捷键无效：\(error)")
            }
        case .system(let name):
            guard SystemActionCatalog.action(id: name) != nil else {
                throw ConfigValidationError(path: "\(path).name", message: "不支持的系统动作「\(name)」")
            }
        case .app(let bundleId):
            guard !isBlank(bundleId) else {
                throw ConfigValidationError(path: "\(path).bundleId", message: "bundleId 不能为空")
            }
        case .url(let url):
            guard !isBlank(url),
                  let parsed = URL(string: url),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                throw ConfigValidationError(path: "\(path).url", message: "url 必须是合法的 http(s) 地址")
            }
        case .run(let program, _):
            guard !isBlank(program) else {
                throw ConfigValidationError(path: "\(path).program", message: "program 不能为空")
            }
        }
    }



    private static func requireRange(_ value: Int, _ lower: Int, _ upper: Int, _ path: String) throws {
        guard (lower...upper).contains(value) else {
            throw ConfigValidationError(path: path, message: "必须在 \(lower)...\(upper) 之间，当前为 \(value)")
        }
    }

    private static func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}