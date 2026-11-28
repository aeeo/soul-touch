import Foundation

/// 系统动作的实现族。原生面板或调用方用它显示「快捷键 / 媒体键 / 打开 App / 运行程序」。
public enum SystemActionKind: String, Codable, Equatable {
    case shortcut
    case media
    case app
    case run
}

/// 一个系统动作的完整定义：id 是配置里 `action.name` 的值，
/// 其余字段只是实现细节与展示文案。Swift 这里的目录是权威，
/// `soul-touch/lib/actions.mjs` 是 MCP/调用方用的镜像，两边 id 由 mcp-smoke 断言一致。
public struct SystemActionDefinition: Equatable {
    public let id: String
    public let label: String
    public let category: String
    public let kind: SystemActionKind
    public let detail: String
    /// 快捷键的按键串；仅 shortcut 使用。
    public let keys: String?
    /// NX_KEYTYPE_* 键码；仅 media 使用。
    public let mediaKey: Int32?
    /// 仅 app 使用。
    public let bundleId: String?
    /// 仅 run 使用。
    public let program: String?
    public let args: [String]

    public init(
        id: String,
        label: String,
        category: String,
        kind: SystemActionKind,
        detail: String,
        keys: String? = nil,
        mediaKey: Int32? = nil,
        bundleId: String? = nil,
        program: String? = nil,
        args: [String] = []
    ) {
        self.id = id
        self.label = label
        self.category = category
        self.kind = kind
        self.detail = detail
        self.keys = keys
        self.mediaKey = mediaKey
        self.bundleId = bundleId
        self.program = program
        self.args = args
    }
}

/// 系统动作目录。加动作只改这里 + `lib/actions.mjs`，两边测试会拦住漂移。
public enum SystemActionCatalog {
    /// NX_KEYTYPE_*（IOKit/hidsystem/ev_keymap.h）。
    public enum MediaKey {
        public static let soundUp: Int32 = 0
        public static let soundDown: Int32 = 1
        public static let brightnessUp: Int32 = 2
        public static let brightnessDown: Int32 = 3
        public static let mute: Int32 = 7
        public static let play: Int32 = 16
        public static let next: Int32 = 17
        public static let previous: Int32 = 18
    }

    private static func shortcut(
        _ id: String,
        _ label: String,
        _ category: String,
        _ keys: String
    ) -> SystemActionDefinition {
        SystemActionDefinition(id: id, label: label, category: category, kind: .shortcut, detail: keys, keys: keys)
    }

    private static func media(
        _ id: String,
        _ label: String,
        _ key: Int32,
        _ detail: String
    ) -> SystemActionDefinition {
        SystemActionDefinition(id: id, label: label, category: "media", kind: .media, detail: detail, mediaKey: key)
    }

    private static func app(
        _ id: String,
        _ label: String,
        _ category: String,
        _ bundleId: String
    ) -> SystemActionDefinition {
        SystemActionDefinition(id: id, label: label, category: category, kind: .app, detail: bundleId, bundleId: bundleId)
    }

    private static func run(
        _ id: String,
        _ label: String,
        _ category: String,
        _ program: String,
        _ args: [String],
        _ detail: String
    ) -> SystemActionDefinition {
        SystemActionDefinition(
            id: id,
            label: label,
            category: category,
            kind: .run,
            detail: detail,
            program: program,
            args: args
        )
    }

    public static let actions: [SystemActionDefinition] = [
        // 窗口
        shortcut("showDesktop", "显示桌面", "window", "f11"),
        shortcut("missionControl", "调度中心", "window", "ctrl+up"),
        shortcut("appExpose", "App Exposé", "window", "ctrl+down"),
        shortcut("launchpad", "启动台", "window", "f4"),
        shortcut("hideOthers", "隐藏其它窗口", "window", "cmd+opt+h"),
        shortcut("minimize", "最小化窗口", "window", "cmd+m"),
        shortcut("closeWindow", "关闭窗口", "window", "cmd+w"),
        shortcut("fullscreen", "进入全屏", "window", "ctrl+cmd+f"),
        shortcut("nextWindow", "下一个窗口", "window", "cmd+`"),
        shortcut("prevWindow", "上一个窗口", "window", "cmd+shift+`"),
        // 系统
        shortcut("spotlight", "聚焦搜索", "system", "cmd+space"),
        shortcut("lockScreen", "锁定屏幕", "system", "ctrl+cmd+q"),
        run("screensaver", "屏幕保护", "system", "/usr/bin/open", ["-a", "ScreenSaverEngine"], "open -a ScreenSaverEngine"),
        run("screenshotArea", "截图区域", "system", "/usr/sbin/screencapture", ["-i", "-c"], "screencapture -i -c"),
        run("screenshotWindow", "截图窗口", "system", "/usr/sbin/screencapture", ["-w", "-c"], "screencapture -w -c"),
        shortcut("screenshotFull", "截取全屏", "system", "cmd+shift+3"),
        shortcut("screenRecording", "录屏控制条", "system", "cmd+shift+5"),
        shortcut("forceQuit", "强制退出", "system", "cmd+opt+esc"),
        app("systemSettings", "系统设置", "system", "com.apple.systempreferences"),
        app("activityMonitor", "活动监视器", "system", "com.apple.ActivityMonitor"),
        // 编辑
        shortcut("copy", "复制", "edit", "cmd+c"),
        shortcut("paste", "粘贴", "edit", "cmd+v"),
        shortcut("cut", "剪切", "edit", "cmd+x"),
        shortcut("undo", "撤销", "edit", "cmd+z"),
        shortcut("redo", "重做", "edit", "cmd+shift+z"),
        shortcut("selectAll", "全选", "edit", "cmd+a"),
        shortcut("find", "查找", "edit", "cmd+f"),
        shortcut("save", "保存", "edit", "cmd+s"),
        // 媒体
        media("playPause", "播放 / 暂停", MediaKey.play, "媒体键"),
        media("nextTrack", "下一首", MediaKey.next, "媒体键"),
        media("prevTrack", "上一首", MediaKey.previous, "媒体键"),
        media("mute", "静音", MediaKey.mute, "媒体键"),
        media("volumeUp", "音量 +", MediaKey.soundUp, "媒体键"),
        media("volumeDown", "音量 −", MediaKey.soundDown, "媒体键"),
        media("brightnessUp", "亮度 +", MediaKey.brightnessUp, "媒体键"),
        media("brightnessDown", "亮度 −", MediaKey.brightnessDown, "媒体键"),
        // 输入
        shortcut("inputSourceNext", "切换输入法", "input", "ctrl+space"),
        shortcut("emojiPicker", "表情与符号", "input", "ctrl+cmd+space"),
        // 应用
        app("finder", "Finder", "app", "com.apple.finder"),
        app("terminal", "终端", "app", "com.apple.Terminal"),
        app("vscode", "Visual Studio Code", "app", "com.microsoft.VSCode"),
    ]

    public static let ids: Set<String> = Set(actions.map(\.id))

    public static let byID: [String: SystemActionDefinition] = Dictionary(
        uniqueKeysWithValues: actions.map { ($0.id, $0) }
    )

    public static func action(id: String) -> SystemActionDefinition? {
        byID[id]
    }

    public static func label(for id: String) -> String {
        byID[id]?.label ?? id
    }
}