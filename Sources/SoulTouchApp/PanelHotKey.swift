import Carbon
import Foundation

/// 控制面板全局热键的规格与提示文案。
///
/// 纯逻辑：只描述默认键位、注册结果与菜单文案，不碰 Carbon 事件循环，
/// 让单测能在不开窗口、不注册系统热键的情况下核对映射。
enum PanelHotKey {
    /// `⌃⌥T`：keyCode 17 是 kVK_ANSI_T，修饰键是 Control + Option。
    static let keyCode: UInt32 = UInt32(kVK_ANSI_T)
    static let modifiers: UInt32 = UInt32(controlKey | optionKey)
    static let display = "⌃⌥T"
    static let occupiedSuffix = " · 快捷键被占用"

    /// `RegisterEventHotKey` 的结果：状态码与是否拿到引用都算数。
    struct Registration: Equatable {
        let status: OSStatus
        let hasReference: Bool

        var isRegistered: Bool { status == noErr && hasReference }

        static let registered = Registration(status: noErr, hasReference: true)
        static func failed(_ status: OSStatus) -> Registration {
            Registration(status: status, hasReference: false)
        }
    }

    /// 菜单第一项：注册失败或引用为空时补「· 快捷键被占用」，入口本身仍可用。
    static func menuTitle(version: String, registration: Registration?) -> String {
        let base = "SoulTouch \(version)"
        guard let registration, !registration.isRegistered else { return base }
        return base + occupiedSuffix
    }
}

/// Carbon 热键回调不能捕获上下文；用单例把事件转给当前控制器。
private final class PanelHotKeyBridge {
    static let shared = PanelHotKeyBridge()
    var onPressed: (() -> Void)?
}

/// 用 Carbon `RegisterEventHotKey` 注册 `⌃⌥T`：不需要辅助功能权限，也不装事件 tap。
/// 注册失败不静默，状态交给菜单展示；面板开关由 `onPressed` 接到 AppDelegate。
@MainActor
final class PanelHotKeyController {
    private static let hotKeyID: UInt32 = 1
    private static let signature = OSType(0x534F5554) // 'SOUT'

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private(set) var registration: PanelHotKey.Registration?

    var isRegistered: Bool { registration?.isRegistered == true }

    func install(onPressed: @escaping () -> Void) {
        PanelHotKeyBridge.shared.onPressed = onPressed

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr,
                      hotKeyID.signature == PanelHotKeyController.signature,
                      hotKeyID.id == PanelHotKeyController.hotKeyID else {
                    return OSStatus(eventNotHandledErr)
                }
                DispatchQueue.main.async {
                    PanelHotKeyBridge.shared.onPressed?()
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &handlerRef
        )

        guard handlerStatus == noErr else {
            registration = .failed(handlerStatus)
            return
        }

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(
            signature: PanelHotKeyController.signature,
            id: PanelHotKeyController.hotKeyID
        )
        let status = RegisterEventHotKey(
            PanelHotKey.keyCode,
            PanelHotKey.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            UInt32(kEventHotKeyExclusive),
            &ref
        )
        let outcome = PanelHotKey.Registration(status: status, hasReference: ref != nil)
        if outcome.isRegistered {
            hotKeyRef = ref
        } else if let ref {
            // 状态码失败却给了引用：不留下半注册的热键。
            UnregisterEventHotKey(ref)
        }
        registration = outcome
    }

    func uninstall() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
        handlerRef = nil
        PanelHotKeyBridge.shared.onPressed = nil
    }
}
