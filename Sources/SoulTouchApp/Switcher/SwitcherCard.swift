import AppKit

/// 切换器里一张纯 UI 卡片的模型。M3 不依赖窗口枚举 / ScreenCaptureKit，
/// 真实数据源（WindowItem）留到后续里程碑映射。
struct SwitcherCard {
    enum Kind {
        case code
        case browser
        case xangsu
        case terminal
        case generic
    }

    var id: UInt32
    /// 所属进程；按应用分组时同一 pid 的窗口排在同一行。
    var pid: Int32
    var appName: String
    var title: String
    var icon: NSImage?
    /// 初始为 nil；由缩略图服务后台填充，nil 时 SwitcherView 按 kind 画占位图。
    var thumbnail: NSImage?
    var isMinimized: Bool
    /// 占位缩略图的主色，也用于 fallback 图标。
    var accent: NSColor
    var kind: Kind

    init(
        id: UInt32,
        pid: Int32 = 0,
        appName: String,
        title: String,
        icon: NSImage? = nil,
        thumbnail: NSImage? = nil,
        isMinimized: Bool = false,
        accent: NSColor,
        kind: Kind
    ) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.title = title
        self.icon = icon
        self.thumbnail = thumbnail
        self.isMinimized = isMinimized
        self.accent = accent
        self.kind = kind
    }
}