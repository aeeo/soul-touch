import SoulTouchCore
import SoulTouchPlatform
import AppKit
import Combine
import Foundation
import SwiftUI

/// 当前选中的对象：区域或手势，二者只会有一个。
enum PanelFocus: Equatable {
    case zone(String)
    case gesture(String)

    var zoneID: String? {
        if case .zone(let id) = self { return id }
        return nil
    }

    var gestureID: String? {
        if case .gesture(let id) = self { return id }
        return nil
    }
}

struct PanelStatus: Equatable {
    var gesturesEnabled: Bool
    var multitouchRunning: Bool
    var deviceCount: Int32
    var permissions: PermissionStatus
    var configPath: String
    var configError: String?
    var lastError: String?
    /// 滚动抑制的事件 tap 是否真的装上（用户打开开关不等于装成功）。
    var scrollGuardInstalled: Bool = false

    var blockingReason: String? {
        if configError != nil { return "配置错误" }
        if !multitouchRunning { return "触控板未运行" }
        if deviceCount == 0 { return "未检测到触控板" }
        if !permissions.accessibility { return "需授权辅助功能" }
        if !gesturesEnabled { return "手势已暂停" }
        return nil
    }
}

@MainActor
final class SpatialHeatmapModel: ObservableObject {
    @Published var map = SpatialHeatmap()
}

@MainActor
final class PanelModel: ObservableObject {
    @Published var focus: PanelFocus?
    @Published var config: SoulTouchConfig
    @Published var dirty = false
    @Published var error: String?
    @Published var notice: String?
    /// 菜单栏图标不可点时由启动兜底打开面板，顶部常驻提示 `⌃⌥T` 入口。
    @Published private(set) var menuBarFallbackNotice = false
    @Published var status: PanelStatus
    @Published private(set) var rawJSON = ""
    @Published private(set) var backups: [URL] = []
    @Published private(set) var usage: UsageArchive = .empty
    @Published private(set) var usageError: String?
    /// 面板可见时默认显示触点与热度；隐藏/最小化仍停止实时帧投递。
    @Published private(set) var showLiveOverlay = true
    @Published private(set) var showHeatmap = false
    /// 当前框选的区域；单选用它和 focus 一起表达。
    @Published private(set) var selectedZoneIDs: [String] = []
    @Published private(set) var externalChangePending = false
    /// 系统手势体检结果：面板、运行时与 MCP 用同一份评估。
    @Published private(set) var systemConflicts: SystemConflictReport?
    @Published private(set) var systemConflictsRefreshing = false
    @Published private(set) var recentGesture: (action: String, at: Date)?

    /// 实时 Canvas 独立观察它，30/60/120 帧不会带着整块面板重算。
    let live = LiveTouchModel()
    let spatial = SpatialHeatmapModel()
    @Published private(set) var heatmapError: String?
    private let heatmapStore: SpatialHeatmapStore?

    private let store: ConfigStore
    private let usageStore: UsageStore?
    private var activeConfig: SoulTouchConfig
    private var savedConfig: SoulTouchConfig
    private var savedRevision: ConfigStore.Revision?
    private let statusProvider: () -> PanelStatus
    /// 状态里带出来的配置错误与手动 reload 的错误分开，避免聚焦窗口把真实失败清掉。
    private var statusConfigError: String?
    private var localConfigError: String?
    private var windowVisible = false

    var onOpenAccessibility: (() -> Void)?
    var onOpenScreenRecording: (() -> Void)?
    var onOpenConfigDirectory: (() -> Void)?
    var onReload: ((ConfigLoadResult) -> Void)?
    var onSaved: ((ConfigLoadResult) -> Void)?
    var onSetGesturesEnabled: ((Bool) -> Void)?
    /// 请求重读系统手势设置；由 AppDelegate 接到 SystemPreferenceStore。
    var onRefreshSystemConflicts: (() -> Void)?

    /// 由 AppDelegate 接到 Coordinator：勾选实时且窗口可见时才投递帧。
    /// didSet 立即同步一次：窗口先 appear、后接 handler 时不会漏掉开启。
    var onLiveOverlayVisibilityChanged: ((Bool) -> Void)? {
        didSet { onLiveOverlayVisibilityChanged?(liveActive) }
    }

    private var liveActive = false

    init(
        store: ConfigStore,
        config: SoulTouchConfig,
        usageStore: UsageStore? = nil,
        heatmapStore: SpatialHeatmapStore? = nil,
        statusProvider: @escaping () -> PanelStatus
    ) {
        self.store = store
        self.usageStore = usageStore
        self.heatmapStore = heatmapStore
        self.config = config
        self.activeConfig = config
        self.savedConfig = config
        self.savedRevision = store.currentRevision
        self.statusProvider = statusProvider
        self.status = statusProvider()
        self.usage = usageStore?.snapshot() ?? .empty
        self.usageError = usageStore?.lastError
        refreshRawAndBackups()
        heatmapStore?.onChange = { [weak self] in
            Task { @MainActor in
                guard let self, self.windowVisible, self.showHeatmap else { return }
                self.refreshSpatialHeatmap()
            }
        }
        usageStore?.onChange = { [weak self] in
            Task { @MainActor in
                guard let self, self.windowVisible, self.showHeatmap else { return }
                self.refreshUsage()
            }
        }
    }

    func showMenuBarFallbackNotice() {
        menuBarFallbackNotice = true
    }

    func dismissMenuBarFallbackNotice() {
        menuBarFallbackNotice = false
    }

    // MARK: - 选择与叠加

    var selectedZoneID: String? { selectedZoneIDs.count == 1 ? selectedZoneIDs.first : nil }
    var selectedGestureID: String? { focus?.gestureID }
    var isMultiSelection: Bool { selectedZoneIDs.count > 1 }

    var selectedZone: TrackpadRegion? {
        guard let id = selectedZoneID else { return nil }
        return config.trackpad.regions.first { $0.id == id }
    }

    var selectedGesture: GestureBinding? {
        guard let id = selectedGestureID else { return nil }
        return config.gestures.first { $0.id == id }
    }

    var selectedGestureBinding: Binding<GestureBinding>? {
        guard let id = selectedGestureID else { return nil }
        return gestureBinding(id: id)
    }

    func refreshUsage() {
        usage = usageStore?.snapshot() ?? .empty
        usageError = usageStore?.lastError
    }

    /// 热力图只读这 30 天：区域 id → 触摸会话次数。
    var heatCounts: [String: Int] { usage.zoneTotals }

    /// 图例总数只统计当前还存在的区域，避免删/改区域后总数与画布格子对不上。
    var heatTotal: Int {
        let ids = Set(config.trackpad.regions.map(\.id))
        return usage.zoneTotals.reduce(0) { total, entry in
            ids.contains(entry.key) ? total + entry.value : total
        }
    }

    func setLiveOverlay(_ enabled: Bool) {
        guard showLiveOverlay != enabled else { return }
        showLiveOverlay = enabled
        if !enabled { live.reset() }
        updateLiveActive()
    }

    func setHeatmap(_ enabled: Bool) {
        guard showHeatmap != enabled else { return }
        showHeatmap = enabled
        if enabled { refreshSpatialHeatmap() }
    }

    private func refreshSpatialHeatmap() {
        spatial.map = heatmapStore?.snapshot() ?? SpatialHeatmap()
        let error = heatmapStore?.lastError
        if heatmapError != error { heatmapError = error }
    }
    func resetSpatialHeatmap() {
        heatmapStore?.reset()
        refreshSpatialHeatmap()
        notice = "已重置热力数据"
    }

    func setWindowVisible(_ visible: Bool) {
        guard windowVisible != visible else { return }
        windowVisible = visible
        if visible {
            refresh()
            if showHeatmap { refreshSpatialHeatmap() }
        }
        updateLiveActive()
        if !visible { live.reset() }
    }

    func selectZone(_ id: String) {
        guard config.trackpad.regions.contains(where: { $0.id == id }) else { return }
        focus = .zone(id)
        selectedZoneIDs = [id]
    }

    /// 右键已有选择时保留多选；右键其他格子时先切换到该格。
    func prepareContextSelection(regionID: String?) {
        guard let regionID else { clearFocus(); return }
        guard !selectedZoneIDs.contains(regionID) else { return }
        selectZone(regionID)
    }

    /// 画布框选：按画布从上到下的区域顺序保存，合并时用这套顺序。
    func selectZones(_ ids: [String]) {
        var seen = Set<String>()
        let ordered = config.trackpad.regions
            .map(\.id)
            .filter { ids.contains($0) && seen.insert($0).inserted }
        guard !ordered.isEmpty else {
            clearFocus()
            return
        }
        if ordered.count == 1 {
            selectZone(ordered[0])
            return
        }
        focus = nil
        selectedZoneIDs = ordered
    }

    func selectGesture(_ id: String) {
        guard let gesture = config.gestures.first(where: { $0.id == id }) else { return }
        if selectedZoneIDs.isEmpty, gesture.trigger.region != "any" {
            selectedZoneIDs = [gesture.trigger.region]
        }
        focus = .gesture(id)
    }

    func returnToRegion() {
        focus = selectedZoneID.map { .zone($0) }
    }

    func toggleZoneSelection(_ id: String) {
        if selectedZoneIDs == [id] { clearFocus() } else { selectZone(id) }
    }

    func clearFocus() {
        focus = nil
        selectedZoneIDs = []
    }

    private func updateLiveActive() {
        let next = windowVisible && showLiveOverlay
        guard next != liveActive else { return }
        liveActive = next
        onLiveOverlayVisibilityChanged?(next)
        if !next { live.reset() }
    }

    var isLiveActive: Bool { liveActive }

    // MARK: - 配置操作

    var configURL: URL { store.fileURL }

    func markDirty() {
        dirty = true
        error = nil
        notice = nil
    }

    /// 表单里的 `$model.config` 直接绑定不会经过 markDirty，这里统一比较已保存值。
    func configChanged(_ value: SoulTouchConfig) {
        if value != savedConfig {
            dirty = true
            error = nil
        } else {
            dirty = false
        }
    }

    var hasDraft: Bool { dirty || config != savedConfig }
    var diskRevision: ConfigStore.Revision? { store.diskRevision }

    @discardableResult
    func save() -> Bool {
        save(ifUnchangedSince: savedRevision)
    }

    @discardableResult
    func save(ifUnchangedSince revision: ConfigStore.Revision?) -> Bool {
        guard hasDraft else { return true }
        let result = store.save(config, ifUnchangedSince: revision)
        guard result.saved else {
            if result.conflict {
                externalChangePending = true
                error = nil
            } else {
                error = result.error
            }
            return false
        }
        dirty = false
        savedConfig = config
        savedRevision = result.revision
        externalChangePending = false
        clearLocalError()
        notice = result.backupURL == nil ? "已保存" : "已保存，旧配置已备份"
        error = nil
        refreshRawAndBackups()
        refresh()
        onSaved?(ConfigLoadResult(config: config, revision: result.revision))
        return true
    }

    func resetToDefault() {
        config = .example
        focus = nil
        selectedZoneIDs = []
        markDirty()
        notice = "已载入默认配置，保存后生效"
    }

    func reloadFromDisk(force: Bool = false) {
        if hasDraft && !force {
            error = "有未保存的修改。可先保存或放弃草稿。"
            return
        }
        let result = store.reload()
        guard result.valid else {
            onReload?(result)
            refresh()
            noteLocalError(result.error)
            return
        }
        config = result.config
        savedConfig = config
        savedRevision = result.revision
        dirty = false
        externalChangePending = false
        clearLocalError()
        reconcileFocus()
        notice = "已重新读取配置"
        error = nil
        refreshRawAndBackups()
        refresh()
        onReload?(result)
    }

    /// 关闭确认里的“放弃修改”：丢掉草稿，重新读盘；失败时退回最后一次已保存配置。
    func discardDraft() {
        let result = store.reload()
        if result.valid {
            config = result.config
            savedConfig = result.config
            savedRevision = result.revision
            dirty = false
            externalChangePending = false
            notice = nil
            clearLocalError()
            reconcileFocus()
        } else {
            config = savedConfig
            dirty = false
            externalChangePending = false
            notice = nil
            noteLocalError(result.error)
        }
        refreshRawAndBackups()
        refresh()
        onReload?(result)
    }

    /// 把读盘失败得到的配置错误登记为「本地错误」：窗口聚焦触发的 refresh 不会清掉它，
    /// 只有成功 reload/applyExternal/save 才清。
    private func noteLocalError(_ message: String?) {
        error = message
        localConfigError = message
    }

    private func clearLocalError() {
        if localConfigError != nil, error == localConfigError {
            error = nil
        }
        localConfigError = nil
    }

    /// AppDelegate 热加载后调用：用户没有未保存修改时直接覆盖草稿。
    func applyExternal(_ config: SoulTouchConfig, revision: ConfigStore.Revision? = nil) {
        activeConfig = config
        guard !hasDraft else {
            externalChangePending = config != savedConfig || revision != savedRevision
            return
        }
        self.config = config
        self.savedConfig = config
        self.savedRevision = revision
        externalChangePending = false
        clearLocalError()
        reconcileFocus()
        refreshRawAndBackups()
        refresh()
    }

    private func reconcileFocus() {
        let ids = Set(config.trackpad.regions.map(\.id))
        selectedZoneIDs.removeAll { !ids.contains($0) }
        switch focus {
        case .zone(let id):
            if !ids.contains(id) { returnToRegion() }
        case .gesture(let id):
            if !config.gestures.contains(where: { $0.id == id }) { returnToRegion() }
        case .none: break
        }
    }

    // MARK: - 实时叠加

    /// Coordinator 在手指队列算好 `TrackpadScene`，主线程只暂存给 LiveTouchModel。
    /// display link 再按屏幕刷新率取帧，面板其余部分不参与逐帧刷新。
    func ingestTrackpadScene(_ scene: TrackpadScene) {
        guard liveActive else { return }
        live.update(scene)
    }

    /// 仅预览/快照用：不接硬件，直接把合成场景放进画布。
    func showTrackpadPreview(_ scene: TrackpadScene) {
        live.showPreview(scene)
        if !showLiveOverlay { setLiveOverlay(true) }
    }

    func refresh() {
        status = statusProvider()
        if let configError = status.configError {
            if error == nil || error == statusConfigError {
                error = configError
            }
            statusConfigError = configError
        } else {
            if error == statusConfigError {
                error = localConfigError
            }
            statusConfigError = nil
        }
    }

    private func refreshRawAndBackups() {
        rawJSON = (try? String(contentsOf: store.fileURL, encoding: .utf8)) ?? ""
        backups = store.backups()
    }

    // MARK: - 区域

    var regionChoices: [(id: String, name: String)] {
        [("any", "任意区域")] + config.trackpad.regions.map { ($0.id, regionName($0.id)) }
    }

    var regionCount: Int { config.trackpad.regions.count }

    func regionName(_ id: String) -> String {
        if id == "any" { return "任意区域" }
        return ZoneLayout.addresses(in: config.trackpad.regions)[id] ?? id
    }

    func gestures(for regionID: String) -> [GestureBinding] {
        config.gestures.filter { $0.trigger.region == regionID }
    }

    func updateRegionName(id: String, name: String) {
        guard let index = config.trackpad.regions.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, config.trackpad.regions[index].name != trimmed else { return }
        config.trackpad.regions[index].name = trimmed
        markDirty()
    }

    /// 提交拖拽结果。先校验几何，失败不写。
    @discardableResult
    func applyRegions(_ regions: [TrackpadRegion]) -> Bool {
        guard regions != config.trackpad.regions else { return true }
        guard ZoneLayout.isValid(regions) else {
            error = "区域布局不合法：至少 8%，不能重叠，也不能超出触控板。"
            return false
        }
        let hadSelection = !selectedZoneIDs.isEmpty
        config.trackpad.regions = regions
        reconcileFocus()
        if hadSelection, selectedZoneIDs.isEmpty, let first = regions.first { selectZone(first.id) }
        markDirty()
        return true
    }

    func canInsertGridLine(axis: ZoneAxis, at coordinate: Double) -> Bool {
        ZoneLayout.insertingLine(in: config.trackpad.regions, axis: axis, at: coordinate,
                                 newIDs: nextRegionIDs(count: ZoneLayout.maximumRegions)) != nil
    }
    func insertGridLine(axis: ZoneAxis, at coordinate: Double) {
        guard let regions = ZoneLayout.insertingLine(in: config.trackpad.regions, axis: axis, at: coordinate,
                                                     newIDs: nextRegionIDs(count: ZoneLayout.maximumRegions)) else {
            error = "无法插入：最多 12 格，每格至少占 8%。"; return
        }
        _ = applyRegions(regions)
        notice = axis == .vertical ? "已插入一列" : "已插入一行"
    }
    func canRemoveGridLine(axis: ZoneAxis, at coordinate: Double) -> Bool {
        ZoneLayout.removalPairs(in: config.trackpad.regions, axis: axis, at: coordinate) != nil
    }
    func removeGridLine(axis: ZoneAxis, at coordinate: Double) {
        guard let pairs = ZoneLayout.removalPairs(in: config.trackpad.regions, axis: axis, at: coordinate) else {
            error = "相邻区域无法拼成矩形，不能合并这条分隔线。"; return
        }
        for pair in pairs { selectZones(pair); _ = mergeSelectedZones() }
        notice = axis == .vertical ? "已合并相邻列" : "已合并相邻行"
    }

    @discardableResult
    func splitSelectedRegion(axis: ZoneAxis) -> Bool {
        guard let id = selectedZoneID else {
            error = "先在画布上选一个区域。"
            return false
        }
        guard config.trackpad.regions.count < ZoneLayout.maximumRegions else {
            error = "最多 \(ZoneLayout.maximumRegions) 个区域。"
            return false
        }
        let newID = nextRegionIDs(count: 1)[0]
        guard let regions = ZoneLayout.split(
            regionID: id,
            axis: axis,
            in: config.trackpad.regions,
            newID: newID,
            newName: "新区域"
        ) else {
            error = "这个区域太小，放不下两个 8% 的格子。"
            return false
        }
        config.trackpad.regions = regions
        focus = .zone(newID)
        selectedZoneIDs = [newID]
        markDirty()
        notice = axis == .vertical ? "已加一列，可拖动分界线调整" : "已加一行，可拖动分界线调整"
        return true
    }

    // MARK: - 合并

    var canMergeSelection: Bool {
        selectedZoneIDs.count >= 2
            && ZoneLayout.merge(config.trackpad.regions, ids: selectedZoneIDs) != nil
    }

    /// 合并框选区域：保留左上区域的 id/名称，其余手势迁入，触发器冲突的停用。
    @discardableResult
    func mergeSelectedZones() -> Bool {
        guard selectedZoneIDs.count >= 2 else {
            error = "先框选至少两个区域。"
            return false
        }
        guard let merged = ZoneLayout.merge(
            config.trackpad.regions,
            ids: selectedZoneIDs
        ) else {
            error = "选中的区域拼不成矩形；补齐缺口再合并。"
            return false
        }

        var moved: [Int] = []
        for index in config.gestures.indices
        where merged.absorbedIDs.contains(config.gestures[index].trigger.region) {
            config.gestures[index].trigger.region = merged.targetID
            moved.append(index)
        }

        // 先登记没被移动的绑定，再按顺序接收移动过来的绑定；
        // 触发器冲突的移动绑定停用而不是删除，避免丢配置。
        var occupied = Set<String>()
        for index in config.gestures.indices
        where config.gestures[index].enabled && !moved.contains(index) {
            occupied.insert(config.gestures[index].trigger.canonicalKey)
        }
        var disabled = 0
        for index in moved where config.gestures[index].enabled {
            let key = config.gestures[index].trigger.canonicalKey
            if occupied.contains(key) {
                config.gestures[index].enabled = false
                disabled += 1
            } else {
                occupied.insert(key)
            }
        }

        let mergedCount = selectedZoneIDs.count
        config.trackpad.regions = merged.regions
        focus = .zone(merged.targetID)
        selectedZoneIDs = [merged.targetID]
        markDirty()
        var summary = "已合并 \(mergedCount) 个区域"
        if !moved.isEmpty { summary += "，\(moved.count) 条手势已迁入" }
        if disabled > 0 { summary += "，\(disabled) 条因触发器重复停用" }
        notice = summary
        return true
    }

    @discardableResult
    func addRegionInGap() -> Bool {
        guard config.trackpad.regions.count < ZoneLayout.maximumRegions else {
            error = "最多 \(ZoneLayout.maximumRegions) 个区域。"
            return false
        }
        guard let spot = ZoneLayout.freeSpot(in: config.trackpad.regions) else {
            error = "没有空白位置；先拖动分界线或拆分区域。"
            return false
        }
        let id = uniqueRegionID()
        let region = TrackpadRegion(
            id: id,
            name: "新区域",
            x: spot.x,
            y: spot.y,
            width: 0.16,
            height: 0.16
        )
        var regions = config.trackpad.regions
        regions.append(region)
        guard ZoneLayout.isValid(regions) else {
            error = "新区域与已有区域冲突。"
            return false
        }
        config.trackpad.regions = regions
        focus = .zone(id)
        selectedZoneIDs = [id]
        markDirty()
        return true
    }

    /// 删除区域：至少留 1 个；被手势引用时改「任意区域」。
    @discardableResult
    func deleteRegion(id: String) -> Bool {
        guard config.trackpad.regions.count > 1 else {
            error = "至少保留一个区域。"
            return false
        }
        guard config.trackpad.regions.contains(where: { $0.id == id }) else { return false }
        var moved: [Int] = []
        for index in config.gestures.indices where config.gestures[index].trigger.region == id {
            config.gestures[index].trigger.region = "any"
            moved.append(index)
        }
        var occupied = Set<String>()
        for index in config.gestures.indices
        where config.gestures[index].enabled && !moved.contains(index) {
            occupied.insert(config.gestures[index].trigger.canonicalKey)
        }
        var disabled = 0
        for index in moved where config.gestures[index].enabled {
            let key = config.gestures[index].trigger.canonicalKey
            if occupied.contains(key) {
                config.gestures[index].enabled = false
                disabled += 1
            } else {
                occupied.insert(key)
            }
        }
        config.trackpad.regions.removeAll { $0.id == id }
        if selectedZoneID == id {
            focus = config.trackpad.regions.first.map { .zone($0.id) }
        }
        selectedZoneIDs.removeAll { $0 == id }
        if selectedZoneIDs.isEmpty, let focusID = focus?.zoneID {
            selectedZoneIDs = [focusID]
        }
        markDirty()
        var summary = moved.isEmpty ? "已删除区域" : "已删除区域，\(moved.count) 条手势改为任意区域"
        if disabled > 0 { summary += "，\(disabled) 条因触发器重复停用" }
        notice = summary
        return true
    }

    func deleteSelectedRegion() -> Bool {
        guard let id = selectedZoneID else { return false }
        return deleteRegion(id: id)
    }

    @discardableResult
    func resetRegions() -> Bool {
        let regions = TrackpadConfig.defaultRegions
        let ids = Set(regions.map(\.id))
        var moved: [Int] = []
        for index in config.gestures.indices {
            let region = config.gestures[index].trigger.region
            if region != "any", !ids.contains(region) {
                config.gestures[index].trigger.region = "any"
                moved.append(index)
            }
        }
        var occupied = Set<String>()
        for index in config.gestures.indices
        where config.gestures[index].enabled && !moved.contains(index) {
            occupied.insert(config.gestures[index].trigger.canonicalKey)
        }
        var disabled = 0
        for index in moved where config.gestures[index].enabled {
            let key = config.gestures[index].trigger.canonicalKey
            if occupied.contains(key) {
                config.gestures[index].enabled = false
                disabled += 1
            } else {
                occupied.insert(key)
            }
        }
        config.trackpad.regions = regions
        focus = .zone("center")
        selectedZoneIDs = ["center"]
        markDirty()
        var summary = moved.isEmpty ? "已恢复默认 9 区" : "已恢复默认 9 区，\(moved.count) 条手势改为任意区域"
        if disabled > 0 { summary += "，\(disabled) 条因触发器重复停用" }
        notice = summary
        return true
    }

    func setRegionExact(id: String, field: RegionField, value: Double) {
        guard let index = config.trackpad.regions.firstIndex(where: { $0.id == id }) else { return }
        var region = config.trackpad.regions[index]
        switch field {
        case .x: region.x = value
        case .y: region.y = value
        case .width: region.width = value
        case .height: region.height = value
        }
        var regions = config.trackpad.regions
        regions[index] = region
        guard ZoneLayout.isValid(regions) else {
            error = "这个数值会让区域重叠或超出边界。"
            return
        }
        config.trackpad.regions = regions
        markDirty()
    }

    private func uniqueRegionID() -> String {
        nextRegionIDs(count: 1)[0]
    }

    /// 依次给出未占用的 region-N id；用于拆分。
    private func nextRegionIDs(count: Int) -> [String] {
        var ids: [String] = []
        var index = config.trackpad.regions.count + 1
        while ids.count < count {
            let id = "region-\(index)"
            if !config.trackpad.regions.contains(where: { $0.id == id }), !ids.contains(id) {
                ids.append(id)
            }
            index += 1
        }
        return ids
    }

    // MARK: - 手势

    func addGesture(regionID: String? = nil) {
        addGesture(
            regionID: regionID,
            fingers: 4,
            pattern: .tap(count: 1),
            action: .system(name: "missionControl")
        )
    }

    func addGesture(
        regionID: String?,
        fingers: Int,
        pattern: GesturePattern,
        action: GestureAction
    ) {
        let id = uniqueGestureID()
        let binding = GestureBinding(
            id: id,
            fingers: fingers,
            pattern: pattern,
            action: action,
            region: regionID ?? "any"
        )
        if fingers == 1 { config.engine.enableOneFinger = true }
        if fingers == 2 { config.engine.enableTwoFinger = true }
        config.gestures.append(binding)
        if let regionID, regionID != "any" { selectedZoneIDs = [regionID] }
        else if selectedZoneIDs.count > 1 { selectedZoneIDs = [] }
        focus = .gesture(id)
        markDirty()
    }

    @discardableResult
    func removeGesture(id: String) -> Bool {
        guard config.gestures.count > 1 else {
            error = "至少保留一条手势"
            return false
        }
        config.gestures.removeAll { $0.id == id }
        if selectedGestureID == id {
            returnToRegion()
        }
        markDirty()
        return true
    }

    func toggleGesture(id: String, enabled: Bool) {
        guard let index = config.gestures.firstIndex(where: { $0.id == id }) else { return }
        config.gestures[index].enabled = enabled
        if enabled {
            if config.gestures[index].trigger.fingers == 1 { config.engine.enableOneFinger = true }
            if config.gestures[index].trigger.fingers == 2 { config.engine.enableTwoFinger = true }
        }
        markDirty()
    }

    var gestureEditorIssue: String? {
        do { try ConfigValidator.validate(config); return nil }
        catch let issue as ConfigValidationError { return issue.message }
        catch { return String(describing: error) }
    }

    var conflictingGestureID: String? {
        guard let pair = GestureConflict.ambiguousPair(config.gestures), let id = selectedGesture?.id else { return nil }
        return pair.0.id == id ? pair.1.id : pair.1.id == id ? pair.0.id : nil
    }

    // MARK: - 系统手势冲突

    /// 后台刷新（前台/唤醒/配置）也点亮「检测中」，避免面板停在旧结果。
    func beginSystemConflictRefresh() {
        systemConflictsRefreshing = true
    }

    func applySystemConflicts(_ report: SystemConflictReport) {
        systemConflicts = report
        systemConflictsRefreshing = false
    }

    func requestSystemConflictRefresh() {
        systemConflictsRefreshing = true
        onRefreshSystemConflicts?()
    }

    /// 当前配置里该绑定的系统手势评估；没有快照时返回 nil。
    func systemAssessment(for binding: GestureBinding) -> SystemConflictAssessment? {
        systemConflicts?.assessment(for: binding.id)
    }

    var systemConflictSummary: (conflict: Int, potential: Int, unknown: Int, blocked: Int) {
        guard let report = systemConflicts else { return (0, 0, 0, 0) }
        var conflict = 0, potential = 0, unknown = 0
        for item in report.assessments where item.configuredEnabled {
            switch item.verdict {
            case .conflict: conflict += 1
            case .potential: potential += 1
            case .unknown: unknown += 1
            case .noKnownConflict: break
            }
        }
        return (conflict, potential, unknown, report.blockedBindingIds.count)
    }

    var systemConflictPolicy: SystemConflictPolicy {
        config.engine.systemConflictPolicy
    }

    func setBlockScrollWhileSwiping(_ enabled: Bool) {
        guard config.engine.blockScrollWhileSwiping != enabled else { return }
        config.engine.blockScrollWhileSwiping = enabled
        markDirty()
    }

    func setSystemConflictPolicy(_ policy: SystemConflictPolicy) {
        guard config.engine.systemConflictPolicy != policy else { return }
        config.engine.systemConflictPolicy = policy
        markDirty()
    }

    func sequenceWaitsForContinuation(id: String) -> Bool {
        guard let binding = config.gestures.first(where: { $0.id == id }) else { return false }
        return GestureConflict.hasContinuation(binding, in: config.gestures)
    }

    func applySwitcherGesturePreset(id: String) {
        guard let index = config.gestures.firstIndex(where: { $0.id == id }) else { return }
        config.gestures[index].trigger.operations = [GestureOperation(swipe: true, directions: [.left, .right])]
        markDirty()
    }

    func setGestureCount(id: String, count: Int) {
        guard (1...3).contains(count), let index = config.gestures.firstIndex(where: { $0.id == id }) else { return }
        let previous = config.gestures[index].trigger.operations
        let last = previous.last ?? GestureOperation()
        let prefix = previous.count > 1 ? previous[0] : GestureOperation()
        config.gestures[index].trigger.operations = Array(repeating: prefix, count: count - 1) + [last]
        markDirty()
    }

    func editGestureOperation(id: String, prefix: Bool, edit: (inout GestureOperation) -> Void) {
        guard let index = config.gestures.firstIndex(where: { $0.id == id }),
              !config.gestures[index].trigger.operations.isEmpty else { return }
        var operations = config.gestures[index].trigger.operations
        if prefix && operations.count > 1 {
            var operation = operations[0]
            edit(&operation)
            operation.swipe = false; operation.directions = []
            for offset in 0..<(operations.count - 1) { operations[offset] = operation }
        } else {
            edit(&operations[operations.count - 1])
        }
        config.gestures[index].trigger.operations = operations
        markDirty()
    }

    func gestureBinding(id: String) -> Binding<GestureBinding>? {
        guard config.gestures.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { [weak self] in
                guard let self else { return SoulTouchConfig.example.gestures[0] }
                return self.config.gestures.first(where: { $0.id == id })
                    ?? SoulTouchConfig.example.gestures[0]
            },
            set: { [weak self] value in
                guard let self else { return }
                guard let index = self.config.gestures.firstIndex(where: { $0.id == id }) else { return }
                self.config.gestures[index] = value
                self.markDirty()
            }
        )
    }

    func gestureTitle(_ binding: GestureBinding) -> String {
        switch binding.id {
        case "window-switcher": return "四指横向滑动"
        case "mission-control": return "调度中心"
        case "app-expose": return "App Exposé"
        case "show-desktop": return "显示桌面"
        case "lock-screen": return "锁定屏幕"
        case "tab-next": return "下一个标签页"
        case "corner-screenshot": return "区域截图"
        default:
            if binding.id.hasPrefix("gesture-") {
                let suffix = binding.id.dropFirst("gesture-".count)
                return "手势 \(suffix)"
            }
            return binding.id
        }
    }

    func noteRecognizedGesture(_ binding: GestureBinding) {
        recentGesture = (actionLabel(for: binding), Date())
    }

    func bindingStatus(for binding: GestureBinding) -> String {
        if !bindingMatches(savedConfig, binding: binding) { return "待保存" }
        if !bindingMatches(activeConfig, binding: binding) { return "与生效版本不同" }
        if !binding.enabled { return "已停用" }
        if let reason = status.blockingReason { return reason }
        guard let assessment = systemAssessment(for: binding) else { return "等待系统手势检测" }
        if assessment.blocked { return "已暂缓" }
        if assessment.verdict != .noKnownConflict { return assessment.verdict.label }
        return "可用"
    }

    private func bindingMatches(_ baseline: SoulTouchConfig, binding: GestureBinding) -> Bool {
        baseline.gestures.first(where: { $0.id == binding.id }) == binding
            && baseline.engine == config.engine
            && baseline.trackpad == config.trackpad
    }

    func operationLabel(_ operation: GestureOperation) -> String {
        var parts: [String] = []
        if operation.press != .any { parts.append(operation.press == .light ? "轻触" : "重触") }
        if operation.systemPress != .any { parts.append(operation.systemPress == .light ? "轻按" : "重按") }
        if operation.long { parts.append("长") }
        if operation.swipe { parts.append(operation.directions.map(\.arrow).joined()) }
        if parts.isEmpty { parts.append("接触") }
        return parts.joined(separator: " ")
    }

    func triggerLabel(for binding: GestureBinding) -> String {
        let region = regionName(binding.trigger.region)
        return "\(binding.trigger.fingers) 指 · " + binding.trigger.operations.map(operationLabel).joined(separator: " → ") + " · \(region)"
    }

    func actionLabel(for binding: GestureBinding) -> String {
        switch binding.action {
        case .switcher: return "窗口切换器"
        case .shortcut(let keys): return keys
        case .system(let name):
            return SystemActionCatalog.action(id: name)?.label ?? name
        case .app(let bundleId): return bundleId
        case .url(let url): return url
        case .run(let program, _): return program
        }
    }

    /// 画布单元格角标：第一个启用的区域手势，例如「轻点 → 区域截图」。
    func regionSummary(_ id: String) -> String? {
        guard let binding = config.gestures.first(where: {
            $0.enabled && $0.trigger.region == id
        }) else { return nil }
        return "\(patternLabel(binding.trigger.pattern)) → \(actionLabel(for: binding))"
    }

    func patternLabel(_ pattern: GesturePattern) -> String {
        switch pattern {
        case .sequence(let operations): return operations.map(operationLabel).joined(separator: " → ")
        case .tap(let count): return "\(count) 击"
        case .hold: return "长按"
        case .swipe(let axis, let direction):
            if let direction { return directionLabel(direction) }
            if let axis { return axis == .horizontal ? "横向" : "纵向" }
            return "滑动"
        }
    }

    private func directionLabel(_ direction: SwipeDirection) -> String {
        switch direction {
        case .left: return "向左"
        case .right: return "向右"
        case .up: return "向上"
        case .down: return "向下"
        default: return direction.arrow
        }
    }

    private func uniqueGestureID() -> String {
        var index = config.gestures.count + 1
        while config.gestures.contains(where: { $0.id == "gesture-\(index)" }) {
            index += 1
        }
        return "gesture-\(index)"
    }

    // MARK: - 系统动作

    var actionCatalog: [SystemActionDefinition] { SystemActionCatalog.actions }
}

enum RegionField {
    case x, y, width, height
}

extension GestureAction {
    var typeName: String {
        switch self {
        case .switcher: return "switcher"
        case .shortcut: return "shortcut"
        case .system: return "system"
        case .app: return "app"
        case .url: return "url"
        case .run: return "run"
        }
    }
}
