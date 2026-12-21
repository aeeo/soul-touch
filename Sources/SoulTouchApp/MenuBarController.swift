import AppKit
import Foundation
import SoulTouchPlatform

/// 菜单栏图标与菜单。只负责展示与把点击转成闭包，不读配置、不碰 AX。
final class MenuBarController: NSObject, NSMenuDelegate {
    struct State {
        var version: String
        var configPath: String
        var configValid: Bool
        var configError: String?
        var accessibility: Bool
        var screenRecording: Bool
        var gesturesEnabled: Bool
        var launchAtLogin: Bool
        var lastError: String?
        var multitouchRunning: Bool
        var deviceCount: Int32
        /// `⌃⌥T` 注册失败（被占用或拿不到引用）：菜单第一项要给出提示。
        var hotKeyConflict: Bool = false
    }

    var onOpenControlPanel: (() -> Void)?
    var onToggleGestures: (() -> Void)?
    var onReloadConfig: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onOpenScreenRecordingSettings: (() -> Void)?
    var onOpenConfigDirectory: (() -> Void)?
    var onToggleLaunchAtLogin: (() -> Void)?
    var onQuit: (() -> Void)?
    var onMenuWillOpen: (() -> Void)?

    private let statusItem = NSStatusBar.system.statusItem(
        withLength: NSStatusItem.squareLength
    )
    private var state = State(
        version: "",
        configPath: "",
        configValid: true,
        configError: nil,
        accessibility: false,
        screenRecording: false,
        gesturesEnabled: true,
        launchAtLogin: false,
        lastError: nil,
        multitouchRunning: false,
        deviceCount: 0
    )

    override init() {
        super.init()
        // 系统会记住状态项被隐藏（⌘ 拖出菜单栏或异常布局）后的状态，重启也不恢复，
        // 表现为图标永久消失、窗口高度为 0。本应用要求菜单栏常驻，每次启动都强制恢复。
        statusItem.isVisible = true
        statusItem.button?.imageScaling = .scaleProportionallyDown
        statusItem.button?.toolTip = "SoulTouch"
        updateIcon()
    }

    func update(_ state: State) {
        self.state = state
        rebuildMenu()
        updateIcon()
    }

    var isStatusItemHidden: Bool { !statusItem.isVisible }

    /// 状态项尚无窗口时，给菜单栏布局最多两秒；明确隐藏则直接走兜底。
    var isStatusItemClickable: Bool {
        guard !isStatusItemHidden, let button = statusItem.button else { return false }
        return button.window?.isVisible == true
    }

    // MARK: - 菜单

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        menu.addItem(
            info(
                PanelHotKey.menuTitle(
                    version: state.version,
                    registration: state.hotKeyConflict ? .failed(-1) : .registered
                )
            )
        )
        menu.addItem(
            action("打开控制面板（\(PanelHotKey.display)）", selector: #selector(didTapOpenControlPanel))
        )

        let status = PanelStatus(
            gesturesEnabled: state.gesturesEnabled,
            multitouchRunning: state.multitouchRunning,
            deviceCount: state.deviceCount,
            permissions: PermissionStatus(accessibility: state.accessibility, screenRecording: state.screenRecording),
            configPath: state.configPath,
            configError: state.configValid ? nil : state.configError ?? "配置无效",
            lastError: state.lastError
        )
        menu.addItem(info(status.blockingReason ?? "手势运行中 · \(state.deviceCount) 个设备"))

        if !state.configValid, let error = state.configError {
            menu.addItem(info("配置错误：\(truncate(error, limit: 90))"))
        } else if let error = state.lastError,
                  state.configError == nil || error != state.configError {
            menu.addItem(info("最近错误：\(truncate(error, limit: 90))"))
        }

        menu.addItem(.separator())
        menu.addItem(
            action(
                state.gesturesEnabled ? "暂停手势" : "启用手势",
                selector: #selector(didTapToggleGestures),
                state: state.gesturesEnabled
            )
        )
        menu.addItem(
            action(
                "重新加载配置",
                selector: #selector(didTapReloadConfig)
            )
        )

        menu.addItem(.separator())
        menu.addItem(
            info(
                state.accessibility
                    ? "辅助功能：已授权"
                    : "辅助功能：未授权（手势动作不可用）"
            )
        )
        menu.addItem(
            info(
                state.screenRecording
                    ? "屏幕录制：已授权"
                    : "屏幕录制：未授权（缩略图降级）"
            )
        )
        menu.addItem(
            action(
                "打开辅助功能设置…",
                selector: #selector(didTapAccessibilitySettings)
            )
        )
        menu.addItem(
            action(
                "打开屏幕录制设置…",
                selector: #selector(didTapScreenRecordingSettings)
            )
        )

        menu.addItem(.separator())
        menu.addItem(
            action(
                "打开配置目录",
                selector: #selector(didTapOpenConfigDirectory)
            )
        )
        menu.addItem(
            action(
                "登录时启动",
                selector: #selector(didTapToggleLaunchAtLogin),
                state: state.launchAtLogin
            )
        )

        menu.addItem(.separator())
        menu.addItem(
            action("退出 SoulTouch", selector: #selector(didTapQuit))
        )

        statusItem.menu = menu
    }

    private func updateIcon() {
        let symbol: String
        if !state.accessibility || !state.configValid {
            symbol = "exclamationmark.triangle.fill"
        } else if !state.gesturesEnabled {
            symbol = "pause.circle.fill"
        } else {
            symbol = "rectangle.3.group"
        }

        let normal = state.accessibility && state.configValid && state.gesturesEnabled
        let custom = normal ? Bundle.main.image(forResource: "StatusTemplate") : nil
        custom?.size = NSSize(width: 18, height: 18)
        custom?.accessibilityDescription = "SoulTouch"
        let image = custom ?? NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: "SoulTouch"
        )
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = tooltip()
    }

    private func tooltip() -> String {
        if !state.configValid {
            return "SoulTouch · 配置错误"
        }
        if !state.accessibility {
            return "SoulTouch · 缺少辅助功能权限"
        }
        if !state.gesturesEnabled {
            return "SoulTouch · 手势已暂停"
        }
        return "SoulTouch · 四指横向切换窗口"
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(
        _ title: String,
        selector: Selector,
        state: Bool? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        if let state {
            item.state = state ? .on : .off
        }
        return item
    }

    private func truncate(_ value: String, limit: Int) -> String {
        guard value.count > limit else { return value }
        return String(value.prefix(limit - 1)) + "…"
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        onMenuWillOpen?()
    }

    // MARK: - Actions

    @objc private func didTapOpenControlPanel() {
        onOpenControlPanel?()
    }

    @objc private func didTapToggleGestures() {
        onToggleGestures?()
    }

    @objc private func didTapReloadConfig() {
        onReloadConfig?()
    }

    @objc private func didTapAccessibilitySettings() {
        onOpenAccessibilitySettings?()
    }

    @objc private func didTapScreenRecordingSettings() {
        onOpenScreenRecordingSettings?()
    }

    @objc private func didTapOpenConfigDirectory() {
        onOpenConfigDirectory?()
    }

    @objc private func didTapToggleLaunchAtLogin() {
        onToggleLaunchAtLogin?()
    }

    @objc private func didTapQuit() {
        onQuit?()
    }
}
