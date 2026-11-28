import AppKit

/// M3 的静态演示数据：贴近本机真实工作场景，但不读取任何窗口或屏幕。
enum DemoFixture {
    static let selectedIndex = 1

    static func cards() -> [SwitcherCard] {
        [
            SwitcherCard(
                id: 4_101,
                appName: "Code",
                title: "README.md — SoulTouch",
                icon: appIcon(paths: ["/Applications/Visual Studio Code.app"]),
                accent: NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1),
                kind: .code
            ),
            SwitcherCard(
                id: 4_102,
                appName: "Code",
                title: "Package.swift — SoulTouch",
                icon: appIcon(paths: ["/Applications/Visual Studio Code.app"]),
                accent: NSColor(srgbRed: 0.37, green: 0.42, blue: 0.98, alpha: 1),
                kind: .code
            ),
            SwitcherCard(
                id: 4_103,
                appName: "Code",
                title: "计划：Mac 触控板手势 — Untitled-1",
                icon: appIcon(paths: ["/Applications/Visual Studio Code.app"]),
                isMinimized: true,
                accent: NSColor(srgbRed: 0.55, green: 0.38, blue: 0.96, alpha: 1),
                kind: .code
            ),
            SwitcherCard(
                id: 4_104,
                appName: "Microsoft Edge",
                title: "SoulTouch · 控制面板",
                icon: appIcon(paths: ["/Applications/Microsoft Edge.app"]),
                accent: NSColor(srgbRed: 0.05, green: 0.65, blue: 0.91, alpha: 1),
                kind: .browser
            ),
            SwitcherCard(
                id: 4_105,
                appName: "像塑",
                title: "breakout-lv01 · 像塑预览",
                icon: appIcon(paths: [
                    "/Applications/Douyin AR.app",
                    "/Applications/像塑.app",
                ]),
                accent: NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1),
                kind: .xangsu
            ),
            SwitcherCard(
                id: 4_106,
                appName: "Terminal",
                title: "zsh — SoulTouch",
                icon: appIcon(paths: ["/System/Applications/Utilities/Terminal.app"]),
                accent: NSColor(srgbRed: 0.06, green: 0.72, blue: 0.51, alpha: 1),
                kind: .terminal
            ),
        ]
    }

    /// 从真实 App bundle 取图标；任何一步失败都交给视图画圆角 fallback。
    private static func appIcon(paths: [String]) -> NSImage? {
        for path in paths where FileManager.default.fileExists(atPath: path) {
            let icon = NSWorkspace.shared.icon(forFile: path)
            if icon.size.width > 0, icon.size.height > 0 {
                return icon
            }
        }
        return nil
    }

    /// Finder 图标作为 generic 兜底；M3 fixture 没有 generic 卡，
    /// 但保留这条真实取图路径给后续真实数据使用。
    static var finderIcon: NSImage? {
        appIcon(paths: ["/System/Library/CoreServices/Finder.app"])
    }
}