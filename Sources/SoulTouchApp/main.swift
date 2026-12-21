import SoulTouchCore
import SoulTouchPlatform
import AppKit
import CMultitouchShim
import Darwin
import Foundation
import ServiceManagement
import SwiftUI

setvbuf(stdout, nil, _IONBF, 0)

private let printer = FramePrinter()

private func handleFrame(_ context: UnsafeMutableRawPointer?,
                         _ deviceID: Int32,
                         _ fingers: UnsafePointer<SoulTouchFinger>?,
                         _ count: Int32,
                         _ timestamp: Double,
                         _ frame: Int32) {
    guard let fingers, count > 0 else { return }
    let buffer = UnsafeBufferPointer(start: fingers, count: Int(count))
    printer.handle(deviceID: deviceID, fingers: Array(buffer), frame: frame)
}

private final class FramePrinter {
    private let lock = NSLock()
    private var lastPrint: TimeInterval = 0
    private var lastCount = -1

    func handle(deviceID: Int32, fingers: [SoulTouchFinger], frame: Int32) {
        lock.lock()
        defer { lock.unlock() }

        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPrint < 0.08 && fingers.count == lastCount {
            return
        }
        lastPrint = now
        lastCount = fingers.count

        var states: [Int32: Int] = [:]
        for finger in fingers {
            states[finger.state, default: 0] += 1
        }
        let stateSummary = states
            .sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value)" }
            .joined(separator: ",")

        var line = String(format: "dev=%d frame=%d count=%d states=[%@]", deviceID, frame, fingers.count, stateSummary)
        for finger in fingers.prefix(8) {
            line += String(
                format: " [id=%d s=%d x=%.4f y=%.4f p=%.4f t=%.4f]",
                Int(finger.identifier),
                Int(finger.state),
                finger.x,
                finger.y,
                finger.pressure,
                finger.total
            )
        }
        writeLine(line)
    }

    func writeLine(_ line: String) {
        FileHandle.standardOutput.write((line + "\n").data(using: .utf8)!)
    }
}

private func lastError() -> String {
    guard let pointer = soultouch_mt_last_error() else { return "unknown" }
    return String(cString: pointer)
}

private func printUsage() {
    print("""
    SoulTouch \(SoulTouchCore.version)

    Usage:
      SoulTouch                    启动菜单栏 App（单实例）
      SoulTouch --panel            启动并直接打开控制面板
      SoulTouch --request-permissions
                                 启动 App 并请求辅助功能与屏幕录制授权（安装后首次登记用）
                                 组合形式为 --request-permissions --panel；请求完 App 继续常驻
      SoulTouch doctor [--json] [--snapshot <file>]
                                 检查 MultitouchSupport、设备与系统手势冲突诊断
                                 --snapshot 用注入快照代替真实读取（对照测试用）
      SoulTouch doctor --press-watch  验证系统按压阶段与同时触点数（只读）
      SoulTouch preferences [--json] [--save <file>] [--diff <file>]
                                 只读系统手势设置快照；--save 存基线，--diff 与基线比较变化
                                 用于「改一个系统设置 → 再读 → 看哪个键变了」的人工对照
      SoulTouch doctor --watch     实时打印触控板原始帧（Ctrl-C 结束）
      SoulTouch selftest [--json]  用合成触摸帧自检手势状态机
      SoulTouch actions [--json]   列出系统动作目录（与原生面板同源）
      SoulTouch validate <file> [--json]
                                 用 Swift 校验器检查一份配置（与 MCP 的 JS 镜像对照）
      SoulTouch windows [--json] [--scope appFirst|space|appOnly]
                                 列出当前窗口（按 scope 排序）
      SoulTouch focused [--json]   输出前台 App 与聚焦窗口 ID
      SoulTouch activate <windowID> [--json]
                                 激活指定窗口（只操作目标窗口）
      SoulTouch preview [--render <path>] [--wrap] [--selected <n>] [--scroll windows|selector]
                      [--position top|center|bottom] [--thumbnails] [--wait <seconds>]
                                 用真实窗口显示/渲染切换器，不激活窗口
                                 --render 默认 build/switcher-live.png（2x）
                                 --selected 选中下标（0 起），默认 0
                                 --scroll 滚动语义，默认 windows
                                 --position 出现位置，默认 center
                                 --thumbnails 抓取真实窗口缩略图（需屏幕录制权限）
                                 --backdrop <图片> 仅离屏预览：垫一张桌面图，玻璃区域做高斯模糊
                                 --wait 等待抓图秒数，默认 2
      SoulTouch demo [--render <path>] [--wrap] [--selected <n>] [--scroll windows|selector]
                      [--position top|center|bottom]
                                 窗口切换器 Demo；无 --render 时显示 6 秒
                                 --render 默认 build/switcher-demo.png
                                 --wrap 环形胶片，默认线性不环绕
                                 --selected 选中下标（0 起），默认 1
                                 --scroll 滚动语义，默认 windows
                                 --position 出现位置，默认 center
                                 --backdrop <图片> 仅离屏预览：垫一张桌面图
      SoulTouch trackpad [--render <path>]
                                 用合成触点离屏渲染触摸板可视化样张
                                 --render 默认 build/trackpad-demo.png（2x）
      SoulTouch panel [--render <path> | --demo] [--live] [--heatmap] [--focus zone:<id>|gesture:<id>] [--appearance light|dark] [--size 1120x800] [--demo-conflicts] [--sheet system-gestures]
                                 离屏渲染原生单页面板（默认只显示布局）
                                 --render 默认 build/panel.png（2x）
                                 --live 叠加一帧合成触摸；--heatmap 叠加近 30 天热力图
                                 --size 渲染尺寸，用于核对窗口缩放（最小 940x660）
      SoulTouch --help
    """)
}

/// 离屏预览用的桌面底图。只影响 `--render` 产出的 PNG，真实面板不用它。
private var previewBackdrop: NSImage?

private func loadPreviewBackdrop(_ arguments: [String]) -> NSImage? {
    guard let flag = arguments.firstIndex(of: "--backdrop") else { return nil }
    let valueIndex = flag + 1
    guard valueIndex < arguments.count, !arguments[valueIndex].hasPrefix("-") else {
        return nil
    }
    return NSImage(contentsOfFile: arguments[valueIndex])
}

// MARK: - JSON / 输出辅助

@discardableResult
private func printJSON(_ object: [String: Any]) -> Bool {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys]
          ),
          let text = String(data: data, encoding: .utf8) else {
        print("Failed to encode JSON")
        return false
    }
    print(text)
    return true
}

private func windowObject(_ window: WindowItem) -> [String: Any] {
    var object: [String: Any] = [
        "id": Int(window.id),
        "pid": Int(window.pid),
        "appName": window.appName,
        "title": window.title,
        "isMinimized": window.isMinimized,
        "isOnScreen": window.isOnScreen,
    ]
    if let bundleID = window.bundleID {
        object["bundleID"] = bundleID
    }
    return object
}

private func frontmostObject(_ snapshot: WindowSnapshot) -> [String: Any] {
    [
        "pid": Int(snapshot.frontmostPID),
        "appName": snapshot.frontmostAppName,
    ]
}

private func focusedIDObject(_ id: UInt32?) -> Any {
    id.map { Int($0) } ?? NSNull()
}

private func printDiagnostics(_ diagnostics: [String]) {
    guard !diagnostics.isEmpty else { return }
    for diagnostic in diagnostics {
        FileHandle.standardError.write(("diagnostic: " + diagnostic + "\n").data(using: .utf8)!)
    }
}

private func padded(_ value: String, to width: Int) -> String {
    value.count >= width ? value : value + String(repeating: " ", count: width - value.count)
}

private func printWindowTable(_ windows: [WindowItem]) {
    let idHeader = "ID"
    let pidHeader = "PID"
    let appHeader = "APP"
    let titleHeader = "TITLE"
    let idWidth = max(idHeader.count, windows.map { String($0.id).count }.max() ?? 0)
    let pidWidth = max(pidHeader.count, windows.map { String($0.pid).count }.max() ?? 0)
    let appWidth = min(28, max(appHeader.count, windows.map(\.appName.count).max() ?? 0))

    print("\(padded(idHeader, to: idWidth))  \(padded(pidHeader, to: pidWidth))  \(padded(appHeader, to: appWidth))  \(titleHeader)")
    for window in windows {
        var title = window.title
        if title.count > 100 {
            title = String(title.prefix(99)) + "…"
        }
        print("\(padded(String(window.id), to: idWidth))  \(padded(String(window.pid), to: pidWidth))  \(padded(window.appName, to: appWidth))  \(title)")
    }
}

private func parseScope(_ arguments: [String]) -> SwitcherScope? {
    guard let index = arguments.firstIndex(of: "--scope") else { return .appFirst }
    guard index + 1 < arguments.count else { return nil }
    return SwitcherScope(rawValue: arguments[index + 1])
}

// MARK: - 窗口命令

private func windowsCommand(_ arguments: [String]) -> Int32 {
    let json = arguments.contains("--json")
    guard let scope = parseScope(arguments) else {
        print("Invalid --scope; expected appFirst, space, or appOnly.")
        return 2
    }

    let snapshot = WindowEnumerator.snapshot()
    let store = MRUStore()
    let ordered = WindowOrdering.order(
        snapshot.windows,
        frontmostPID: snapshot.frontmostPID,
        focusedWindowID: snapshot.focusedWindowID,
        mruKeys: store.keys,
        scope: scope
    )

    if json {
        let object: [String: Any] = [
            "frontmost": frontmostObject(snapshot),
            "focusedWindowID": focusedIDObject(snapshot.focusedWindowID),
            "scope": scope.rawValue,
            "windows": ordered.map(windowObject),
            "diagnostics": snapshot.diagnostics,
        ]
        return printJSON(object) ? 0 : 1
    }

    print("Frontmost: \(snapshot.frontmostAppName) (pid \(snapshot.frontmostPID))")
    if let focused = snapshot.focusedWindowID {
        print("Focused window: \(focused)")
    } else {
        print("Focused window: none")
    }
    print("Scope: \(scope.rawValue)")
    printWindowTable(ordered)
    printDiagnostics(snapshot.diagnostics)
    return 0
}

private func focusedCommand(_ arguments: [String]) -> Int32 {
    let json = arguments.contains("--json")
    let snapshot = WindowEnumerator.snapshot()

    if json {
        let object: [String: Any] = [
            "frontmost": frontmostObject(snapshot),
            "focusedWindowID": focusedIDObject(snapshot.focusedWindowID),
            "diagnostics": snapshot.diagnostics,
        ]
        return printJSON(object) ? 0 : 1
    }

    print("Frontmost: \(snapshot.frontmostAppName) (pid \(snapshot.frontmostPID))")
    if let focused = snapshot.focusedWindowID {
        print("Focused window: \(focused)")
    } else {
        print("Focused window: none")
    }
    printDiagnostics(snapshot.diagnostics)
    return 0
}

private func activateCommand(_ arguments: [String]) -> Int32 {
    let json = arguments.contains("--json")
    guard let rawID = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }),
          let windowID = UInt32(rawID) else {
        print("Usage: SoulTouch activate <windowID> [--json]")
        return 2
    }

    let snapshot = WindowEnumerator.snapshot()
    guard let window = snapshot.windows.first(where: { $0.id == windowID }) else {
        print("Window \(windowID) was not found in the current on-screen window list.")
        return 1
    }

    let result = WindowActivator.activate(window)
    if json {
        let object: [String: Any] = [
            "success": result.success,
            "requestedWindowID": Int(result.requestedWindowID),
            "focusedWindowID": focusedIDObject(result.focusedWindowID),
            "attempts": result.attempts,
            "message": result.message,
            "title": window.title,
            "pid": Int(window.pid),
            "appName": window.appName,
        ]
        return printJSON(object) ? (result.success ? 0 : 1) : 1
    }

    print("Requested window: \(windowID) (\(window.appName) — \(window.title))")
    if let focused = result.focusedWindowID {
        print("Focused window: \(focused)")
    } else {
        print("Focused window: none")
    }
    print("Attempts: \(result.attempts)")
    print("Success: \(result.success)")
    print(result.message)
    return result.success ? 0 : 1
}

// MARK: - 切换器 Demo

private func parseScrollMode(_ arguments: [String]) -> SwitcherScrollMode? {
    guard let flag = arguments.firstIndex(of: "--scroll") else { return .windows }
    let valueIndex = flag + 1
    guard valueIndex < arguments.count,
          let mode = SwitcherScrollMode(rawValue: arguments[valueIndex]) else {
        print("Invalid --scroll; expected windows or selector.")
        return nil
    }
    return mode
}

private func parsePosition(_ arguments: [String]) -> SwitcherPosition? {
    guard let flag = arguments.firstIndex(of: "--position") else { return .center }
    let valueIndex = flag + 1
    guard valueIndex < arguments.count,
          let position = SwitcherPosition(rawValue: arguments[valueIndex]) else {
        print("Invalid --position; expected top, center, or bottom.")
        return nil
    }
    return position
}

private func trackpadCommand(_ arguments: [String]) -> Int32 {
    var path = "build/trackpad-demo.png"
    if let index = arguments.firstIndex(of: "--render") {
        let valueIndex = index + 1
        if valueIndex < arguments.count, !arguments[valueIndex].hasPrefix("-") {
            path = arguments[valueIndex]
        }
    }
    return renderTrackpadDemo(path: path)
}

/// 开发用：不启动 App、不读硬件，只把 `TrackpadScene.demo()` 渲染成 PNG，
/// 方便在终端核对椭圆比例、区域和读数排版。
private func renderTrackpadDemo(path: String) -> Int32 {
    _ = NSApplication.shared
    let config = SoulTouchConfig.example

    let image: NSImage? = MainActor.assumeIsolated {
        let live = LiveTouchModel()
        live.showPreview(.demo())
        let content = TrackpadBoard(
            trackpad: config.trackpad,
            live: live,
            showLive: true
        )
        .aspectRatio(
            config.trackpad.sizeMillimeters.width / max(1, config.trackpad.sizeMillimeters.height),
            contentMode: .fit
        )
        .frame(width: 900)
        .padding(28)
        .background(Color(nsColor: .windowBackgroundColor))

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.nsImage
    }
    guard let image,
          let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:])
    else {
        FileHandle.standardError.write(Data("Render failed: image renderer returned nil\n".utf8))
        return 1
    }

    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let url = URL(fileURLWithPath: path, relativeTo: cwd).standardizedFileURL
    do {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try png.write(to: url)
        print(url.path)
        return 0
    } catch {
        FileHandle.standardError.write(
            Data("Render failed: \(error.localizedDescription)\n".utf8)
        )
        return 1
    }
}

private func panelCommand(_ arguments: [String]) -> Int32 {
    var path = "build/panel.png"
    if let index = arguments.firstIndex(of: "--render") {
        let valueIndex = index + 1
        if valueIndex < arguments.count, !arguments[valueIndex].hasPrefix("-") {
            path = arguments[valueIndex]
        }
    }

    var appearance: String?
    if let index = arguments.firstIndex(of: "--appearance") {
        let valueIndex = index + 1
        if valueIndex < arguments.count {
            appearance = arguments[valueIndex]
        }
    }

    var size = CGSize(width: 1120, height: 800)
    if let index = arguments.firstIndex(of: "--size") {
        let valueIndex = index + 1
        if valueIndex < arguments.count {
            let parts = arguments[valueIndex].split(separator: "x").compactMap { Double($0) }
            if parts.count == 2, parts[0] >= 940, parts[1] >= 660 {
                size = CGSize(width: parts[0], height: parts[1])
            }
        }
    }

    var focus: PanelFocus?
    if let index = arguments.firstIndex(of: "--focus") {
        let valueIndex = index + 1
        if valueIndex < arguments.count {
            let raw = arguments[valueIndex]
            let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                switch parts[0] {
                case "zone": focus = .zone(parts[1])
                case "gesture": focus = .gesture(parts[1])
                default: break
                }
            }
        }
    }

    var scenario: String?
    if let index = arguments.firstIndex(of: "--scenario"), index + 1 < arguments.count {
        scenario = arguments[index + 1]
        guard ["single", "triple", "long-swipe"].contains(scenario!) else { return 1 }
    }

    var sheet: String?
    if let index = arguments.firstIndex(of: "--sheet"), index + 1 < arguments.count {
        sheet = arguments[index + 1]
        guard sheet == "system-gestures" else { return 1 }
    }

    return renderPanel(
        showLive: arguments.contains("--live"),
        showHeatmap: arguments.contains("--heatmap"),
        focus: focus,
        appearance: appearance,
        size: size,
        path: arguments.contains("--demo") ? nil : path,
        scenario: scenario,
        demoConflicts: arguments.contains("--demo-conflicts"),
        noAccessibility: arguments.contains("--demo-no-accessibility"),
        sheet: sheet
    )
}

/// 开发用：把真实面板渲染成 PNG，核对玻璃、排版与选中态。
/// 开发用演示快照：不开系统设置、不读真实偏好，只给渲染样张提供可见的冲突状态。
private func demoConflictSnapshot() -> SystemPreferenceSnapshot {
    let trackpadValues: [String: PreferenceRaw] = [
        "TrackpadThreeFingerDrag": PreferenceRaw(int: 1),
        "TrackpadThreeFingerHorizSwipeGesture": PreferenceRaw(int: 0),
        "TrackpadFourFingerVertSwipeGesture": PreferenceRaw(int: 2),
        "TrackpadFourFingerHorizSwipeGesture": PreferenceRaw(int: 2),
        "TrackpadTwoFingerDoubleTapGesture": PreferenceRaw(int: 1),
        "TrackpadRightClick": PreferenceRaw(int: 1),
        "ForceSuppressed": PreferenceRaw(bool: false),
    ]
    return SystemPreferenceSnapshot(
        generation: 12,
        domains: [
            SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                domain: SystemPreferenceDomain.builtInTrackpad,
                values: trackpadValues
            ),
            SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                domain: SystemPreferenceDomain.bluetoothTrackpad,
                values: trackpadValues
            ),
            SystemPreferenceDomain.dock: SystemDomainSnapshot(
                domain: SystemPreferenceDomain.dock,
                values: [
                    "showMissionControlGestureEnabled": PreferenceRaw(bool: true),
                    "showAppExposeGestureEnabled": PreferenceRaw(bool: true),
                    "showDesktopGestureEnabled": PreferenceRaw(bool: true),
                    "showLaunchpadGestureEnabled": PreferenceRaw(bool: true),
                ]
            ),
        ],
        notes: ["演示样张使用注入快照，不是真实读取结果"]
    )
}

@MainActor
private final class PanelDemoDelegate: NSObject, NSApplicationDelegate {
    let temporaryDirectory: URL

    init(temporaryDirectory: URL) {
        self.temporaryDirectory = temporaryDirectory
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }
}

private func renderPanel(
    showLive: Bool,
    showHeatmap: Bool,
    focus: PanelFocus?,
    appearance: String?,
    size: CGSize,
    path: String?,
    scenario: String? = nil,
    demoConflicts: Bool = false,
    noAccessibility: Bool = false,
    sheet: String? = nil
) -> Int32 {
    var shownDemo = false
    let result: NSImage? = MainActor.assumeIsolated {
        _ = NSApplication.shared
        if let appearance {
            NSApp.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
        }
        let previewDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soultouch-panel-preview-\(UUID().uuidString)", isDirectory: true)
        let store = ConfigStore(fileURL: previewDirectory.appendingPathComponent("config.json"))
        var status = PanelStatus(
            gesturesEnabled: true,
            multitouchRunning: true,
            deviceCount: 1,
            permissions: PermissionStatus(accessibility: !noAccessibility, screenRecording: !noAccessibility),
            configPath: store.fileURL.path,
            configError: nil,
            lastError: nil
        )
        let usageURL = (path == nil ? nil : ProcessInfo.processInfo.environment["SOULTOUCH_USAGE"]
            .map { URL(fileURLWithPath: $0) }) ?? previewDirectory.appendingPathComponent("usage.json")
        var previewConfig = SoulTouchConfig.example
        if let scenario {
            var gesture = previewConfig.gestures[1]
            gesture.id = "sequence-preview"
            gesture.trigger.region = "center"
            let tap = GestureOperation(press: .light)
            gesture.trigger.operations = scenario == "triple"
                ? [tap, tap, GestureOperation(systemPress: .hard)]
                : [GestureOperation(press: .light, long: scenario == "long-swipe", swipe: scenario == "long-swipe",
                                    directions: scenario == "long-swipe" ? [.right, .upRight] : [])]
            previewConfig.gestures = [gesture]
        }
        if path == nil, !store.save(previewConfig).saved { return nil }
        let model = PanelModel(
            store: store,
            config: previewConfig,
            usageStore: UsageStore(fileURL: usageURL),
            heatmapStore: SpatialHeatmapStore(fileURL: (path == nil ? nil : ProcessInfo.processInfo.environment["SOULTOUCH_HEATMAP"].map { URL(fileURLWithPath: $0) }) ?? previewDirectory.appendingPathComponent("heatmap.json")),
            statusProvider: { status }
        )
        if showHeatmap {
            model.setHeatmap(true)
            model.refreshUsage()
        }
        if scenario != nil { model.selectZone("center"); model.selectGesture("sequence-preview") }
        if let focus {
            switch focus {
            case .zone(let id): model.selectZones(id.split(separator: ",").map(String.init))
            case .gesture(let id): model.selectGesture(id)
            }
        }
        if showLive {
            model.showTrackpadPreview(.demo())
        }
        if demoConflicts || path == nil {
            let snapshot = demoConflictSnapshot()
            model.applySystemConflicts(SystemConflictEvaluator.report(config: previewConfig, snapshot: snapshot))
            let apply: (ConfigLoadResult) -> Void = { [weak model] result in
                if result.valid {
                    model?.applyExternal(result.config, revision: result.revision)
                    model?.applySystemConflicts(SystemConflictEvaluator.report(config: result.config, snapshot: snapshot))
                }
                status.configError = result.error
                model?.refresh()
            }
            model.onSaved = apply
            model.onReload = apply
        }
        if path == nil {
            let delegate = PanelDemoDelegate(temporaryDirectory: previewDirectory)
            NSApp.delegate = delegate
            let controller = ControlPanelWindowController(model: model)
            controller.window?.title = "SoulTouch · 交互演示"
            controller.window?.setContentSize(size)
            model.onOpenAccessibility = { [weak model] in
                status.permissions.accessibility = true
                model?.refresh()
            }
            model.onOpenScreenRecording = { [weak model] in
                status.permissions.screenRecording = true
                model?.refresh()
            }
            model.onSetGesturesEnabled = { [weak model] enabled in
                status.gesturesEnabled = enabled
                model?.refresh()
            }
            controller.show()
            shownDemo = true
            withExtendedLifetime((controller, delegate)) { NSApp.run() }
            return nil
        }

        if sheet == "system-gestures" {
            let host = NSWindow(
                contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            host.contentView = NSHostingView(rootView: SystemGestureSheet(model: model))
            if let appearance {
                host.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
            }
            host.orderFrontRegardless()
            host.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            guard let hostView = host.contentView,
                  let rep = hostView.bitmapImageRepForCachingDisplay(in: hostView.bounds) else { return nil }
            hostView.cacheDisplay(in: hostView.bounds, to: rep)
            let image = NSImage(size: hostView.bounds.size)
            image.addRepresentation(rep)
            host.orderOut(nil)
            return image
        }

        let controller = ControlPanelWindowController(model: model)
        if let appearance {
            controller.window?.appearance = NSAppearance(named: appearance == "light" ? .aqua : .darkAqua)
        }
        guard let window = controller.window,
              let view = window.contentView else { return nil }
        window.setContentSize(NSSize(width: size.width, height: size.height))
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.75))
        view.layoutSubtreeIfNeeded()
        window.makeFirstResponder(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        window.orderOut(nil)
        return image
    }

    if shownDemo { return 0 }
    guard let path else {
        FileHandle.standardError.write(Data("无法启动面板演示\n".utf8))
        return 1
    }

    guard let image = result,
          let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:])
    else {
        FileHandle.standardError.write(Data("Render failed: panel renderer returned nil\n".utf8))
        return 1
    }
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let url = URL(fileURLWithPath: path, relativeTo: cwd).standardizedFileURL
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
        print(url.path)
        return 0
    } catch {
        FileHandle.standardError.write(Data("Render failed: \(error.localizedDescription)\n".utf8))
        return 1
    }
}

private func demoCommand(_ arguments: [String]) -> Int32 {
    let wrap = arguments.contains("--wrap")
    previewBackdrop = loadPreviewBackdrop(arguments)
    guard let scrollMode = parseScrollMode(arguments),
          let position = parsePosition(arguments) else { return 2 }

    var selectedIndex = DemoFixture.selectedIndex
    if let selectedFlag = arguments.firstIndex(of: "--selected") {
        let valueIndex = selectedFlag + 1
        guard valueIndex < arguments.count,
              let value = Int(arguments[valueIndex]),
              value >= 0 else {
            print("Invalid --selected; expected a zero-based index.")
            return 2
        }
        selectedIndex = value
    }

    if let renderIndex = arguments.firstIndex(of: "--render") {
        var path = wrap ? "build/switcher-demo-wrap.png" : "build/switcher-demo.png"
        let valueIndex = renderIndex + 1
        if valueIndex < arguments.count, !arguments[valueIndex].hasPrefix("-") {
            path = arguments[valueIndex]
        }
        return renderDemo(
            path: path,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode
        )
    }
    return runLiveDemo(
        selectedIndex: selectedIndex,
        wrap: wrap,
        scrollMode: scrollMode,
        position: position
    )
}

private func renderDemo(
    path: String,
    selectedIndex: Int = DemoFixture.selectedIndex,
    wrap: Bool = false,
    scrollMode: SwitcherScrollMode = .windows
) -> Int32 {
    _ = NSApplication.shared
    let view = SwitcherView(
        frame: NSRect(origin: .zero, size: SwitcherPanel.designSize)
    )
    let cards = DemoFixture.cards()
    let selected = min(max(selectedIndex, 0), cards.count - 1)
    view.cards = cards
    view.selectedIndex = selected
    view.wrap = wrap
    view.scrollMode = scrollMode
    view.layout = SwitcherLayout(config: SwitcherConfig(), screenSize: (1512, 982))

    let cwd = URL(
        fileURLWithPath: FileManager.default.currentDirectoryPath,
        isDirectory: true
    )
    let url = URL(fileURLWithPath: path, relativeTo: cwd).standardizedFileURL
    do {
        try view.renderPNG(to: url, backdrop: previewBackdrop)
        print(url.path)
        return 0
    } catch {
        FileHandle.standardError.write(
            ("Render failed: \(error.localizedDescription)\n").data(using: .utf8)!
        )
        return 1
    }
}

private func runLiveDemo(
    selectedIndex: Int = DemoFixture.selectedIndex,
    wrap: Bool = false,
    scrollMode: SwitcherScrollMode = .windows,
    position: SwitcherPosition = .center
) -> Int32 {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    NSApp.finishLaunching()

    let fallbackPath = wrap ? "build/switcher-demo-wrap.png" : "build/switcher-demo.png"
    guard let screen = NSScreen.main else {
        print("No GUI screen available; falling back to PNG render.")
        return renderDemo(
            path: fallbackPath,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode
        )
    }

    let cards = DemoFixture.cards()
    let selected = min(max(selectedIndex, 0), cards.count - 1)
    let panel = SwitcherPanel()
    let switcherLayout = SwitcherLayout(
        config: SwitcherConfig(),
        screenSize: (Double(screen.frame.width), Double(screen.frame.height))
    )
    // 非激活 panel + orderFrontRegardless：只显示 HUD，不激活 App、不抢焦点。
    panel.show(
        cards: cards,
        selectedIndex: selected,
        wrap: wrap,
        scrollMode: scrollMode,
        position: position,
        layout: switcherLayout,
        on: screen
    )
    guard panel.isVisible else {
        print("Switcher panel could not be shown; falling back to PNG render.")
        return renderDemo(
            path: fallbackPath,
            selectedIndex: selected,
            wrap: wrap,
            scrollMode: scrollMode
        )
    }

    let label = wrap ? "wrap" : "linear"
    print("Showing switcher demo for 6s (\(selected + 1)/\(cards.count), \(label), \(scrollMode.rawValue), \(position.rawValue)).")
    DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
        panel.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            exit(EXIT_SUCCESS)
        }
    }
    RunLoop.main.run()
    return 0
}

// MARK: - 真实窗口预览

private struct PreviewOptions {
    var wrap = false
    var selectedIndex = 0
    var scrollMode: SwitcherScrollMode = .windows
    var position: SwitcherPosition = .center
    var renderPath: String?
    var thumbnails = false
    var waitSeconds: Double = 2.0
}

private func parsePreviewOptions(_ arguments: [String]) -> PreviewOptions? {
    var options = PreviewOptions()
    options.wrap = arguments.contains("--wrap")
    options.thumbnails = arguments.contains("--thumbnails")
    guard let scrollMode = parseScrollMode(arguments),
          let position = parsePosition(arguments) else { return nil }
    options.scrollMode = scrollMode
    options.position = position

    if let waitFlag = arguments.firstIndex(of: "--wait") {
        let valueIndex = waitFlag + 1
        guard valueIndex < arguments.count,
              let value = Double(arguments[valueIndex]),
              value.isFinite,
              value >= 0 else {
            print("Invalid --wait; expected a non-negative number of seconds.")
            return nil
        }
        options.waitSeconds = value
    }

    if let selectedFlag = arguments.firstIndex(of: "--selected") {
        let valueIndex = selectedFlag + 1
        guard valueIndex < arguments.count,
              let value = Int(arguments[valueIndex]),
              value >= 0 else {
            print("Invalid --selected; expected a zero-based index.")
            return nil
        }
        options.selectedIndex = value
    }

    if let renderIndex = arguments.firstIndex(of: "--render") {
        var path = "build/switcher-live.png"
        let valueIndex = renderIndex + 1
        if valueIndex < arguments.count, !arguments[valueIndex].hasPrefix("-") {
            path = arguments[valueIndex]
        }
        options.renderPath = path
    }

    return options
}

private func previewCommand(_ arguments: [String]) -> Int32 {
    previewBackdrop = loadPreviewBackdrop(arguments)
    guard let options = parsePreviewOptions(arguments) else { return 2 }

    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    NSApp.finishLaunching()

    let snapshot = WindowEnumerator.snapshot()
    let store = MRUStore()
    let config = SwitcherConfig(
        scope: .appFirst,
        wrap: options.wrap,
        scrollMode: options.scrollMode,
        stepMillimeters: 10,
        quickFlick: true,
        screen: .pointer,
        position: options.position,
        thumbnails: true,
        includeMinimized: false,
        maxCards: 12
    )
    let ordered = WindowOrdering.order(
        snapshot.windows,
        frontmostPID: snapshot.frontmostPID,
        focusedWindowID: snapshot.focusedWindowID,
        mruKeys: store.keys,
        scope: config.scope
    )
    let cards = WindowCardFactory.cards(from: ordered, config: config)

    print("Windows: \(cards.count)")
    for (index, card) in cards.enumerated() {
        print("  \(index): \(card.appName) — \(singleLine(card.title))")
    }
    printDiagnostics(snapshot.diagnostics)

    if !AXIsProcessTrusted() {
        FileHandle.standardError.write(
            Data("preview: 辅助功能未授权，窗口标题退化为 CGWindow 元数据。\n".utf8)
        )
    }

    guard !cards.isEmpty else {
        print("No switchable windows; nothing to preview.")
        return 1
    }

    let selected = min(max(options.selectedIndex, 0), cards.count - 1)
    var displayCards = cards

    if options.thumbnails {
        let images = capturePreviewThumbnails(
            cards: cards,
            selectedIndex: selected,
            wrap: options.wrap,
            waitSeconds: options.waitSeconds
        )
        displayCards = cards.map { card in
            var updated = card
            if let image = images[card.id] {
                updated.thumbnail = image
            }
            return updated
        }
        print("Thumbnails: \(images.count)/\(cards.count) cards")
    }

    if let path = options.renderPath {
        return renderPreview(
            path: path,
            cards: displayCards,
            selectedIndex: selected,
            wrap: options.wrap,
            scrollMode: options.scrollMode
        )
    }

    guard AXIsProcessTrusted() else {
        FileHandle.standardError.write(
            Data("preview: 无辅助功能权限，不打开真实面板；回退到 PNG 渲染。\n".utf8)
        )
        return renderPreview(
            path: "build/switcher-live.png",
            cards: displayCards,
            selectedIndex: selected,
            wrap: options.wrap,
            scrollMode: options.scrollMode
        )
    }

    return runLivePreview(
        cards: displayCards,
        selectedIndex: selected,
        wrap: options.wrap,
        scrollMode: options.scrollMode,
        position: options.position
    )
}

private func capturePreviewThumbnails(
    cards: [SwitcherCard],
    selectedIndex: Int,
    wrap: Bool,
    waitSeconds: Double
) -> [UInt32: NSImage] {
    guard !cards.isEmpty else { return [:] }
    guard CGPreflightScreenCaptureAccess() else {
        FileHandle.standardError.write(
            Data("preview: 屏幕录制未授权，缩略图保持占位图。\n".utf8)
        )
        return [:]
    }

    let indices = SwitcherThumbnailPlanner.targets(
        selectedIndex: selectedIndex,
        count: cards.count,
        wrap: wrap
    )
    let windowIDs = indices.map { cards[$0].id }
    guard !windowIDs.isEmpty else { return [:] }

    let service = ThumbnailService()
    let group = DispatchGroup()
    let lock = NSLock()
    var images: [UInt32: NSImage] = [:]

    for _ in windowIDs {
        group.enter()
    }

    service.request(windowIDs: windowIDs) { windowID, image in
        lock.lock()
        images[windowID] = image
        lock.unlock()
        group.leave()
    }

    _ = group.wait(timeout: .now() + max(0, waitSeconds))
    service.cancelPending()

    lock.lock()
    let result = images
    lock.unlock()
    return result
}

private func singleLine(_ value: String) -> String {
    value
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\r", with: " ")
}

private func renderPreview(
    path: String,
    cards: [SwitcherCard],
    selectedIndex: Int,
    wrap: Bool,
    scrollMode: SwitcherScrollMode
) -> Int32 {
    let view = SwitcherView(
        frame: NSRect(origin: .zero, size: SwitcherPanel.designSize)
    )
    let selected = min(max(selectedIndex, 0), cards.count - 1)
    view.cards = cards
    view.selectedIndex = selected
    view.wrap = wrap
    view.scrollMode = scrollMode
    view.layout = SwitcherLayout(config: SwitcherConfig(), screenSize: (1512, 982))

    let cwd = URL(
        fileURLWithPath: FileManager.default.currentDirectoryPath,
        isDirectory: true
    )
    let url = URL(fileURLWithPath: path, relativeTo: cwd).standardizedFileURL
    do {
        try view.renderPNG(to: url, backdrop: previewBackdrop)
        print(url.path)
        return 0
    } catch {
        FileHandle.standardError.write(
            ("Render failed: \(error.localizedDescription)\n").data(using: .utf8)!
        )
        return 1
    }
}

private func runLivePreview(
    cards: [SwitcherCard],
    selectedIndex: Int,
    wrap: Bool,
    scrollMode: SwitcherScrollMode,
    position: SwitcherPosition = .center
) -> Int32 {
    let fallbackPath = "build/switcher-live.png"
    let pointer = NSEvent.mouseLocation
    let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
        ?? NSScreen.main
    guard let screen = targetScreen else {
        print("No GUI screen available; falling back to PNG render.")
        return renderPreview(
            path: fallbackPath,
            cards: cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode
        )
    }

    let panel = SwitcherPanel()
    let switcherLayout = SwitcherLayout(
        config: SwitcherConfig(),
        screenSize: (Double(screen.frame.width), Double(screen.frame.height))
    )
    panel.show(
        cards: cards,
        selectedIndex: selectedIndex,
        wrap: wrap,
        scrollMode: scrollMode,
        position: position,
        layout: switcherLayout,
        on: screen
    )
    guard panel.isVisible else {
        print("Switcher panel could not be shown; falling back to PNG render.")
        return renderPreview(
            path: fallbackPath,
            cards: cards,
            selectedIndex: selectedIndex,
            wrap: wrap,
            scrollMode: scrollMode
        )
    }

    print("Showing real-window switcher for 6s on \(screen.localizedName) \(screen.frame) at \(position.rawValue) (no window will be activated).")
    DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
        panel.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            exit(EXIT_SUCCESS)
        }
    }
    RunLoop.main.run()
    return 0
}

// MARK: - 既有命令

private func selftest() -> Int32 {
    let report = SelfTest.run()
    let cases: [[String: Any]] = report.cases.map { item in
        [
            "name": item.name,
            "passed": item.passed,
            "detail": item.detail,
        ]
    }
    let object: [String: Any] = [
        "passed": report.passed,
        "failed": report.failed,
        "cases": cases,
    ]
    if let data = try? JSONSerialization.data(
        withJSONObject: object,
        options: [.prettyPrinted, .sortedKeys]
    ), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
    return report.failed == 0 ? 0 : 1
}

@MainActor
private final class SystemPressProbeView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pressureConfiguration = NSPressureConfiguration(pressureBehavior: .primaryDeepClick)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func mouseDown(with event: NSEvent) {}
    override func pressureChange(with event: NSEvent) {}
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        let text = "请在这里分别用单指、四指轻按后重按\n只验证系统阶段，不执行动作"
        (text as NSString).draw(in: bounds.insetBy(dx: 30, dy: 60), withAttributes: [
            .font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.labelColor
        ])
    }
}

/// 验证本机是否真的投递跨应用 pressure 阶段；只读、无动作、无坐标日志。
@MainActor
private func watchSystemPress() -> Int32 {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    var fingers = 0
    let source = MultitouchSource()
    source.onFrame = { frame in
        let count = frame.touchingContacts.count
        DispatchQueue.main.async { fingers = count }
    }
    let monitor = SystemPressMonitor(observeAllSources: true)
    monitor.onSample = { sample in
        let stage = sample.stage.map(String.init) ?? "非 pressure 事件"
        print("\(sample.scope) · \(sample.kind) · 阶段 \(stage) · 当前触点 \(fingers)")
        fflush(stdout)
    }
    guard source.start() else { print("无法启动触控板读取"); return 1 }
    print("系统按压探针：请在其他 App 中分别做四指接触、轻按、重按；仅记录阶段与指数量，不执行动作。Ctrl+C 结束。")
    print("事件监听已注册：\(monitor.start())；注册成功不代表系统会投递 pressure，需实际按压验证。")
    fflush(stdout)
    var probeWindow: NSWindow?
    if CommandLine.arguments.contains("--local-window") {
        NSApp.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 240),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "系统按压验证"
        window.contentView = SystemPressProbeView(frame: NSRect(x: 0, y: 0, width: 520, height: 240))
        window.isReleasedWhenClosed = false
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        probeWindow = window
    }
    withExtendedLifetime((source, monitor, probeWindow)) { NSApp.run() }
    monitor.stop(); source.stop()
    return 0
}

private func doctor(json: Bool, watch: Bool, snapshotPath: String?) -> Int32 {
    let available = soultouch_mt_available()
    let count = soultouch_mt_device_count()
    let error = lastError()
    let load = ConfigStore().reload()
    let snapshot: SystemPreferenceSnapshot
    if let snapshotPath {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: snapshotPath)),
           let decoded = try? JSONDecoder().decode(SystemPreferenceSnapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = .unavailable(generation: 0, note: "无法解析注入的快照：\(snapshotPath)")
        }
    } else {
        snapshot = SystemPreferenceReader.read(generation: 1)
    }
    let report = SystemConflictEvaluator.report(config: load.config, snapshot: snapshot)
    let conflictsObject = report.jsonObject()
    let scrollGuard: [String: Any] = [
        "configured": load.config.engine.blockScrollWhileSwiping,
        "note": "CLI 不持有事件 tap；install/active 以 App runtime 或 MCP 状态为准",
    ]

    if json {
        let permissions = Permissions.status()
        let object: [String: Any] = [
            "version": SoulTouchCore.version,
            "platform": "macOS",
            "multitouchAvailable": available,
            "deviceCount": Int(count),
            "error": error,
            "accessibility": permissions.accessibility,
            "screenRecording": permissions.screenRecording,
            "config": ["valid": load.valid, "error": load.error as Any? ?? NSNull()],
            "systemConflicts": conflictsObject,
            "scrollGuard": scrollGuard,
        ]
        if let data = try? JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys]
        ), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
        return available && count > 0 ? 0 : 1
    }

    print("系统手势冲突（\(report.policy.rawValue)，快照代次 \(report.snapshotGeneration)，"
          + "\(report.fresh ? "fresh" : "stale")）")
    for setting in report.settings {
        print("  \(setting.stateText)\t\(setting.name)\t\(setting.key)")
    }
    for assessment in report.assessments where assessment.verdict != .noKnownConflict {
        print("  \(assessment.verdict.label)\t\(assessment.bindingId)")
        for reason in assessment.reasons { print("    - \(reason)") }
    }

    print("SoulTouch \(SoulTouchCore.version)")
    print("MultitouchSupport: \(available ? "available" : "unavailable")")
    print("Devices: \(count)")
    if !error.isEmpty {
        print("Error: \(error)")
    }

    guard watch else {
        return available && count > 0 ? 0 : 1
    }
    guard available, count > 0 else {
        print("No multitouch device; nothing to watch.")
        return 1
    }

    let started = soultouch_mt_start(handleFrame, nil)
    guard started == 0 else {
        print("Start failed (\(started)): \(lastError())")
        return 1
    }

    print("Watching touch frames. Put 4 fingers on the trackpad and move them. Ctrl-C to stop.")
    RunLoop.main.run()
    soultouch_mt_stop()
    return 0
}

// MARK: - 设置快照（人机对照验证取值含义）

/// 读取当前系统偏好快照；`--save` 落盘基线，`--diff` 与基线比较变化。
///
/// 这是需求里「先读快照 → 用户改一个设置 → 再读 → 比较变化」的工具：
/// 只读白名单键，不改任何系统设置，输出用于人工核对键值与含义。
private func preferencesCommand(_ arguments: [String]) -> Int32 {
    let snapshot = SystemPreferenceReader.read(generation: 1)
    let settings = SystemGestureSettings.derive(from: snapshot)
    let json = arguments.contains("--json")

    func value(from path: String) -> String? {
        arguments.firstIndex(of: path).flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        }
    }

    if let savePath = value(from: "--save") {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(snapshot),
              (try? data.write(to: URL(fileURLWithPath: savePath))) != nil else {
            FileHandle.standardError.write(Data("无法写入快照：\(savePath)\n".utf8))
            return 1
        }
        print("已写入基线快照：\(savePath)（代次 \(snapshot.generation)）")
        return 0
    }

    if let diffPath = value(from: "--diff") {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: diffPath)),
              let baseline = try? JSONDecoder().decode(SystemPreferenceSnapshot.self, from: data) else {
            FileHandle.standardError.write(Data("无法读取基线快照：\(diffPath)\n".utf8))
            return 1
        }
        var changes = 0
        for setting in settings {
            let before = baseline.domains[SystemPreferenceDomain.builtInTrackpad]?.values[setting.key]
            let afterBuiltIn = snapshot.domains[SystemPreferenceDomain.builtInTrackpad]?.values[setting.key]
            let beforeBT = baseline.domains[SystemPreferenceDomain.bluetoothTrackpad]?.values[setting.key]
            let afterBT = snapshot.domains[SystemPreferenceDomain.bluetoothTrackpad]?.values[setting.key]
            let beforeDock = baseline.domains[SystemPreferenceDomain.dock]?.values[setting.key]
            let afterDock = snapshot.domains[SystemPreferenceDomain.dock]?.values[setting.key]
            for (label, pair) in [
                ("内置", (before, afterBuiltIn)),
                ("蓝牙", (beforeBT, afterBT)),
                ("Dock", (beforeDock, afterDock)),
            ] where pair.0?.display != pair.1?.display {
                changes += 1
                print("\(setting.name) [\(label)] \(setting.key)：\(pair.0?.display ?? "缺失") → \(pair.1?.display ?? "缺失")")
            }
        }
        print(changes == 0 ? "与基线相比没有变化。" : "共 \(changes) 处变化；请对照系统设置项记录含义。")
        return 0
    }

    if json {
        return printJSON([
            "generation": snapshot.generation,
            "capturedAt": snapshot.capturedAt,
            "fresh": snapshot.fresh,
            "deviceScope": "unknown",
            "settings": settings.map { item in
                [
                    "id": item.id,
                    "key": item.key,
                    "state": item.state.rawValue,
                    "mode": item.mode ?? NSNull(),
                    "verified": item.verified,
                ] as [String: Any]
            },
            "domains": snapshot.domains.mapValues { $0.values.mapValues(\.display) },
            "notes": snapshot.notes,
        ]) ? 0 : 1
    }

    for item in settings {
        print("\(item.stateText)\t\(item.name)\t\(item.key)")
        for (domain, raw) in item.rawValues.sorted(by: { $0.key < $1.key }) {
            print("    \(domain) = \(raw.display)")
        }
        for note in item.notes { print("    · \(note)") }
    }
    return 0
}

// MARK: - 配置校验（给 smoke 做 Swift/JS 同构对照）

private func validateCommand(_ arguments: [String]) -> Int32 {
    let json = arguments.contains("--json")
    let filePath = arguments.dropFirst().first { !$0.hasPrefix("-") }
    let data: Data
    if let filePath {
        let url = URL(fileURLWithPath: filePath)
        guard let contents = try? Data(contentsOf: url) else {
            print("Cannot read \(filePath)")
            return 2
        }
        data = contents
    } else {
        data = FileHandle.standardInput.readDataToEndOfFile()
    }

    func emit(valid: Bool, path: String, message: String, warnings: [String] = [], migrated: Bool = false) {
        let errors: [[String: Any]] = valid ? [] : [["path": path, "message": message]]
        let payload: [String: Any] = [
            "valid": valid,
            "errors": errors,
            "warnings": warnings,
            "migrated": migrated,
        ]
        if json {
            _ = printJSON(payload)
        } else if valid {
            print("valid")
        } else {
            print("\(path): \(message)")
        }
    }

    do {
        let decoded = try SoulTouchConfig.decode(from: data)
        try ConfigValidator.validate(decoded.config)
        let warnings = ConfigValidator.warnings(for: decoded.config)
        if json {
            _ = printJSON([
                "valid": true,
                "errors": [] as [[String: Any]],
                "warnings": warnings,
                "migrated": false,
            ])
        } else {
            print("valid")
        }
        return 0
    } catch let error as ConfigValidationError {
        emit(valid: false, path: error.path, message: error.message)
        return 0
    } catch {
        emit(valid: false, path: decodingErrorPath(error), message: "\(error)")
        return 0
    }
}

/// 把 Codable 的 codingPath 拼成与配置校验一致的字段 path，便于 Swift/JS 对照。
private func decodingErrorPath(_ error: Error) -> String {
    let context: DecodingError.Context?
    switch error {
    case DecodingError.typeMismatch(_, let ctx): context = ctx
    case DecodingError.valueNotFound(_, let ctx): context = ctx
    case DecodingError.keyNotFound(_, let ctx): context = ctx
    case DecodingError.dataCorrupted(let ctx): context = ctx
    default: context = nil
    }
    guard let context else { return "" }
    return context.codingPath.map(\.stringValue).joined(separator: ".")
}

// MARK: - 系统动作目录

private func actionsCommand(_ arguments: [String]) -> Int32 {
    if arguments.contains("--json") {
        let list: [[String: Any]] = SystemActionCatalog.actions.map { action in
            [
                "id": action.id,
                "label": action.label,
                "category": action.category,
                "kind": action.kind.rawValue,
                "detail": action.detail,
            ]
        }
        return printJSON(["actions": list]) ? 0 : 1
    }
    for action in SystemActionCatalog.actions {
        print("\(action.id)\t\(action.kind.rawValue)\t\(action.detail)\t\(action.label)")
    }
    return 0
}

// MARK: - 卸载清理

/// 把 SMAppService 的状态翻成短名，注销前后各打印一次，脚本与人都能看见。
private func loginItemStatusName(_ status: SMAppService.Status) -> String {
    switch status {
    case .enabled: return "enabled"
    case .requiresApproval: return "requiresApproval"
    case .notRegistered, .notFound: return "disabled"
    @unknown default: return "unknown"
    }
}

/// 注销登录项后返回退出码，供 `--uninstall-login-item` 使用。
///
/// 不创建 `NSApplication`，也不碰 App 的窗口、偏好与辅助功能；
/// 唯一动作是 `SMAppService.mainApp.unregister()`。
///
/// - 不在 `.app` 里：不调 `SMAppService`，原因写 stderr，退出码 2。
/// - 未登记：没有可注销的东西，打印前后状态后退出码 0。
/// - 注销抛错或注销后不是 `.notRegistered` / `.notFound`：原因写 stderr，退出码 2。
private func runUninstallLoginItem() -> Int32 {
    let appName = "SoulTouch"
    guard Bundle.main.bundleURL.pathExtension == "app" else {
        FileHandle.standardError.write(
            Data("登录项未清理：当前不在 .app 里运行，SMAppService 不可用。\n".utf8))
        return 2
    }

    let before = SMAppService.mainApp.status
    print("注销前 status=\(loginItemStatusName(before))")

    if before == .notRegistered || before == .notFound {
        print("注销后 status=disabled")
        print("登录项本来就没有登记，无需清理。")
        return 0
    }

    do {
        try SMAppService.mainApp.unregister()
    } catch {
        FileHandle.standardError.write(
            Data("登录项未清理：注销 SMAppService.mainApp 失败（\(error.localizedDescription)）。\n".utf8))
        FileHandle.standardError.write(
            Data("请去 系统设置 › 通用 › 登录项 移除 \(appName)。\n".utf8))
        return 2
    }

    let after = SMAppService.mainApp.status
    print("注销后 status=\(loginItemStatusName(after))")
    guard after == .notRegistered || after == .notFound else {
        FileHandle.standardError.write(
            Data("登录项未清理：注销后 status 仍为 \(loginItemStatusName(after))。\n".utf8))
        FileHandle.standardError.write(
            Data("请去 系统设置 › 通用 › 登录项 移除 \(appName)。\n".utf8))
        return 2
    }

    print("登录项已注销。")
    return 0
}

// MARK: - 入口

// 卸载清理：注销登录项后立即退出，不创建 NSApplication（避免无人值守时挂住）。
if CommandLine.arguments.contains("--uninstall-login-item") {
    exit(runUninstallLoginItem())
}

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.isEmpty {
    exit(MainActor.assumeIsolated { MenuBarApp.run() })
}

if arguments == ["--panel"] {
    exit(MainActor.assumeIsolated { MenuBarApp.run() })
}

// 安装后首次登记授权：LSUIElement 的后台 App 直接请求屏幕录制不会弹框，
// 所以先请求辅助功能，等 App 跑起来后把自身激活，再请求屏幕录制。
// 请求完不退出，照常进入常驻菜单栏模式。
if arguments == ["--request-permissions"] || arguments == ["--request-permissions", "--panel"] {
    exit(MainActor.assumeIsolated {
        Permissions.promptAccessibility()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                Permissions.requestScreenRecording()
            }
        }
        return MenuBarApp.run()
    })
}

if arguments.contains("--help") || arguments.contains("-h") {
    printUsage()
    exit(EXIT_SUCCESS)
}

switch arguments[0] {
case "selftest":
    exit(selftest())
case "preferences":
    exit(preferencesCommand(arguments))
case "doctor":
    if arguments.contains("--press-watch") { exit(MainActor.assumeIsolated { watchSystemPress() }) }
    let json = arguments.contains("--json")
    let watch = arguments.contains("--watch")
    if json && watch {
        print("--json and --watch cannot be combined")
        exit(2)
    }
    let snapshotPath = arguments.firstIndex(of: "--snapshot").flatMap { index in
        arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
    }
    exit(doctor(json: json, watch: watch, snapshotPath: snapshotPath))
case "windows":
    exit(windowsCommand(arguments))
case "focused":
    exit(focusedCommand(arguments))
case "activate":
    exit(activateCommand(arguments))
case "preview":
    exit(previewCommand(arguments))
case "demo":
    exit(demoCommand(arguments))
case "trackpad":
    exit(trackpadCommand(arguments))
case "panel":
    exit(panelCommand(arguments))
case "actions":
    exit(actionsCommand(arguments))
case "validate":
    exit(validateCommand(arguments))
default:
    print("Unknown command: \(arguments[0])")
    printUsage()
    exit(2)
}
