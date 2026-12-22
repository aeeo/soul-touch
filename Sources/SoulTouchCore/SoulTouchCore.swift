import Foundation

/// 纯逻辑层。这里不 import AppKit / ApplicationServices，保证 `swift test`
/// 可以在没有窗口服务器和触控板的环境里跑。
public enum SoulTouchCore {
    public static let version = "0.1.1"
}
