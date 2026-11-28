import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct PermissionStatus: Equatable, Codable, Sendable {
    public var accessibility: Bool
    public var screenRecording: Bool

    public init(accessibility: Bool, screenRecording: Bool) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
    }
}

/// 系统设置里对应的隐私面板。仅用于打开面板，不写 TCC、不 sudo。
public enum SettingsAnchor: String, Sendable {
    case accessibility = "Privacy_Accessibility"
    case screenRecording = "Privacy_ScreenCapture"

    public var urlString: String {
        "x-apple.systempreferences:com.apple.preference.security?\(rawValue)"
    }
}

/// 只读查询系统授权状态；授权按钮只触发系统自己的弹窗。
public enum Permissions {
    public static func status() -> PermissionStatus {
        PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            screenRecording: CGPreflightScreenCaptureAccess()
        )
    }

    /// 弹出系统的辅助功能授权提示；返回查询时刻是否已授权。
    @discardableResult
    public static func promptAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 触发系统的屏幕录制授权请求；返回当前是否已授权。
    @discardableResult
    public static func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// 打开系统设置里对应的隐私面板。
    public static func openSettings(anchor: SettingsAnchor = .accessibility) {
        guard let url = URL(string: anchor.urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}