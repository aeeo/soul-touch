import SoulTouchCore
import AppKit
import SwiftUI

/// 原生控制面板窗口。有窗口时切回 regular（Dock 出现），关闭后回到菜单栏 accessory。
///
/// 全尺寸内容与透明标题栏由面板统一绘制；顶部为系统窗口按钮保留空间。
@MainActor
final class ControlPanelWindowController: NSWindowController, NSWindowDelegate {
    let model: PanelModel

    init(model: PanelModel) {
        self.model = model

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1120, height: 800)
        let contentWidth = min(1120, max(940, visible.width - 24))
        let contentHeight = min(800, max(660, visible.height - 24))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "SoulTouch"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 940, height: 660)
        window.isReleasedWhenClosed = false
        window.center()
        let root = ControlPanelView(model: model)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = NSRect(x: 0, y: 0, width: contentWidth, height: contentHeight)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        window.initialFirstResponder = nil

        super.init(window: window)

        window.delegate = self
        // 单页布局按屏幕可见区域定初始尺寸；不恢复旧窗口尺寸，避免底部留白。
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 940, height: 660)
        window.contentMaxSize = NSSize(width: 1600, height: 840)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        NSApp.setActivationPolicy(.regular)
        model.refresh()
        model.setWindowVisible(true)
        clampToVisibleScreen()
        ensureVisible()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(nil)
    }

    /// 屏幕变小或换了显示器时，把窗口收回可见区域；宽度/高度取两者较小值。
    private func clampToVisibleScreen() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let limit = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        var frame = window.frame
        frame.size.width = min(frame.width, limit.width)
        frame.size.height = min(frame.height, limit.height)
        if frame != window.frame {
            window.setFrame(frame, display: true)
        }
    }

    /// 离屏渲染/旧 autosave 可能把窗口留在屏幕外；显示前兜底拉回主屏。
    private func ensureVisible() {
        guard let window else { return }
        guard let screen = window.screen ?? NSScreen.main else { return }
        if !screen.visibleFrame.intersects(window.frame) {
            window.center()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmClosingDraft(forQuit: false)
    }

    func confirmClosingDraft(forQuit: Bool) -> Bool {
        guard model.hasDraft else { return true }
        if forQuit { show() }

        let alert = NSAlert()
        alert.messageText = "有未保存的修改"
        alert.informativeText = "要先保存当前手势和区域的修改吗？"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "放弃修改")
        alert.addButton(withTitle: forQuit ? "保存并退出" : "保存并关闭")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return false
        case .alertSecondButtonReturn:
            model.discardDraft()
            return true
        case .alertThirdButtonReturn:
            return model.save()
        default:
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.setWindowVisible(false)
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refresh()
        guard !(window?.isMiniaturized ?? false) else { return }
        model.setWindowVisible(true)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        model.setWindowVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        model.setWindowVisible(true)
    }
}
