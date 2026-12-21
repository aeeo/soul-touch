import SoulTouchCore
import SoulTouchPlatform
import AppKit
import ApplicationServices
import Foundation

// MARK: - WindowItem → SwitcherCard

/// 真实窗口到切换器卡片的唯一映射。缩略图初始为 nil，
/// 由 `ThumbnailService` 后台填充；图标来自运行中的 App bundle。
enum WindowCardFactory {
    private static var iconCache: [String: NSImage] = [:]

    static func cards(from windows: [WindowItem], config: SwitcherConfig) -> [SwitcherCard] {
        var result: [SwitcherCard] = []
        result.reserveCapacity(min(windows.count, config.maxCards))

        for window in windows {
            if !config.includeMinimized && window.isMinimized {
                continue
            }
            guard result.count < config.maxCards else { break }

            let appName = window.appName.isEmpty ? "未知应用" : window.appName
            let title = window.title.isEmpty ? appName : window.title
            result.append(
                SwitcherCard(
                    id: window.id,
                    pid: window.pid,
                    appName: appName,
                    title: title,
                    icon: icon(for: window),
                    thumbnail: nil,
                    isMinimized: window.isMinimized,
                    accent: accent(for: window, appName: appName),
                    kind: kind(for: window, appName: appName)
                )
            )
        }
        return result
    }

    private static func icon(for window: WindowItem) -> NSImage? {
        let running = NSRunningApplication(processIdentifier: window.pid)
        let path = running?.bundleURL?.path

        if let path {
            if let cached = iconCache[path] {
                return cached
            }
            let icon = NSWorkspace.shared.icon(forFile: path)
            if icon.size.width > 0, icon.size.height > 0 {
                iconCache[path] = icon
                return icon
            }
        }

        if let icon = running?.icon, icon.size.width > 0, icon.size.height > 0 {
            return icon
        }
        return nil
    }

    private static func kind(for window: WindowItem, appName: String) -> SwitcherCard.Kind {
        let bundle = (window.bundleID ?? "").lowercased()
        let name = appName.lowercased()

        if bundle == "com.microsoft.vscode"
            || bundle.contains("cursor")
            || bundle == "com.apple.dt.xcode"
            || name.contains("code") {
            return .code
        }
        if bundle.contains("edgemac")
            || bundle.contains("chrome")
            || bundle.contains("firefox")
            || bundle.contains("safari")
            || bundle.contains("brave")
            || bundle.contains("thebrowser")
            || name.contains("edge")
            || name.contains("chrome") {
            return .browser
        }
        if name.contains("像塑")
            || name.contains("douyin ar")
            || bundle.contains("douyin") {
            return .xangsu
        }
        if bundle == "com.apple.terminal"
            || bundle.contains("iterm")
            || bundle.contains("warp")
            || bundle.contains("ghostty")
            || bundle.contains("alacritty")
            || name.contains("terminal") {
            return .terminal
        }
        return .generic
    }

    private static func accent(for window: WindowItem, appName: String) -> NSColor {
        switch kind(for: window, appName: appName) {
        case .code:
            return NSColor(srgbRed: 0.23, green: 0.51, blue: 0.96, alpha: 1)
        case .browser:
            return NSColor(srgbRed: 0.05, green: 0.65, blue: 0.91, alpha: 1)
        case .xangsu:
            return NSColor(srgbRed: 0.55, green: 0.36, blue: 0.96, alpha: 1)
        case .terminal:
            return NSColor(srgbRed: 0.06, green: 0.72, blue: 0.51, alpha: 1)
        case .generic:
            let seed = (window.bundleID ?? appName).utf8.reduce(UInt64(5381)) {
                ($0 &* 33) &+ UInt64($1)
            }
            let hue = CGFloat(seed % 360) / 360
            return NSColor(hue: hue, saturation: 0.55, brightness: 0.90, alpha: 1)
                .usingColorSpace(.sRGB) ?? .systemBlue
        }
    }
}

// MARK: - 后台窗口缓存

/// 预刷新 + 打开时先用缓存。所有属性只在主线程读写；快照与排序在私有串行队列。
final class WindowCache {
    private let queue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.windows",
        qos: .userInitiated
    )
    private let mru: MRUStore
    private var scope: SwitcherScope
    private var windows: [WindowItem] = []
    private var generation = 0
    private var refreshing = false
    private var needsRefresh = false
    private var pendingCompletions: [() -> Void] = []
    private var lastDiagnostics: [String] = []

    init(mru: MRUStore, scope: SwitcherScope) {
        self.mru = mru
        self.scope = scope
    }

    func updateScope(_ scope: SwitcherScope) {
        guard scope != self.scope else { return }
        self.scope = scope
        generation += 1
        refresh()
    }

    /// 后台刷新；没有辅助功能权限时直接跳过，不触碰 AX。
    func refresh(completion: (() -> Void)? = nil) {
        guard AXIsProcessTrusted() else {
            completion?()
            return
        }

        if let completion {
            pendingCompletions.append(completion)
        }
        if refreshing {
            needsRefresh = true
            return
        }

        refreshing = true
        startRefresh()
    }

    func cachedWindows() -> [WindowItem] {
        windows
    }

    func cards(config: SwitcherConfig) -> [SwitcherCard] {
        WindowCardFactory.cards(from: windows, config: config)
    }

    private func startRefresh() {
        let requestedScope = scope
        let requestedGeneration = generation
        let mruKeys = mru.keys

        queue.async { [weak self] in
            guard let self else { return }
            let snapshot = WindowEnumerator.snapshot()
            let ordered = WindowOrdering.order(
                snapshot.windows,
                frontmostPID: snapshot.frontmostPID,
                focusedWindowID: snapshot.focusedWindowID,
                mruKeys: mruKeys,
                scope: requestedScope
            )

            DispatchQueue.main.async {
                if requestedGeneration == self.generation {
                    self.windows = ordered
                    if snapshot.diagnostics != self.lastDiagnostics {
                        self.lastDiagnostics = snapshot.diagnostics
                        for diagnostic in snapshot.diagnostics {
                            AppLog.warn("窗口枚举: \(diagnostic)")
                        }
                    }
                }

                if self.needsRefresh {
                    self.needsRefresh = false
                    self.startRefresh()
                    return
                }

                self.refreshing = false
                let completions = self.pendingCompletions
                self.pendingCompletions = []
                for completion in completions {
                    completion()
                }
            }
        }
    }
}