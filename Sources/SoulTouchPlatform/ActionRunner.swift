import SoulTouchCore
import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation

public enum ActionRunnerError: Error, Equatable, CustomStringConvertible {
    case invalidShortcut(String)
    case secureInput
    case accessibilityNotTrusted
    case unsupportedSystemAction(String)
    case appNotFound(String)
    case appActivationFailed(String)
    case appLaunchFailed(String)
    case invalidURL(String)
    case openURLFailed(String)
    case executableNotFound(String)
    case processLaunchFailed(String)
    case unsupportedAction(String)

    public var description: String {
        switch self {
        case .invalidShortcut(let detail):
            return "快捷键无效：\(detail)"
        case .secureInput:
            return "安全输入已开启，跳过合成快捷键"
        case .accessibilityNotTrusted:
            return "辅助功能未授权，无法合成快捷键"
        case .unsupportedSystemAction(let name):
            return "未知系统动作：\(name)"
        case .appNotFound(let bundleId):
            return "找不到 App：\(bundleId)"
        case .appActivationFailed(let bundleId):
            return "激活 App 失败：\(bundleId)"
        case .appLaunchFailed(let detail):
            return "启动 App 失败：\(detail)"
        case .invalidURL(let value):
            return "URL 无效：\(value)"
        case .openURLFailed(let value):
            return "打开 URL 失败：\(value)"
        case .executableNotFound(let program):
            return "找不到可执行文件：\(program)"
        case .processLaunchFailed(let detail):
            return "启动进程失败：\(detail)"
        case .unsupportedAction(let name):
            return "不支持的动作：\(name)"
        }
    }
}

/// 手势动作执行器。主线程负责 AppKit / CGEvent，`run` 进程放后台队列。
/// completion 始终回调到主线程；失败会通过 logger 记录。
public final class ActionRunner {
    public typealias Completion = (Result<Void, ActionRunnerError>) -> Void

    private let log: (String) -> Void
    private let processQueue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.action-runner",
        qos: .userInitiated
    )
    private let processLock = NSLock()
    private var processes: [Process] = []

    public init(log: @escaping (String) -> Void = { message in
        FileHandle.standardError.write(Data(("action: " + message + "\n").utf8))
    }) {
        self.log = log
    }

    public func run(
        _ action: GestureAction,
        completion: @escaping Completion = { _ in }
    ) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.run(action, completion: completion)
            }
            return
        }

        switch action {
        case .shortcut(let keys):
            do {
                let shortcut = try ShortcutParser.parse(keys)
                runShortcut(shortcut, completion: completion)
            } catch {
                finish(.failure(.invalidShortcut("\(error)")), completion: completion)
            }

        case .system(let name):
            runSystem(name, completion: completion)

        case .app(let bundleId):
            runApp(bundleId, completion: completion)

        case .url(let value):
            runURL(value, completion: completion)

        case .run(let program, let args):
            runProcess(program: program, args: args, completion: completion)

        case .switcher:
            finish(.failure(.unsupportedAction("switcher")), completion: completion)
        }
    }

    // MARK: - Shortcut / system

    private func runSystem(_ name: String, completion: @escaping Completion) {
        guard let action = SystemActionCatalog.action(id: name) else {
            finish(.failure(.unsupportedSystemAction(name)), completion: completion)
            return
        }

        switch action.kind {
        case .shortcut:
            guard let keys = action.keys else {
                finish(.failure(.unsupportedSystemAction(name)), completion: completion)
                return
            }
            do {
                let shortcut = try ShortcutParser.parse(keys)
                runShortcut(shortcut, completion: completion)
            } catch {
                finish(.failure(.invalidShortcut("\(error)")), completion: completion)
            }
        case .media:
            guard let key = action.mediaKey else {
                finish(.failure(.unsupportedSystemAction(name)), completion: completion)
                return
            }
            runMediaKey(key, completion: completion)
        case .app:
            guard let bundleId = action.bundleId else {
                finish(.failure(.unsupportedSystemAction(name)), completion: completion)
                return
            }
            runApp(bundleId, completion: completion)
        case .run:
            guard let program = action.program else {
                finish(.failure(.unsupportedSystemAction(name)), completion: completion)
                return
            }
            runProcess(program: program, args: action.args, completion: completion)
        }
    }

    /// 媒体/亮度键走 NX_SYSDEFINED（subtype 8），不需要键码映射。
    /// 和快捷键一样需要辅助功能才能投递到 HID 事件流。
    private func runMediaKey(_ key: Int32, completion: @escaping Completion) {
        guard AXIsProcessTrusted() else {
            finish(.failure(.accessibilityNotTrusted), completion: completion)
            return
        }

        func post(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | (down ? 0xa00 : 0xb00))
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ) else { return }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
        post(down: true)
        post(down: false)
        completion(.success(()))
    }

    private func runShortcut(_ shortcut: ParsedShortcut, completion: @escaping Completion) {
        guard !IsSecureEventInputEnabled() else {
            finish(.failure(.secureInput), completion: completion)
            return
        }
        guard AXIsProcessTrusted() else {
            finish(.failure(.accessibilityNotTrusted), completion: completion)
            return
        }
        guard let keyCode = Self.keyCode(for: shortcut.key) else {
            finish(
                .failure(.invalidShortcut("无法映射主键")),
                completion: completion
            )
            return
        }

        var flags = Self.flags(for: shortcut.modifiers)
        // "+" 是通过 Shift+= 产生的；未显式写 shift 时也补上，避免发送成 "="。
        if shortcut.key == .symbol("+") {
            flags.insert(.maskShift)
        }

        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(
                  keyboardEventSource: source,
                  virtualKey: keyCode,
                  keyDown: true
              ),
              let keyUp = CGEvent(
                  keyboardEventSource: source,
                  virtualKey: keyCode,
                  keyDown: false
              ) else {
            finish(
                .failure(.invalidShortcut("无法创建键盘事件")),
                completion: completion
            )
            return
        }

        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        completion(.success(()))
    }

    private static func flags(for modifiers: ShortcutModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }

    private static func keyCode(for key: ShortcutKey) -> CGKeyCode? {
        switch key {
        case .letter(let character):
            switch character {
            case "a": return 0
            case "s": return 1
            case "d": return 2
            case "f": return 3
            case "h": return 4
            case "g": return 5
            case "z": return 6
            case "x": return 7
            case "c": return 8
            case "v": return 9
            case "b": return 11
            case "q": return 12
            case "w": return 13
            case "e": return 14
            case "r": return 15
            case "y": return 16
            case "t": return 17
            case "o": return 31
            case "u": return 32
            case "i": return 34
            case "p": return 35
            case "l": return 37
            case "j": return 38
            case "k": return 40
            case "n": return 45
            case "m": return 46
            default: return nil
            }

        case .digit(let digit):
            switch digit {
            case 0: return 29
            case 1: return 18
            case 2: return 19
            case 3: return 20
            case 4: return 21
            case 5: return 23
            case 6: return 22
            case 7: return 26
            case 8: return 28
            case 9: return 25
            default: return nil
            }

        case .function(let number):
            switch number {
            case 1: return 122
            case 2: return 120
            case 3: return 99
            case 4: return 118
            case 5: return 96
            case 6: return 97
            case 7: return 98
            case 8: return 100
            case 9: return 101
            case 10: return 109
            case 11: return 103
            case 12: return 111
            default: return nil
            }

        case .space: return 49
        case .returnKey: return 36
        case .escape: return 53
        case .tab: return 48
        case .delete: return 51
        case .forwardDelete: return 117
        case .leftArrow: return 123
        case .rightArrow: return 124
        case .upArrow: return 126
        case .downArrow: return 125

        case .symbol(let symbol):
            switch symbol {
            case "-": return 27
            case "=": return 24
            case "+": return 24
            case "[": return 33
            case "]": return 30
            case ";": return 41
            case "'": return 39
            case ",": return 43
            case ".": return 47
            case "/": return 44
            case "\\": return 42
            case "`": return 50
            default: return nil
            }
        }
    }

    // MARK: - App / URL

    private func runApp(_ bundleId: String, completion: @escaping Completion) {
        guard !bundleId.isEmpty else {
            finish(.failure(.appNotFound(bundleId)), completion: completion)
            return
        }

        if let app = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleId)
            .first(where: { !$0.isTerminated }) {
            app.unhide()
            guard app.activate() else {
                finish(.failure(.appActivationFailed(bundleId)), completion: completion)
                return
            }
            completion(.success(()))
            return
        }

        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            finish(.failure(.appNotFound(bundleId)), completion: completion)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(
            at: url,
            configuration: configuration
        ) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.finish(
                        .failure(.appLaunchFailed("\(bundleId): \(error.localizedDescription)")),
                        completion: completion
                    )
                } else {
                    completion(.success(()))
                }
            }
        }
    }

    private func runURL(_ value: String, completion: @escaping Completion) {
        guard let url = URL(string: value) else {
            finish(.failure(.invalidURL(value)), completion: completion)
            return
        }
        guard NSWorkspace.shared.open(url) else {
            finish(.failure(.openURLFailed(value)), completion: completion)
            return
        }
        completion(.success(()))
    }

    // MARK: - Process

    private func runProcess(
        program: String,
        args: [String],
        completion: @escaping Completion
    ) {
        let expanded = (program as NSString).expandingTildeInPath
        guard FileManager.default.isExecutableFile(atPath: expanded) else {
            finish(.failure(.executableNotFound(program)), completion: completion)
            return
        }

        processQueue.async { [weak self] in
            guard let self else { return }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: expanded)
            process.arguments = args
            process.terminationHandler = { [weak self] _ in
                self?.removeTerminatedProcesses()
            }

            self.retain(process)
            do {
                try process.run()
                DispatchQueue.main.async {
                    completion(.success(()))
                }
            } catch {
                self.remove(process)
                DispatchQueue.main.async {
                    self.finish(
                        .failure(.processLaunchFailed(
                            "\(program): \(error.localizedDescription)"
                        )),
                        completion: completion
                    )
                }
            }
        }
    }

    private func retain(_ process: Process) {
        processLock.lock()
        processes.append(process)
        processLock.unlock()
    }

    private func remove(_ process: Process) {
        processLock.lock()
        processes.removeAll { $0 === process }
        processLock.unlock()
    }

    private func removeTerminatedProcesses() {
        processLock.lock()
        processes.removeAll { !$0.isRunning }
        processLock.unlock()
    }

    // MARK: - Result

    private func finish(
        _ result: Result<Void, ActionRunnerError>,
        completion: @escaping Completion
    ) {
        if case .failure(let error) = result {
            log("动作失败：\(error.description)")
        }
        completion(result)
    }
}
