import Carbon
import XCTest
@testable import SoulTouchApp

final class PanelHotKeyTests: XCTestCase {
    func testDefaultShortcutAndConflictTitle() {
        // 默认键位：⌃⌥T（keyCode 17 = kVK_ANSI_T），不依赖辅助功能权限。
        XCTAssertEqual(PanelHotKey.keyCode, 17)
        XCTAssertEqual(PanelHotKey.modifiers, UInt32(controlKey | optionKey))
        XCTAssertEqual(PanelHotKey.display, "⌃⌥T")

        // 注册成功：菜单第一项保持原样。
        XCTAssertEqual(
            PanelHotKey.menuTitle(version: "1.2.3", registration: .registered),
            "SoulTouch 1.2.3"
        )

        // 被占用（OSStatus 非 0）或状态码为 0 但引用为空：都补「· 快捷键被占用」。
        XCTAssertEqual(
            PanelHotKey.menuTitle(version: "1.2.3", registration: .failed(-1)),
            "SoulTouch 1.2.3 · 快捷键被占用"
        )
        XCTAssertEqual(
            PanelHotKey.menuTitle(
                version: "1.2.3",
                registration: .init(status: noErr, hasReference: false)
            ),
            "SoulTouch 1.2.3 · 快捷键被占用"
        )
    }
}