import SoulTouchCore
import AppKit
import ApplicationServices
import CMultitouchShim
import CoreGraphics
import Foundation

public struct WindowSnapshot: Equatable, Sendable {
    /// 按 CGWindowList 的前后顺序（front-to-back）。
    public var windows: [WindowItem]
    public var frontmostPID: Int32
    public var frontmostAppName: String
    public var focusedWindowID: UInt32?
    public var diagnostics: [String]

    public init(
        windows: [WindowItem] = [],
        frontmostPID: Int32 = 0,
        frontmostAppName: String = "",
        focusedWindowID: UInt32? = nil,
        diagnostics: [String] = []
    ) {
        self.windows = windows
        self.frontmostPID = frontmostPID
        self.frontmostAppName = frontmostAppName
        self.focusedWindowID = focusedWindowID
        self.diagnostics = diagnostics
    }
}

struct AXWindowInfo {
    var element: AXUIElement
    var windowID: CGWindowID
    var title: String?
    var isMinimized: Bool
    var subrole: String?
}

/// 只读窗口枚举：CGWindowList 提供 pid / 位置 / 前后顺序，
/// Accessibility 提供标题、最小化状态和精确的 CGWindowID 映射。
/// 任何一步失败都写 diagnostics 并降级，不 move / resize / raise 窗口。
public enum WindowEnumerator {
    public static func snapshot() -> WindowSnapshot {
        var diagnostics: [String] = []

        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let frontmostPID = frontmostApp?.processIdentifier ?? 0
        let frontmostAppName = frontmostApp?.localizedName
            ?? frontmostApp?.bundleIdentifier
            ?? ""

        var runningApps: [Int32: NSRunningApplication] = [:]
        func runningApp(_ pid: Int32) -> NSRunningApplication? {
            if let cached = runningApps[pid] { return cached }
            let app = NSRunningApplication(processIdentifier: pid)
            if let app { runningApps[pid] = app }
            return app
        }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawWindows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            diagnostics.append("CGWindowListCopyWindowInfo returned no data.")
            return WindowSnapshot(
                frontmostPID: frontmostPID,
                frontmostAppName: frontmostAppName,
                diagnostics: diagnostics
            )
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        var records: [CGWindowRecord] = []
        records.reserveCapacity(rawWindows.count)
        for raw in rawWindows {
            guard let record = CGWindowRecord(dictionary: raw) else { continue }
            guard record.layer == 0, record.alpha > 0 else { continue }
            guard record.pid != selfPID else { continue }
            guard record.bounds.width >= 100, record.bounds.height >= 80 else { continue }
            let ownerApp = runningApp(record.pid)
            let ownerName = ownerApp?.localizedName ?? record.ownerName
            guard !isSystemOwner(ownerName) else { continue }
            records.append(record)
        }

        let axTrusted = AXIsProcessTrusted()
        let axAvailable = axTrusted && soultouch_ax_window_id_available()
        var axByPID: [Int32: [CGWindowID: AXWindowInfo]] = [:]
        var axFailedPIDs = Set<Int32>()

        if !axTrusted {
            diagnostics.append("Accessibility not authorized; titles and minimized state fall back to CGWindow metadata.")
        } else if !soultouch_ax_window_id_available() {
            diagnostics.append("Private _AXUIElementGetWindow unavailable; cannot map AX windows to CGWindowID.")
        } else {
            for pid in Set(records.map(\.pid)).sorted() {
                let result = axWindows(pid: pid)
                if let failure = result.failure {
                    axFailedPIDs.insert(pid)
                    let name = runningApp(pid)?.localizedName ?? "pid \(pid)"
                    diagnostics.append("AX window enumeration failed for \(name) (pid \(pid)): \(failure)")
                    continue
                }
                for info in result.windows where info.subrole == (kAXStandardWindowSubrole as String) {
                    guard axByPID[pid]?[info.windowID] == nil else { continue }
                    axByPID[pid, default: [:]][info.windowID] = info
                }
            }
        }

        var windows: [WindowItem] = []
        var seenIDs = Set<CGWindowID>()
        var skippedWithoutAX = 0
        windows.reserveCapacity(records.count)
        for record in records where seenIDs.insert(record.id).inserted {
            let app = runningApp(record.pid)
            let appName = app?.localizedName ?? record.ownerName
            let axInfo = axByPID[record.pid]?[record.id]
            // AX 可用且这个 App 的窗口枚举成功时，没有 AX standard 对应的 CG 窗口
            // 多半是隐藏 helper / 离屏窗口；放进切换器会变成没有标题的空白卡片。
            if axInfo == nil, axAvailable, !axFailedPIDs.contains(record.pid) {
                skippedWithoutAX += 1
                continue
            }
            windows.append(
                WindowItem(
                    id: record.id,
                    pid: record.pid,
                    appName: appName,
                    bundleID: app?.bundleIdentifier,
                    title: firstNonEmpty(axInfo?.title, record.name, appName),
                    isMinimized: axInfo?.isMinimized ?? false,
                    isOnScreen: record.isOnScreen
                )
            )
        }

        if skippedWithoutAX > 0 {
            diagnostics.append("Skipped \(skippedWithoutAX) CG window(s) without an AX standard window.")
        }
        let focusedWindowID = axAvailable && frontmostPID != 0
            ? focusedWindowID(pid: frontmostPID)
            : nil

        return WindowSnapshot(
            windows: windows,
            frontmostPID: frontmostPID,
            frontmostAppName: frontmostAppName,
            focusedWindowID: focusedWindowID,
            diagnostics: diagnostics
        )
    }

    /// 某个 App 当前聚焦窗口的 CGWindowID；AX 不可用时返回 nil。
    public static func focusedWindowID(pid: Int32) -> UInt32? {
        guard AXIsProcessTrusted(), soultouch_ax_window_id_available() else { return nil }
        let app = applicationElement(pid: pid)
        guard let raw = copyAttribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        let element = unsafeBitCast(raw, to: AXUIElement.self)
        return windowID(for: element)
    }

    private static func windowID(for element: AXUIElement) -> CGWindowID? {
        var windowID: CGWindowID = 0
        guard soultouch_ax_window_id(element, &windowID) == 0, windowID != 0 else {
            return nil
        }
        return windowID
    }

    // MARK: - AX helpers（同模块内 WindowActivator 复用）

    static func applicationElement(pid: Int32) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
        return app
    }

    static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    static func axWindows(pid: Int32) -> (windows: [AXWindowInfo], failure: String?) {
        guard soultouch_ax_window_id_available() else {
            return ([], "private _AXUIElementGetWindow unavailable")
        }
        let app = applicationElement(pid: pid)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        guard error == .success else {
            return ([], "AXError \(error.rawValue)")
        }
        guard let elements = value as? [AXUIElement] else {
            return ([], "kAXWindowsAttribute had unexpected type")
        }

        var result: [AXWindowInfo] = []
        result.reserveCapacity(elements.count)
        for element in elements {
            guard let windowID = windowID(for: element) else { continue }
            let title = copyAttribute(element, kAXTitleAttribute) as? String
            let isMinimized = (copyAttribute(element, kAXMinimizedAttribute) as? NSNumber)?.boolValue ?? false
            let subrole = copyAttribute(element, kAXSubroleAttribute) as? String
            result.append(
                AXWindowInfo(
                    element: element,
                    windowID: windowID,
                    title: title,
                    isMinimized: isMinimized,
                    subrole: subrole
                )
            )
        }
        return (result, nil)
    }

    static func axWindowElement(pid: Int32, windowID: UInt32) -> AXUIElement? {
        guard AXIsProcessTrusted(), soultouch_ax_window_id_available() else { return nil }
        let app = applicationElement(pid: pid)
        guard let raw = copyAttribute(app, kAXWindowsAttribute),
              let elements = raw as? [AXUIElement] else {
            return nil
        }
        let target = CGWindowID(windowID)
        for element in elements {
            if self.windowID(for: element) == target { return element }
        }
        return nil
    }

    // MARK: - 过滤

    private static let systemOwners: Set<String> = [
        "window server",
        "dock",
        "control center",
        "notification center",
        "systemuiserver",
        "spotlight",
        "windowmanager",
        "wallpaper",
        "loginwindow",
    ]

    private static func isSystemOwner(_ name: String) -> Bool {
        systemOwners.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    fileprivate static func firstNonEmpty(_ values: String?...) -> String {
        for value in values {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return ""
    }
}

private struct CGWindowRecord {
    var id: CGWindowID
    var pid: Int32
    var ownerName: String
    var name: String?
    var layer: Int
    var alpha: Double
    var bounds: CGRect
    var isOnScreen: Bool

    init?(dictionary: [String: Any]) {
        guard let idNumber = dictionary[kCGWindowNumber as String] as? NSNumber,
              let pidNumber = dictionary[kCGWindowOwnerPID as String] as? NSNumber,
              let boundsDictionary = dictionary[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary) else {
            return nil
        }
        id = idNumber.uint32Value
        pid = pidNumber.int32Value
        ownerName = dictionary[kCGWindowOwnerName as String] as? String ?? ""
        name = dictionary[kCGWindowName as String] as? String
        layer = (dictionary[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        alpha = (dictionary[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
        self.bounds = bounds
        isOnScreen = (dictionary[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
    }
}