import AppKit
import SoulTouchCore
import SoulTouchPlatform
import XCTest
@testable import SoulTouchApp

final class PanelModelTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soul-touch-panel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("config.json")
        try SoulTouchConfig.encoder().encode(SoulTouchConfig.example).write(to: fileURL)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @MainActor
    func testSequencePrefixAndLastConditionsPersistIndependently() throws {
        let model = makeModel { nil }
        let id = "corner-screenshot"
        model.setGestureCount(id: id, count: 3)
        model.editGestureOperation(id: id, prefix: true) { $0.press = .light; $0.long = true }
        model.editGestureOperation(id: id, prefix: false) { $0.systemPress = .hard; $0.swipe = true; $0.directions = [.right, .upRight] }
        let operations = try XCTUnwrap(model.config.gestures.first { $0.id == id }).trigger.operations
        XCTAssertEqual(operations.count, 3)
        XCTAssertEqual(operations[0], operations[1])
        XCTAssertEqual(operations[0].press, .light)
        XCTAssertEqual(operations[0].systemPress, .any)
        XCTAssertEqual(operations[2].systemPress, .hard)
        model.save()
        XCTAssertNil(model.error)
        let saved = try SoulTouchConfig.decode(from: Data(contentsOf: fileURL)).config
        XCTAssertEqual(saved.gestures.first { $0.id == id }?.trigger.operations, operations)
        model.setGestureCount(id: id, count: 1)
        XCTAssertEqual(model.config.gestures.first { $0.id == id }?.trigger.operations, [operations[2]])
    }

    @MainActor
    func testRegionSelectionSurvivesGestureEditingAndBack() {
        let model = makeModel { nil }
        model.toggleZoneSelection("center")
        model.selectGesture("window-switcher")
        XCTAssertEqual(model.selectedZoneID, "center")
        XCTAssertEqual(model.selectedZoneIDs, ["center"])
        XCTAssertNotNil(model.selectedGesture)
        model.returnToRegion()
        XCTAssertEqual(model.selectedZoneID, "center")
        XCTAssertNil(model.selectedGesture)
        model.addGesture(regionID: "center")
        XCTAssertEqual(model.selectedZoneID, "center")
        XCTAssertNotNil(model.selectedGesture)
        model.returnToRegion()
        model.toggleZoneSelection("center")
        XCTAssertTrue(model.selectedZoneIDs.isEmpty)
        XCTAssertNil(model.focus)
    }

    @MainActor
    func testDisablingAndDeletingBindingKeepRegionSelection() {
        let model = makeModel { nil }
        model.selectZone("top-left")
        model.toggleGesture(id: "window-switcher", enabled: false)
        XCTAssertEqual(model.selectedZoneID, "top-left")
        model.selectGesture("window-switcher")
        XCTAssertTrue(model.removeGesture(id: "window-switcher"))
        XCTAssertEqual(model.selectedZoneID, "top-left")
        XCTAssertNil(model.selectedGesture)
    }

    @MainActor
    func testNativeMenuItemInvokesRetainedHandler() {
        _ = NSApplication.shared
        var invoked = false
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(BoardMenuItem("绑定手势…") { invoked = true })
        menu.performActionForItem(at: 0)
        XCTAssertTrue(invoked)
    }

    @MainActor
    func testContextClickPreservesMultiSelectionAndSelectsOutsideCell() {
        let model = makeModel { nil }
        model.selectZones(["top-left", "top"])
        let selection = model.selectedZoneIDs
        model.prepareContextSelection(regionID: "top-left")
        XCTAssertEqual(model.selectedZoneIDs, selection)
        XCTAssertTrue(model.canMergeSelection)
        model.prepareContextSelection(regionID: "center")
        XCTAssertEqual(model.selectedZoneIDs, ["center"])
        XCTAssertEqual(model.selectedZoneID, "center")
        model.prepareContextSelection(regionID: nil)
        XCTAssertTrue(model.selectedZoneIDs.isEmpty)
        XCTAssertNil(model.focus)
        XCTAssertFalse(model.dirty)
    }

    @MainActor
    func testContextClickFromGestureSelectsRegionThenSplitAndSave() throws {
        let model = makeModel { nil }
        model.selectGesture("window-switcher")
        model.prepareContextSelection(regionID: "center")
        XCTAssertNil(model.selectedGesture)
        XCTAssertTrue(model.splitSelectedRegion(axis: .vertical))
        XCTAssertEqual(model.regionCount, 10)
        model.save()
        let saved = try SoulTouchConfig.decoder().decode(SoulTouchConfig.self, from: Data(contentsOf: fileURL))
        XCTAssertEqual(saved.trackpad.regions.count, 10)
    }

    @MainActor
    func testEnablingLowFingerGestureEnablesEngineAndPersists() throws {
        let model = makeModel { nil }
        XCTAssertFalse(model.config.engine.enableOneFinger)
        model.toggleGesture(id: "corner-screenshot", enabled: true)
        XCTAssertTrue(model.config.engine.enableOneFinger)
        model.save()
        let saved = try SoulTouchConfig.decoder().decode(SoulTouchConfig.self, from: Data(contentsOf: fileURL))
        XCTAssertTrue(saved.engine.enableOneFinger)
        XCTAssertTrue(saved.gestures.first { $0.id == "corner-screenshot" }!.enabled)
    }

    @MainActor
    func testEnablingTwoFingerGestureAndDisablingDoesNotDisableOtherBindings() {
        let model = makeModel { nil }
        model.config.gestures[0].trigger.fingers = 2
        model.config.gestures[0].enabled = false
        model.toggleGesture(id: "window-switcher", enabled: true)
        XCTAssertTrue(model.config.engine.enableTwoFinger)
        model.toggleGesture(id: "window-switcher", enabled: false)
        XCTAssertTrue(model.config.engine.enableTwoFinger)
        XCTAssertFalse(model.config.gestures[0].enabled)
        model.toggleGesture(id: "missing", enabled: true)
        XCTAssertFalse(model.config.engine.enableOneFinger)
    }

    /// 外部把配置修好后再刷新，状态里带出来的错误条要消失。
    @MainActor
    func testRefreshClearsStaleConfigErrorAfterExternalFix() {
        var configError: String? = "配置无效：JSON 解析失败"
        let model = makeModel { configError }

        model.refresh()
        XCTAssertEqual(model.error, "配置无效：JSON 解析失败")

        configError = nil
        model.refresh()
        XCTAssertNil(model.error)

        model.refresh()
        XCTAssertNil(model.error)
    }

    /// 临时提示（例如校验提示）不该被刷新清掉，也不该被状态错误顶掉。
    @MainActor
    func testRefreshKeepsTransientMessage() {
        var configError: String?
        let model = makeModel { configError }

        model.error = "至少保留一条手势"
        model.refresh()
        XCTAssertEqual(model.error, "至少保留一条手势")

        configError = "盘上配置无效"
        model.refresh()
        XCTAssertEqual(model.error, "至少保留一条手势")
    }

    /// 手动 reload 的失败是「本地错误」：窗口聚焦触发的 refresh 不能清掉它，
    /// 只有真正重新读取成功才清。
    @MainActor
    func testReloadFailurePersistsAcrossRefreshUntilReload() throws {
        let model = makeModel { nil }
        try Data("{".utf8).write(to: fileURL)

        model.reloadFromDisk(force: true)
        XCTAssertNotNil(model.error)

        model.refresh()
        XCTAssertNotNil(model.error, "聚焦刷新不能把读盘失败吞掉")

        try SoulTouchConfig.encoder().encode(SoulTouchConfig.example).write(to: fileURL)
        model.reloadFromDisk(force: true)
        XCTAssertNil(model.error)
    }

    /// 放弃修改时读盘失败也一样：修好文件后重新放弃修改才清错误。
    @MainActor
    func testDiscardDraftFailureClearsAfterRetry() throws {
        let model = makeModel { nil }
        try Data("{".utf8).write(to: fileURL)

        model.discardDraft()
        XCTAssertNotNil(model.error)
        model.refresh()
        XCTAssertNotNil(model.error)

        try SoulTouchConfig.encoder().encode(SoulTouchConfig.example).write(to: fileURL)
        model.discardDraft()
        XCTAssertNil(model.error)
    }

    /// 外部热加载/应用新配置时，手动错误也要清掉。
    @MainActor
    func testApplyExternalClearsManualError() throws {
        let model = makeModel { nil }
        try Data("{".utf8).write(to: fileURL)
        model.reloadFromDisk(force: true)
        XCTAssertNotNil(model.error)

        model.applyExternal(.example)
        XCTAssertNil(model.error)
    }

    @MainActor
    func testDeleteRegionRemapsGesturesToAny() {
        let model = makeModel { nil }
        XCTAssertEqual(model.config.trackpad.regions.count, 9)

        XCTAssertTrue(model.deleteRegion(id: "top-right"))
        XCTAssertEqual(model.config.trackpad.regions.count, 8)
        XCTAssertFalse(model.config.trackpad.regions.contains { $0.id == "top-right" })
        let screenshot = model.config.gestures.first { $0.id == "corner-screenshot" }
        XCTAssertEqual(screenshot?.trigger.region, "any")
    }

    @MainActor
    func testResetRegionsRemapsOrphanedBindings() {
        let model = makeModel { nil }
        var config = model.config
        config.trackpad.regions = [TrackpadRegion(id: "custom", name: "自定义", x: 0, y: 0, width: 1, height: 1)]
        config.gestures[0].trigger.region = "custom"
        model.config = config

        XCTAssertTrue(model.resetRegions())
        XCTAssertEqual(model.config.trackpad.regions.count, 9)
        XCTAssertEqual(model.config.gestures[0].trigger.region, "any")
        XCTAssertEqual(model.selectedZoneID, "center")
    }

    @MainActor
    func testSplitSelectedRegionAddsZone() {
        let model = makeModel { nil }
        model.selectZone("center")
        XCTAssertTrue(model.splitSelectedRegion(axis: .vertical))
        XCTAssertEqual(model.config.trackpad.regions.count, 10)
        XCTAssertTrue(model.config.trackpad.regions.contains { $0.id.hasPrefix("region-") })
        XCTAssertTrue(model.dirty)
    }

    @MainActor
    func testApplyInvalidRegionsIsRejected() {
        let model = makeModel { nil }
        let invalid = [
            TrackpadRegion(id: "a", name: "A", x: 0, y: 0, width: 0.6, height: 0.6),
            TrackpadRegion(id: "b", name: "B", x: 0.5, y: 0.5, width: 0.6, height: 0.6),
        ]
        XCTAssertFalse(model.applyRegions(invalid))
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.config.trackpad.regions.count, 9)
    }

    @MainActor
    func testLiveOverlayDefaultsOnButStopsWhenWindowHidden() {
        let model = makeModel { nil }
        var visibility: [Bool] = []
        model.onLiveOverlayVisibilityChanged = { visibility.append($0) }
        XCTAssertTrue(model.showLiveOverlay)
        XCTAssertFalse(model.showHeatmap)
        XCTAssertFalse(model.isLiveActive)
        model.setWindowVisible(true)
        XCTAssertTrue(model.isLiveActive)
        XCTAssertEqual(visibility, [false, true])
        model.setWindowVisible(false)
        XCTAssertFalse(model.isLiveActive)
        XCTAssertEqual(visibility, [false, true, false])

    }

    /// 不勾实时时即使收到场景也不能更新画布；开关只影响叠加层。
    @MainActor
    func testTrackpadSceneIsIgnoredWhileOverlayIsOff() {
        let model = makeModel { nil }
        model.setLiveOverlay(false)
        model.setWindowVisible(true)
        model.ingestTrackpadScene(TrackpadScene.demo())
        XCTAssertTrue(model.live.frame.scene.isEmpty)
    }

    @MainActor
    func testMergeSelectedZonesRemapsGesturesAndDisablesConflicts() {
        let model = makeModel { nil }
        model.addGesture(
            regionID: "top-left",
            fingers: 4,
            pattern: .tap(count: 2),
            action: .system(name: "missionControl")
        )
        model.addGesture(
            regionID: "top",
            fingers: 4,
            pattern: .tap(count: 2),
            action: .system(name: "appExpose")
        )
        let movedID = model.config.gestures.last?.id

        model.selectZones(["top-left", "top"])
        XCTAssertTrue(model.canMergeSelection)
        XCTAssertTrue(model.mergeSelectedZones())
        XCTAssertEqual(model.config.trackpad.regions.count, 8)
        XCTAssertEqual(model.selectedZoneIDs, ["top-left"])
        XCTAssertEqual(
            model.config.gestures.first(where: { $0.id == movedID })?.trigger.region,
            "top-left"
        )

        let duplicated = model.config.gestures.filter {
            $0.trigger.fingers == 4 && $0.trigger.pattern == .tap(count: 2)
        }
        XCTAssertEqual(duplicated.filter(\.enabled).count, 1, "同触发器只保留一条启用")
    }

    @MainActor
    func testCreatingGestureClearsMultiSelection() {
        let model = makeModel { nil }
        model.selectZones(["top-left", "top"])
        XCTAssertTrue(model.isMultiSelection)

        model.addGesture(regionID: nil)
        XCTAssertFalse(model.isMultiSelection)
        XCTAssertNotNil(model.selectedGestureID)
        XCTAssertNil(model.selectedZoneID)
    }

    @MainActor
    func testApplyValidRegionsReplacesLayout() {
        let model = makeModel { nil }
        model.selectZone("center")
        let only = [TrackpadRegion(id: "only", name: "整块", x: 0, y: 0, width: 1, height: 1)]
        XCTAssertTrue(model.applyRegions(only))
        XCTAssertEqual(model.config.trackpad.regions.count, 1)
        XCTAssertEqual(model.selectedZoneID, "only")
        XCTAssertTrue(model.dirty)
    }

    @MainActor
    func testSetRegionExactRejectsOutOfBounds() {
        let model = makeModel { nil }
        let before = model.config.trackpad.regions.first { $0.id == "center" }!
        model.setRegionExact(id: "center", field: .width, value: 0.8)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.config.trackpad.regions.first { $0.id == "center" }?.width, before.width)

        model.setRegionExact(id: "center", field: .width, value: 0.5)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.config.trackpad.regions.first { $0.id == "center" }?.width, 0.5)
        XCTAssertTrue(model.dirty)
    }

    @MainActor
    func testAddRegionInGapOnlyWhenThereIsSpace() {
        let model = makeModel { nil }
        XCTAssertFalse(model.addRegionInGap())
        XCTAssertNotNil(model.error)

        var regions = ZoneLayout.defaultRegions()
        regions.removeAll { $0.id == "center" }
        XCTAssertTrue(model.applyRegions(regions))
        XCTAssertTrue(model.addRegionInGap())
        XCTAssertEqual(model.config.trackpad.regions.count, 9)
        XCTAssertTrue(model.selectedZoneID?.hasPrefix("region-") ?? false)
    }

    @MainActor
    func testHeatmapAndLiveAreOnByDefaultWithExistingUsage() {
        let usage = UsageStore(fileURL: directory.appendingPathComponent("usage.json"))
        usage.record(zoneID: "center", at: Date())
        usage.flush()
        let store = ConfigStore(fileURL: fileURL)
        let model = PanelModel(
            store: store,
            config: .example,
            usageStore: usage
        ) {
            PanelStatus(
                gesturesEnabled: true,
                multitouchRunning: true,
                deviceCount: 1,
                permissions: PermissionStatus(accessibility: true, screenRecording: true),
                configPath: self.fileURL.path,
                configError: nil,
                lastError: nil
            )
        }
        var live: [Bool] = []
        model.onLiveOverlayVisibilityChanged = { live.append($0) }
        model.setWindowVisible(true)
        XCTAssertTrue(model.isLiveActive)
        XCTAssertFalse(model.showHeatmap)
        model.refreshUsage()
        XCTAssertEqual(model.usage.total, 1)
        XCTAssertEqual(model.heatCounts["center"], 1)
        XCTAssertTrue(live.contains(true))
        model.ingestTrackpadScene(.demo())
        _ = model.live.tick()
        XCTAssertFalse(model.live.frame.scene.isEmpty)
        model.setWindowVisible(false)
        XCTAssertFalse(model.isLiveActive)
        XCTAssertTrue(model.live.frame.scene.isEmpty)

    }

    @MainActor
    func testExternalSaveKeepsDraftAndRequiresFreshConfirmation() throws {
        let model = makeModel { nil }
        model.config.trackpad.regions[0].name = "面板草稿"
        let externalStore = ConfigStore(fileURL: fileURL)
        var external = SoulTouchConfig.example
        external.trackpad.regions[0].name = "外部版本一"
        XCTAssertTrue(externalStore.save(external).saved)

        XCTAssertFalse(model.save(), "独立写入发生在 watcher 通知之前也必须挡住")
        XCTAssertTrue(model.externalChangePending)
        XCTAssertEqual(model.config.trackpad.regions[0].name, "面板草稿")
        let reviewed = try XCTUnwrap(model.diskRevision)

        external.trackpad.regions[0].name = "外部版本二"
        XCTAssertTrue(externalStore.save(external).saved)
        XCTAssertFalse(model.save(ifUnchangedSince: reviewed))
        XCTAssertTrue(model.hasDraft)
        XCTAssertEqual(try SoulTouchConfig.decode(from: Data(contentsOf: fileURL)).config, external)

        XCTAssertTrue(model.save(ifUnchangedSince: try XCTUnwrap(model.diskRevision)))
        XCTAssertFalse(model.hasDraft)
        XCTAssertFalse(model.externalChangePending)
        let backup = try XCTUnwrap(externalStore.backups().last)
        XCTAssertEqual(try SoulTouchConfig.decode(from: Data(contentsOf: backup)).config, external)
        XCTAssertEqual(try SoulTouchConfig.decode(from: Data(contentsOf: fileURL)).config.trackpad.regions[0].name, "面板草稿")
    }

    @MainActor
    func testExternalReloadOnlyDiscardsDraftWhenExplicit() throws {
        let model = makeModel { nil }
        model.config.trackpad.regions[0].name = "面板草稿"
        let externalStore = ConfigStore(fileURL: fileURL)
        var external = SoulTouchConfig.example
        external.trackpad.regions[0].name = "磁盘配置"
        let write = externalStore.save(external)
        XCTAssertTrue(write.saved)
        model.applyExternal(external, revision: write.revision)

        model.reloadFromDisk()
        XCTAssertTrue(model.hasDraft)
        XCTAssertEqual(model.config.trackpad.regions[0].name, "面板草稿")
        model.reloadFromDisk(force: true)
        XCTAssertEqual(model.config, external)
        XCTAssertFalse(model.hasDraft)
        model.config.trackpad.regions[0].name = "基于新版的草稿"
        XCTAssertTrue(model.save())
    }

    @MainActor
    func testDiscardPublishesDiskResultToRuntime() throws {
        let model = makeModel { nil }
        model.config.trackpad.regions[0].name = "草稿"
        let externalStore = ConfigStore(fileURL: fileURL)
        var external = SoulTouchConfig.example
        external.trackpad.regions[0].name = "外部配置"
        XCTAssertTrue(externalStore.save(external).saved)
        var notified: ConfigLoadResult?
        model.onReload = { notified = $0 }

        model.discardDraft()
        XCTAssertEqual(notified?.config, external)
        XCTAssertEqual(notified?.revision, externalStore.currentRevision)

        try Data("{".utf8).write(to: fileURL)
        model.reloadFromDisk()
        XCTAssertEqual(notified?.valid, false)
    }

    @MainActor
    func testBindingStatusDoesNotTreatDraftAsActive() throws {
        let model = makeModel { nil }
        let binding = try XCTUnwrap(model.config.gestures.first)
        model.toggleGesture(id: binding.id, enabled: false)
        let edited = try XCTUnwrap(model.config.gestures.first)
        XCTAssertEqual(model.bindingStatus(for: edited), "待保存")
        model.discardDraft()

        model.toggleGesture(id: model.config.gestures[1].id, enabled: false)
        var external = SoulTouchConfig.example
        external.gestures[0].enabled.toggle()
        model.applyExternal(external)
        XCTAssertEqual(model.bindingStatus(for: binding), "与生效版本不同")
        let actuallyRecognized = GestureBinding(id: binding.id, fingers: 4, pattern: .tap(count: 1),
                                                action: .system(name: "missionControl"), region: "any")
        model.noteRecognizedGesture(actuallyRecognized)
        XCTAssertEqual(model.recentGesture?.action, model.actionLabel(for: actuallyRecognized))
    }

    @MainActor
    private func makeModel(configError: @escaping () -> String?) -> PanelModel {
        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)
        return PanelModel(store: store, config: .example) {
            PanelStatus(
                gesturesEnabled: true,
                multitouchRunning: true,
                deviceCount: 1,
                permissions: PermissionStatus(accessibility: true, screenRecording: true),
                configPath: self.fileURL.path,
                configError: configError(),
                lastError: nil
            )
        }
    }
}