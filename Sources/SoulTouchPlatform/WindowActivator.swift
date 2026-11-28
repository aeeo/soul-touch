import SoulTouchCore
import CMultitouchShim
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct ActivationResult: Equatable, Sendable {
    public var success: Bool
    public var requestedWindowID: UInt32
    public var focusedWindowID: UInt32?
    public var attempts: Int
    public var message: String

    public init(
        success: Bool,
        requestedWindowID: UInt32,
        focusedWindowID: UInt32? = nil,
        attempts: Int = 0,
        message: String = ""
    ) {
        self.success = success
        self.requestedWindowID = requestedWindowID
        self.focusedWindowID = focusedWindowID
        self.attempts = attempts
        self.message = message
    }
}

/// 激活指定窗口：只操作目标窗口与目标 App，不移动 / 缩放 / raise 其他窗口。
public enum WindowActivator {
    public static func activate(_ window: WindowItem) -> ActivationResult {
        guard AXIsProcessTrusted() else {
            return ActivationResult(
                success: false,
                requestedWindowID: window.id,
                message: "Accessibility permission is not granted; cannot activate windows."
            )
        }
        guard soultouch_ax_window_id_available() else {
            return ActivationResult(
                success: false,
                requestedWindowID: window.id,
                message: "Private _AXUIElementGetWindow is unavailable; cannot map AX windows to CGWindowID."
            )
        }
        guard let runningApp = NSRunningApplication(processIdentifier: window.pid) else {
            return ActivationResult(
                success: false,
                requestedWindowID: window.id,
                message: "Application for pid \(window.pid) is not running."
            )
        }

        let retryDelays: [TimeInterval] = [0.06, 0.15, 0.15]
        var attempts = 0
        var lastFocused: UInt32?
        var lastMessage = ""

        for delay in retryDelays {
            attempts += 1
            if let element = WindowEnumerator.axWindowElement(pid: window.pid, windowID: window.id) {
                unminimize(element)
                _ = runningApp.unhide()
                _ = runningApp.activate(options: [])
                let appElement = WindowEnumerator.applicationElement(pid: window.pid)
                _ = AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                _ = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
                _ = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
                _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                lastMessage = "Requested activation of CGWindowID \(window.id)."
            } else {
                lastMessage = "AX window \(window.id) was not found for pid \(window.pid)."
            }

            Thread.sleep(forTimeInterval: delay)
            if let focused = WindowEnumerator.focusedWindowID(pid: window.pid) {
                lastFocused = focused
            }
            if lastFocused == window.id {
                return ActivationResult(
                    success: true,
                    requestedWindowID: window.id,
                    focusedWindowID: lastFocused,
                    attempts: attempts,
                    message: "CGWindowID \(window.id) is focused."
                )
            }
        }

        if let lastFocused {
            lastMessage = "Focused window is \(lastFocused) instead of \(window.id) after \(attempts) attempts."
        } else {
            lastMessage += " Focus could not be verified after \(attempts) attempts."
        }
        return ActivationResult(
            success: false,
            requestedWindowID: window.id,
            focusedWindowID: lastFocused,
            attempts: attempts,
            message: lastMessage
        )
    }

    private static func unminimize(_ element: AXUIElement) {
        guard let value = WindowEnumerator.copyAttribute(element, kAXMinimizedAttribute),
              (value as? NSNumber)?.boolValue == true else {
            return
        }
        _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }
}