import AppKit

/// 无参数启动：只做菜单栏常驻（LSUIElement + accessory），不占 Dock。
@MainActor
enum MenuBarApp {
    static func run() -> Int32 {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        application.run()
        return 0
    }
}