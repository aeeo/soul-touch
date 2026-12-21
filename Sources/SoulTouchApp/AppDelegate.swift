import SoulTouchCore
import SoulTouchPlatform
import AppKit
import ApplicationServices
import Foundation
import ServiceManagement

/// 菜单栏 App 的装配层：单实例锁、配置、触摸源、菜单、权限、睡眠唤醒与退出清理。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var applicationLock: ApplicationLock?
    private var configStore: ConfigStore?
    private var runtime: RuntimeStatus?
    private var mruStore: MRUStore?
    private var windowCache: WindowCache?
    private var switcher: SwitcherController?
    private var scrollGuard: ScrollGuard?
    private var coordinator: GestureCoordinator?
    private var usageStore: UsageStore?
    private var heatmapStore: SpatialHeatmapStore?
    private var systemPressMonitor: SystemPressMonitor?
    private var multitouch: MultitouchSource?
    private var menuBar: MenuBarController?
    private var controlPanel: ControlPanelWindowController?
    private var panelModel: PanelModel?
    private var preferenceStore: SystemPreferenceStore?
    private var panelHotKey: PanelHotKeyController?
    private var menuBarFallbackChecked = false
    private var pendingPanelOpen = false

    private var config = SoulTouchConfig.example
    private var configValid = false
    private var permissions = PermissionStatus(accessibility: false, screenRecording: false)
    private var gesturesEnabled = true
    private var accessibilityPromptShown = false
    private var observers: [NSObjectProtocol] = []
    private var signalSources: [DispatchSourceSignal] = []

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menuBarDeadline = DispatchTime.now() + 2
        // 菜单栏常驻；打开控制面板时才切到 regular，让 Dock 临时出现。
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
        installSignalHandlers()

        guard let lock = ApplicationLock.acquire() else {
            showAlreadyRunningAlert()
            NSApp.terminate(nil)
            return
        }
        applicationLock = lock

        let store = ConfigStore()
        configStore = store
        let load = store.loadOrCreate()
        config = load.config
        configValid = load.valid
        if load.createdDefault {
            AppLog.info("配置缺失，已写入默认配置：\(store.fileURL.path)")
        }
        if let error = load.error {
            AppLog.error(error)
        }

        let heatmap = SpatialHeatmapStore()
        heatmapStore = heatmap
        let usage = UsageStore()
        usageStore = usage
        let runtime = RuntimeStatus()
        self.runtime = runtime

        permissions = Permissions.status()
        let multitouchInfo = MultitouchSource.query()
        gesturesEnabled = configValid && config.engine.enabled

        let mru = MRUStore()
        mruStore = mru
        let cache = WindowCache(mru: mru, scope: config.switcher.scope)
        windowCache = cache
        let switcher = SwitcherController(config: config.switcher)
        self.switcher = switcher
        let scrollGuard = ScrollGuard()
        self.scrollGuard = scrollGuard

        runtime.writeStartup(
            configPath: store.fileURL.path,
            configValid: configValid,
            configError: load.error,
            permissions: permissions,
            devices: multitouchInfo.deviceCount,
            gesturesEnabled: gesturesEnabled
        )

        let coordinator = GestureCoordinator(
            config: config,
            paused: !gesturesEnabled,
            switcher: switcher,
            windowCache: cache,
            mru: mru,
            runtime: runtime,
            scrollGuard: scrollGuard,
            usageStore: usage,
            heatmapStore: heatmap,
            isAccessibilityTrusted: { [weak self] in
                self?.accessibilityTrusted() ?? AXIsProcessTrusted()
            },
            onAccessibilityRequired: { [weak self] in
                self?.promptForAccessibilityOnce()
            },
            onMenuRefresh: { [weak self] in
                self?.refreshMenu()
            }
        )
        self.coordinator = coordinator

        // 首次快照完成前先按 related unknown 暂缓：不能先执行一次再补警告。
        coordinator.applyConflictReport(
            SystemConflictEvaluator.report(
                config: config,
                snapshot: .unavailable(generation: 0, note: "系统手势快照尚未读取，相关绑定按 unknown 暂缓")
            ),
            config: config
        )

        let preferences = SystemPreferenceStore()
        self.preferenceStore = preferences
        preferences.onStart = { [weak self] in
            Task { @MainActor in self?.panelModel?.beginSystemConflictRefresh() }
        }
        preferences.onUpdate = { [weak self] snapshot in
            Task { @MainActor in self?.applySystemSnapshot(snapshot) }
        }

        let menuBar = MenuBarController()
        self.menuBar = menuBar
        configureMenu(menuBar)
        installPanelHotKey()

        let source = MultitouchSource()
        source.onFrame = { [weak coordinator] frame in
            coordinator?.ingest(frame)
        }
        multitouch = source
        if source.start() {
            let info = MultitouchSource.query()
            runtime.updateDevices(info.deviceCount)
            AppLog.info("MultitouchSupport 已启动，设备数 \(info.deviceCount)")
        } else {
            let message = source.startError ?? "MultitouchSupport 启动失败"
            AppLog.error(message)
            runtime.recordError(message)
        }

        if permissions.accessibility {
            cache.refresh()
        } else {
            let message = "辅助功能未授权：无法枚举或切换窗口"
            AppLog.warn(message)
            runtime.recordError(message)
        }

        let pressMonitor = SystemPressMonitor()
        pressMonitor.onSample = { [weak coordinator] sample in
            if let stage = sample.stage { coordinator?.ingestSystemPress(stage: stage, timestamp: sample.timestamp) }
        }
        systemPressMonitor = pressMonitor
        configureSystemPressMonitor()

        configureScrollGuard()
        installObservers()

        store.startWatching { [weak self] result in
            self?.applyConfiguration(result, source: "热加载")
        }

        refreshMenu()

        let statusProvider: () -> PanelStatus = { [weak self] in
            guard let self else {
                return PanelStatus(
                    gesturesEnabled: false,
                    multitouchRunning: false,
                    deviceCount: 0,
                    permissions: PermissionStatus(accessibility: false, screenRecording: false),
                    configPath: store.fileURL.path,
                    configError: nil,
                    lastError: nil
                )
            }
            return PanelStatus(
                gesturesEnabled: self.gesturesEnabled,
                multitouchRunning: self.multitouch?.isRunning ?? false,
                deviceCount: self.runtime?.snapshot.devices ?? 0,
                permissions: self.permissions,
                configPath: store.fileURL.path,
                configError: self.configValid ? nil : store.lastError,
                lastError: self.runtime?.snapshot.lastError,
                scrollGuardInstalled: self.scrollGuard?.isInstalled ?? false
            )
        }
        let panelModel = PanelModel(store: store, config: config, usageStore: usage, heatmapStore: heatmap, statusProvider: statusProvider)
        panelModel.onOpenAccessibility = { [weak self] in
            Permissions.openSettings(anchor: .accessibility)
            self?.recheckPermissions(force: true)
        }
        panelModel.onOpenScreenRecording = { [weak self] in
            Permissions.openSettings(anchor: .screenRecording)
            self?.recheckPermissions(force: true)
        }
        panelModel.onOpenConfigDirectory = { [weak self] in
            self?.openConfigDirectory()
        }
        panelModel.onReload = { [weak self] result in
            self?.applyConfiguration(result, source: "控制面板")
        }
        panelModel.onSaved = { [weak self] result in
            self?.applyConfiguration(result, source: "控制面板")
        }
        panelModel.onSetGesturesEnabled = { [weak self] enabled in
            self?.setGesturesEnabled(enabled)
        }
        panelModel.onRefreshSystemConflicts = { [weak self] in
            self?.refreshSystemConflicts(reason: "控制面板手动刷新")
        }
        coordinator.onGestureRecognized = { [weak panelModel] binding in
            panelModel?.noteRecognizedGesture(binding)
        }
        self.panelModel = panelModel
        self.controlPanel = ControlPanelWindowController(model: panelModel)
        panelModel.onLiveOverlayVisibilityChanged = { [weak coordinator] visible in
            coordinator?.setVisualizationEnabled(visible)
        }
        coordinator.setVisualizationHandler { [weak panelModel] scene in
            panelModel?.ingestTrackpadScene(scene)
        }
        // 首次快照未完成前按相关 unknown 处理：不先执行再补警告。
        applySystemReport(
            SystemConflictEvaluator.report(
                config: config,
                snapshot: .unavailable(generation: 0, note: "系统手势快照尚未读取，相关绑定按 unknown 暂缓")
            )
        )
        refreshSystemConflicts(reason: "启动")

        if ProcessInfo.processInfo.arguments.contains("--panel") {
            pendingPanelOpen = true
        }
        if pendingPanelOpen {
            pendingPanelOpen = false
            openControlPanel()
        }

        // 只有无参数启动才做兜底：显式 --panel 是用户已经自己打开了。
        if ProcessInfo.processInfo.arguments.dropFirst().isEmpty {
            if menuBar.isStatusItemHidden {
                openPanelIfStatusItemUnreachable()
            } else {
                DispatchQueue.main.asyncAfter(deadline: menuBarDeadline) { [weak self] in
                    self?.openPanelIfStatusItemUnreachable()
                }
            }
        }

        AppLog.info(
            "SoulTouch \(SoulTouchCore.version) pid \(getpid())，配置 \(store.fileURL.path)"
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelHotKey?.uninstall()
        configStore?.stopWatching()
        switcher?.hide()
        systemPressMonitor?.stop()
        multitouch?.stop()
        coordinator?.shutdown()
        usageStore?.flush()
        heatmapStore?.flush()
        scrollGuard?.uninstall()
        runtime?.recordEvent("SoulTouch 退出")
        applicationLock?.release()
        AppLog.info("SoulTouch 已退出")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controlPanel?.confirmClosingDraft(forQuit: true) == false ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - 装配

    private func configureMenu(_ menuBar: MenuBarController) {
        menuBar.onOpenControlPanel = { [weak self] in
            self?.openControlPanel()
        }
        menuBar.onToggleGestures = { [weak self] in
            self?.toggleGestures()
        }
        menuBar.onReloadConfig = { [weak self] in
            self?.reloadConfiguration()
        }
        menuBar.onOpenAccessibilitySettings = { [weak self] in
            NotificationCenter.default.post(name: .soulTouchDidOpenSystemSettings, object: nil)
            Permissions.openSettings(anchor: .accessibility)
            self?.recheckPermissions(force: true)
        }
        menuBar.onOpenScreenRecordingSettings = { [weak self] in
            NotificationCenter.default.post(name: .soulTouchDidOpenSystemSettings, object: nil)
            Permissions.openSettings(anchor: .screenRecording)
            self?.recheckPermissions(force: true)
        }
        menuBar.onOpenConfigDirectory = { [weak self] in
            self?.openConfigDirectory()
        }
        menuBar.onToggleLaunchAtLogin = { [weak self] in
            self?.toggleLaunchAtLogin()
        }
        menuBar.onQuit = {
            NSApp.terminate(nil)
        }
        menuBar.onMenuWillOpen = { [weak self] in
            self?.recheckPermissions(force: false)
        }
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "关于 SoulTouch",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let openItem = NSMenuItem(
            title: "打开控制面板",
            action: #selector(openControlPanelFromMenu),
            keyEquivalent: "0"
        )
        openItem.target = self
        appMenu.addItem(openItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "退出 SoulTouch",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openControlPanelFromMenu() {
        openControlPanel()
    }

    /// 注册 `⌃⌥T`。失败不拦启动：菜单第一项标「快捷键被占用」，菜单入口照常可用。
    private func installPanelHotKey() {
        let controller = PanelHotKeyController()
        panelHotKey = controller
        controller.install { [weak self] in
            self?.toggleControlPanel()
        }
        if !controller.isRegistered {
            let status = controller.registration?.status ?? -1
            AppLog.warn("控制面板热键 \(PanelHotKey.display) 注册失败（OSStatus \(status)）：菜单将标记被占用")
        }
        refreshMenu()
    }

    /// 热键是开关：面板已开就关，常驻或最小化时打开。
    private func toggleControlPanel() {
        guard let controlPanel, let window = controlPanel.window else {
            pendingPanelOpen = true
            openControlPanel()
            return
        }
        if window.isVisible && !window.isMiniaturized {
            window.performClose(nil)
            return
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        openControlPanel()
    }

    /// 启动 2 秒后仍拿不到可点的状态项：说明图标被刘海或别的图标挤掉了。
    /// 只触发一次，打开面板并留下 `⌃⌥T` 提示，不反复抢焦点。
    private func openPanelIfStatusItemUnreachable() {
        guard !menuBarFallbackChecked else { return }
        menuBarFallbackChecked = true
        guard let menuBar, !menuBar.isStatusItemClickable else { return }
        AppLog.warn("菜单栏图标不可点：自动打开控制面板，并提示用 \(PanelHotKey.display)")
        panelModel?.showMenuBarFallbackNotice()
        openControlPanel()
    }

    private func openControlPanel() {
        guard let controlPanel else {
            pendingPanelOpen = true
            return
        }
        controlPanel.show()
        refreshSystemConflicts(reason: "打开控制面板")
    }

    /// `soultouch://panel`，供 MCP / 外部 Agent 唤醒原生面板。
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == "soultouch" && $0.host == "panel" }) else { return }
        pendingPanelOpen = true
        openControlPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openControlPanel()
        return true
    }

    private func installObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        observers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.recheckPermissions(force: false)
                    self?.windowCache?.refresh()
                    // 切到系统设置时旧快照失效；回到本 App 的 didBecomeActive 会重新读取。
                    let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if activated?.bundleIdentifier == "com.apple.systempreferences" {
                        // 用户去改设置：只失效，不在同一刻读回来，否则拿到的还是改动前的值。
                        self?.preferenceStore?.invalidate(reason: "切到系统设置，返回后重新读取")
                        return
                    }
                    // 菜单栏 App 可能一直不激活，不能只等 didBecomeActive：
                    // 从设置回到任何应用都补读一次，让 stale 状态有可达的恢复路径。
                    if let store = self?.preferenceStore, !store.snapshot.fresh {
                        self?.refreshSystemConflicts(reason: "回到前台应用，补读系统手势快照")
                    }
                }
            }
        )

        observers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.coordinator?.suspendForSleep()
                    self.switcher?.hide()
                    self.multitouch?.stop()
                    self.scrollGuard?.uninstall()
                    self.runtime?.recordEvent("系统睡眠：已停止触摸源与滚动拦截")
                    self.refreshMenu()
                }
            }
        )

        observers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleWake()
                }
            }
        )


        observers.append(
            NotificationCenter.default.addObserver(
                forName: .soulTouchDidOpenSystemSettings,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.preferenceStore?.invalidate(reason: "已打开系统设置，返回后重新读取")
                }
            }
        )

        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.recheckPermissions(force: false)
                    self?.refreshMenu()
                    // 从系统设置回到 App：重新读取，解除的冲突从下一次完整会话恢复。
                    self?.refreshSystemConflicts(reason: "App 回到前台")
                }
            }
        )
    }

    private func installSignalHandlers() {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        for number in [SIGTERM, SIGINT] {
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - 菜单状态

    private func refreshMenu() {
        guard let menuBar, let store = configStore, let runtime else { return }
        let state = MenuBarController.State(
            version: SoulTouchCore.version,
            configPath: store.fileURL.path,
            configValid: configValid,
            configError: store.lastError,
            accessibility: permissions.accessibility,
            screenRecording: permissions.screenRecording,
            gesturesEnabled: gesturesEnabled,
            launchAtLogin: launchAtLoginIsEnabled(),
            lastError: runtime.snapshot.lastError,
            multitouchRunning: multitouch?.isRunning ?? false,
            deviceCount: MultitouchSource.query().deviceCount,
            hotKeyConflict: panelHotKey.map { !$0.isRegistered } ?? false
        )
        menuBar.update(state)
    }

    private func toggleGestures() {
        setGesturesEnabled(!gesturesEnabled)
    }

    private func setGesturesEnabled(_ enabled: Bool) {
        guard !enabled || configValid else {
            openControlPanel()
            return
        }
        guard enabled != gesturesEnabled else { return }
        gesturesEnabled = enabled
        coordinator?.setPaused(!enabled)
        runtime?.setGesturesEnabled(enabled)
        panelModel?.refresh()
        refreshMenu()
        AppLog.info(enabled ? "手势已启用" : "手势已暂停")
    }

    private func reloadConfiguration() {
        guard let store = configStore else { return }
        let result = store.reload()
        applyConfiguration(result, source: "手动")
    }

    private func applyConfiguration(_ result: ConfigLoadResult, source: String) {
        guard let store = configStore, let runtime else { return }

        guard result.revision == store.currentRevision else { return }

        let previousEngineEnabled = config.engine.enabled
        let previouslyValid = configValid
        config = result.config
        configValid = result.valid

        if result.valid {
            if !previouslyValid || config.engine.enabled != previousEngineEnabled {
                gesturesEnabled = config.engine.enabled
            }
            panelModel?.applyExternal(config, revision: result.revision)
            coordinator?.apply(config: config, paused: !gesturesEnabled)
            windowCache?.updateScope(config.switcher.scope)
            configureScrollGuard()
            configureSystemPressMonitor()
            runtime.updateConfig(path: store.fileURL.path, valid: true, error: nil)
            applySystemReport(
                SystemConflictEvaluator.report(
                    config: config,
                    snapshot: preferenceStore?.snapshot
                        ?? .unavailable(generation: 0, note: "系统手势快照尚未读取")
                )
            )
            refreshSystemConflicts(reason: "配置更新")
            runtime.recordEvent("配置已更新（\(source)）")
            AppLog.info("配置已更新（\(source)）：\(store.fileURL.path)")
            if permissions.accessibility {
                windowCache?.refresh()
            }
        } else {
            gesturesEnabled = false
            coordinator?.setPaused(true)
            runtime.setGesturesEnabled(false)
            runtime.updateConfig(
                path: store.fileURL.path,
                valid: false,
                error: result.error
            )
            AppLog.error("配置\(source)失败，保留上一次有效配置：\(result.error ?? "unknown")")
        }

        panelModel?.refresh()
        refreshMenu()
    }

    // MARK: - 权限

    private func accessibilityTrusted() -> Bool {
        recheckPermissions(force: false)
        return permissions.accessibility
    }

    private func recheckPermissions(force: Bool) {
        let status = Permissions.status()
        guard force || status != permissions else { return }

        let previous = permissions
        permissions = status
        runtime?.updatePermissions(status)
        AppLog.info(
            "权限状态：辅助功能=\(status.accessibility)，屏幕录制=\(status.screenRecording)"
        )

        if status.accessibility != previous.accessibility {
            if status.accessibility {
                configureSystemPressMonitor()
                runtime?.recordEvent("辅助功能已授权")
                windowCache?.refresh()
            } else {
                systemPressMonitor?.stop()
                coordinator?.permissionsRevoked()
                runtime?.recordError("辅助功能未授权：无法枚举或切换窗口")
            }
        }

        configureScrollGuard()
        refreshMenu()
    }

    private func promptForAccessibilityOnce() {
        guard !accessibilityPromptShown else { return }
        accessibilityPromptShown = true

        let alert = NSAlert()
        alert.messageText = "需要辅助功能权限"
        alert.informativeText = """
        SoulTouch 只有在获得辅助功能权限后，才能读取窗口标题、显示切换器并在松手时激活窗口。\
        请在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 SoulTouch。
        """
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            Permissions.openSettings(anchor: .accessibility)
        }
        refreshMenu()
    }

    private func configureSystemPressMonitor() {
        guard let monitor = systemPressMonitor else { return }
        if permissions.accessibility && config.gestures.contains(where: { $0.enabled && $0.trigger.requiresSystemPress }) {
            _ = monitor.start()
            if !monitor.canObserveGlobally { runtime?.recordError("系统按压监听未就绪，请检查辅助功能授权后重启。") }
        } else { monitor.stop() }
    }

    // MARK: - 系统手势冲突

    /// 触发一次偏好读取；连发在 SystemPreferenceStore 内合并。
    private func refreshSystemConflicts(reason: String) {
        preferenceStore?.refresh(reason: reason)
    }

    private func applySystemSnapshot(_ snapshot: SystemPreferenceSnapshot) {
        applySystemReport(SystemConflictEvaluator.report(config: config, snapshot: snapshot))
    }

    /// 同一份评估同时交给运行时（执行复核）、面板（展示）与 runtime.json（MCP 诊断）。
    private func applySystemReport(_ report: SystemConflictReport) {
        if configValid {
            coordinator?.applyConflictReport(report, config: config)
        }
        panelModel?.applySystemConflicts(report)
        runtime?.updateSystemConflicts(
            report,
            scrollGuard: RuntimeScrollGuardState(
                configured: config.engine.blockScrollWhileSwiping,
                installed: scrollGuard?.isInstalled ?? false,
                active: scrollGuard?.isActive ?? false
            )
        )
    }

    private func configureScrollGuard() {
        guard let scrollGuard else { return }

        let shouldInstall = permissions.accessibility && config.engine.blockScrollWhileSwiping
        if shouldInstall {
            if !scrollGuard.isInstalled {
                _ = scrollGuard.install()
            }
            scrollGuard.setSessionEnabled(
                gesturesEnabled && config.engine.blockScrollWhileSwiping
            )
        } else {
            scrollGuard.setSessionEnabled(false)
            if scrollGuard.isInstalled {
                scrollGuard.uninstall()
            }
        }
    }

    private func handleWake() {
        AppLog.info("系统唤醒，重启触摸源")
        recheckPermissions(force: true)

        guard let multitouch else { return }
        if multitouch.restart() {
            let info = MultitouchSource.query()
            runtime?.updateDevices(info.deviceCount)
            AppLog.info("MultitouchSupport 已重启，设备数 \(info.deviceCount)")
        } else {
            let message = multitouch.startError ?? "MultitouchSupport 唤醒后重启失败"
            AppLog.error(message)
            runtime?.recordError(message)
        }

        configureScrollGuard()
        if permissions.accessibility {
            windowCache?.refresh()
        }
        runtime?.recordEvent("系统唤醒：触摸源已重启")
        refreshSystemConflicts(reason: "系统唤醒")
        refreshMenu()
    }

    // MARK: - 菜单动作

    private func openConfigDirectory() {
        guard let store = configStore else { return }
        let directory = store.fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        NSWorkspace.shared.open(directory)
    }

    private func launchAtLoginIsEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    private func toggleLaunchAtLogin() {
        guard let runtime else { return }

        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                runtime.recordEvent("已关闭登录时启动")
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    runtime.recordEvent(
                        "登录时启动已提交，等待系统设置确认",
                        level: .warning
                    )
                } else {
                    runtime.recordEvent("已开启登录时启动")
                }
            }
        } catch {
            let message = "登录时启动设置失败：\(error.localizedDescription)"
            AppLog.error(message)
            runtime.recordError(message)
        }
        refreshMenu()
    }

    private func showAlreadyRunningAlert() {
        FileHandle.standardError.write(
            Data("SoulTouch 已在运行（单实例锁被占用），退出。\n".utf8)
        )

        let alert = NSAlert()
        alert.messageText = "SoulTouch 已在运行"
        alert.informativeText = "同一时间只允许一个 SoulTouch 菜单栏进程。"
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)

        // 自动收掉提示：从终端/自动化启动第二个实例时不能无限等待点击。
        let timer = Timer(timeInterval: 2.0, repeats: false) { _ in
            NSApp.abortModal()
        }
        RunLoop.main.add(timer, forMode: .common)
        alert.runModal()
        timer.invalidate()
    }
}
