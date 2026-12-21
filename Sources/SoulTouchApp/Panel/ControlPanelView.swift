import SoulTouchCore
import SoulTouchPlatform
import AppKit
import SwiftUI

struct ControlPanelView: View {
    @ObservedObject var model: PanelModel

    @State private var showAdvanced = false
    @State private var confirmDiscard = false
    @State private var confirmExternalChange = false
    @State private var reviewedRevision: ConfigStore.Revision?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var toast: String?
    @State private var toastToken = UUID()

    var body: some View {
        ZStack(alignment: .bottom) {
            PanelBackdrop()

            GeometryReader { geo in
                let layout = PanelLayout(size: geo.size, bannerCount: bannerCount)
                VStack(spacing: 0) {
                    PanelHeader(model: model, showAdvanced: $showAdvanced)

                    if model.menuBarFallbackNotice {
                        Banner(
                            icon: "menubar.rectangle",
                            tint: .orange,
                            text: "菜单栏图标可能被刘海挡住，可用 ⌃⌥T 打开",
                            actionTitle: "知道了"
                        ) {
                            model.dismissMenuBarFallbackNotice()
                        }
                    }

                    if model.externalChangePending {
                    Banner(
                        icon: "arrow.triangle.2.circlepath",
                        tint: .orange,
                        text: "磁盘上的配置已变化，当前草稿还没保存。",
                        actionTitle: "处理变更…"
                    ) {
                        reviewedRevision = model.diskRevision
                        confirmExternalChange = true
                    }
                }
                if let error = model.error {
                    Banner(
                        icon: "exclamationmark.triangle.fill",
                        tint: .orange,
                        text: error,
                        actionTitle: "关闭"
                    ) {
                        model.error = nil
                    }
                }

                    mainRow(height: layout.mainHeight, inspectorWidth: layout.inspectorWidth)
                        .padding(.horizontal, PanelTheme.pagePadding)
                        .padding(.bottom, 16)

                    Spacer(minLength: 0)
                    footer
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }

            if let toast {
                PanelToast(text: toast, kind: .success)
                    .padding(.bottom, 58)
                    .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: model.config) { _, value in
            model.configChanged(value)
        }
        .onChange(of: model.notice) { _, value in
            guard let value else { return }
            let token = UUID()
            toastToken = token
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
                toast = value
            }
            Task {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard toastToken == token else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { toast = nil }
                model.notice = nil
            }
        }
        .sheet(isPresented: $showAdvanced) {
            AdvancedSheet(model: model)
        }
        .onExitCommand {
            if model.selectedGesture != nil { model.returnToRegion() } else { model.clearFocus() }
        }
        .alert("磁盘上有新版配置", isPresented: $confirmExternalChange) {
            Button("保留草稿", role: .cancel) {}
            Button("载入磁盘新版", role: .destructive) { model.reloadFromDisk(force: true) }
            Button("备份新版并覆盖") { model.save(ifUnchangedSince: reviewedRevision) }
        } message: {
            Text("载入新版会丢弃草稿。覆盖会先备份磁盘上的配置。如果配置又被修改，保存会再次暂停。")
        }
        .confirmationDialog(
            "放弃未保存的修改？",
            isPresented: $confirmDiscard,
            titleVisibility: .visible
        ) {
            Button("放弃修改", role: .destructive) {
                model.discardDraft()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("盘上的配置不会被修改。")
        }
    }

    // MARK: - 主区域

    private func mainRow(height: CGFloat, inspectorWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 18) {
            GeometryReader { left in
                BoardPane(model: model)
                    .frame(height: min(height, left.size.width / PanelTheme.boardAspect + 88))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            PanelInspector(model: model)
                .frame(width: inspectorWidth)
                .frame(maxHeight: .infinity)

        }
        .frame(height: height)
        .layoutPriority(1)
    }

    /// 顶部 Banner 约 40pt；从主区里让出来，保证页脚始终可见。
    private var bannerCount: Int {
        var count = 0
        if model.menuBarFallbackNotice { count += 1 }
        if model.externalChangePending { count += 1 }
        if model.error != nil { count += 1 }
        return count
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.dirty ? Color.orange : PanelTheme.accent)
                .frame(width: 6, height: 6)
            Text(model.dirty ? "有未保存修改" : "已保存")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            if model.dirty {
                Button("放弃") { confirmDiscard = true }
                    .buttonStyle(PanelQuietButtonStyle())
            }
            Button("保存") { model.save() }
                .buttonStyle(PanelPrimaryButtonStyle())
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!model.dirty || model.externalChangePending)


        }
        .padding(.horizontal, PanelTheme.pagePadding)
        .padding(.vertical, 9)
        .background {
            Rectangle()
                .fill(.thinMaterial)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
                }
        }
    }
}

/// 右侧编辑器占满可用高度，左侧画布与列表共享空间。
private struct PanelLayout {
    let mainHeight: CGFloat
    let inspectorWidth: CGFloat

    init(size: CGSize, bannerCount: Int) {
        mainHeight = max(180, size.height - 84 - 46 - 16 - CGFloat(bannerCount) * 40)
        inspectorWidth = min(390, max(360, size.width * 0.34))
    }
}

// MARK: - 头部

private struct PanelHeader: View {
    @ObservedObject var model: PanelModel
    @Binding var showAdvanced: Bool
    @State private var showStatus = false
    @State private var showSystemGestures = false

    private var conflictSummary: (conflict: Int, potential: Int, unknown: Int, blocked: Int) {
        model.systemConflictSummary
    }

    private var conflictColor: Color {
        if conflictSummary.conflict > 0 { return .red }
        if conflictSummary.potential > 0 { return .orange }
        if conflictSummary.unknown > 0 { return .yellow }
        return .secondary
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "rectangle.3.group")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PanelTheme.accent)
                Text("SoulTouch")
                    .font(.system(size: 17, weight: .semibold))
            }
            Spacer(minLength: 12)
            permissionButton("辅助功能", granted: model.status.permissions.accessibility, action: model.onOpenAccessibility)
            permissionButton("屏幕录制", granted: model.status.permissions.screenRecording, action: model.onOpenScreenRecording)
            Button { showSystemGestures = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(conflictColor)
                    Text("系统手势")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    if conflictSummary.blocked > 0 {
                        Text("\(conflictSummary.blocked) 条暂缓")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(conflictColor)
                    }
                }
            }
            .buttonStyle(.plain)
            .help("打开系统手势体检")
            PanelStatusPill(model: model, showStatus: $showStatus)
            Button {
                showAdvanced = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 26)
            }
            .buttonStyle(.plain)
            .help("更多设置")
        }
        .padding(.leading, PanelTheme.pagePadding)
        .padding(.trailing, PanelTheme.pagePadding)
        .padding(.top, 32)
        .padding(.bottom, 8)
        .frame(height: 84)
        .sheet(isPresented: $showSystemGestures) {
            SystemGestureSheet(model: model)
        }
    }
    private func permissionButton(_ title: String, granted: Bool, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            HStack(spacing: 4) {
                Image(systemName: granted ? "checkmark.shield" : "exclamationmark.shield")
                Text(title + (granted ? " · 已授权" : " · 需授权"))
            }
            .font(.system(size: 10.5))
            .foregroundStyle(granted ? Color.secondary : .orange)
        }
        .buttonStyle(.plain)
        .help("打开" + title + "设置")
    }

}

private struct PanelStatusPill: View {
    @ObservedObject var model: PanelModel
    @Binding var showStatus: Bool

    private var color: Color { model.status.blockingReason == nil ? PanelTheme.accentDeep : .orange }
    private var label: String { model.status.blockingReason ?? "手势运行中" }

    var body: some View {
        Button {
            showStatus.toggle()
        } label: {
            HStack {
                HStack(spacing: 7) {
                    Circle()
                        .fill(color)
                        .frame(width: 6.5, height: 6.5)
                        .shadow(color: color.opacity(0.7), radius: 4)
                    Text(label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showStatus, arrowEdge: .top) {
            StatusPopover(model: model)
        }
    }
}

private struct StatusPopover: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(model.status.multitouchRunning ? PanelTheme.accent : .orange)
                    .frame(width: 7, height: 7)
                Text(model.status.blockingReason ?? "手势运行中")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("v\(SoulTouchCore.version)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 7) {
                statusRow("设备", "\(model.status.deviceCount) 个")
                statusRow("辅助功能", model.status.permissions.accessibility ? "已授权" : "未授权")
                statusRow("屏幕录制", model.status.permissions.screenRecording ? "已授权" : "未授权")
            }

            PanelDivider()

            Toggle(
                "启用手势",
                isOn: Binding(
                    get: { model.status.gesturesEnabled },
                    set: { model.onSetGesturesEnabled?($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)

            if !model.status.permissions.accessibility {
                Button("打开辅助功能设置…") { model.onOpenAccessibility?() }
                    .buttonStyle(PanelQuietButtonStyle())
            }
            if !model.status.permissions.screenRecording {
                Button("打开屏幕录制设置…") { model.onOpenScreenRecording?() }
                    .buttonStyle(PanelQuietButtonStyle())
            }

            Button("重新读取配置") { model.reloadFromDisk() }
                .buttonStyle(PanelQuietButtonStyle())

            Text(model.configURL.path)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(3)
        }
        .padding(16)
        .frame(width: 300)
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 11, weight: .medium))
        }
    }
}

// MARK: - 可交互图例

private struct BoardLegend: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        HStack(spacing: 8) {
            LayerLegend(title: "实时触点", symbol: "hand.draw", enabled: model.showLiveOverlay,
                        toggle: { model.setLiveOverlay(!model.showLiveOverlay) })
            LayerLegend(title: "热力图", symbol: "flame", enabled: model.showHeatmap,
                        toggle: { model.setHeatmap(!model.showHeatmap) }, reset: model.resetSpatialHeatmap)
        }
    }
}

private struct LayerLegend: View {
    let title: String
    let symbol: String
    let enabled: Bool
    var toggle: () -> Void
    var reset: (() -> Void)? = nil
    @State private var show = false
    @State private var overLabel = false
    @State private var overPopover = false
    @State private var confirmReset = false
    @State private var hoverToken = UUID()
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title)
                if reset != nil {
                    LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 32, height: 4).clipShape(Capsule())
                }
            }
            .font(.system(size: 10.5, weight: enabled ? .semibold : .regular))
            .foregroundStyle(enabled ? PanelTheme.accent : Color.secondary)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(PanelTheme.accent.opacity(enabled ? 0.1 : 0), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityValue(enabled ? "已显示" : "已隐藏")
        .onHover { value in
            overLabel = value
            if value { hoverToken = UUID(); show = true } else { closeLater() }
        }
        .popover(isPresented: $show, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Button(enabled ? "关闭显示" : "打开显示", action: toggle)
                    .buttonStyle(PanelQuietButtonStyle())
                if reset != nil {
                    Text("按真实触摸位置累计，绿 → 黄 → 红\n显示开关不影响累计")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Divider()
                    Button("重置数据…", role: .destructive) { confirmReset = true }
                }
            }
            .padding(16)
            .onHover { value in
                overPopover = value
                if value { hoverToken = UUID() } else { closeLater() }
            }
            .confirmationDialog("清空所有累计热力数据？", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("重置数据", role: .destructive) { reset?() }
                Button("取消", role: .cancel) {}
            }
        }
    }
    private func closeLater() {
        let token = UUID(); hoverToken = token
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if hoverToken == token && !overLabel && !overPopover && !confirmReset { show = false }
        }
    }
}

// MARK: - 画布

private struct BoardPane: View {
    @ObservedObject var model: PanelModel
    @State private var showRegionEditor = false
    @State private var deleteRegionID: String?
    @State private var confirmReset = false

    @State private var edgeAxis: ZoneAxis?
    @State private var edgeCoordinate: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("区域", selection: Binding(
                    get: { model.selectedZoneID ?? "any" },
                    set: { model.selectZones($0 == "any" ? [] : [$0]) }
                )) {
                    ForEach(model.regionChoices, id: \.id) { region in
                        Text(region.name).tag(region.id)
                    }
                }
                .fixedSize()
                Spacer()
                BoardLegend(model: model)
            }
            .padding(.horizontal, 2)

            GeometryReader { geo in
                let height = min(geo.size.height, geo.size.width / PanelTheme.boardAspect)
                let width = height * PanelTheme.boardAspect
                TrackpadBoard(
                    trackpad: model.config.trackpad,
                    live: model.live,
                    showLive: model.showLiveOverlay,
                    showHeatmap: model.showHeatmap,
                    spatial: model.spatial,
                    selectedZoneIDs: Set(model.selectedZoneIDs),
                    summaries: summaries,
                    preview: preview,
                    onSelectZones: { model.selectZones($0) },
                    onToggleZone: { model.toggleZoneSelection($0) },
                    onRegionsChanged: { model.applyRegions($0) },
                    contextMenu: makeContextMenu
                )
                .frame(width: width, height: height)
                .overlay(alignment: .topLeading) {
                    if let axis = edgeAxis {
                        edgeMenu(axis: axis, coordinate: edgeCoordinate, size: CGSize(width: width, height: height))
                    }
                }
                // Track the composite bounds, including the menu that appears above the board.
                // Tracking only the board makes entering the menu end hover and remove itself.
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        if point.y < 30 {
                            edgeAxis = .vertical; edgeCoordinate = Double(point.x / max(1, width))
                        } else if point.x < 36 {
                            edgeAxis = .horizontal; edgeCoordinate = Double(point.y / max(1, height))
                        } else { edgeAxis = nil }
                    case .ended: edgeAxis = nil
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                if let recent = model.recentGesture {
                    Text("最近识别").foregroundStyle(.secondary)
                    Text(recent.action).fontWeight(.medium).lineLimit(1)
                    Text(recent.at, style: .time).monospacedDigit().foregroundStyle(.secondary)
                } else if let reason = model.status.blockingReason {
                    Text(reason)
                } else {
                    Text("做一次已启用的手势，这里会显示识别结果。")
                }
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showRegionEditor) { RegionEditorSheet(model: model) }
        .confirmationDialog("删除区域？", isPresented: Binding(
            get: { deleteRegionID != nil },
            set: { if !$0 { deleteRegionID = nil } }
        ), titleVisibility: .visible) {
            Button("删除区域", role: .destructive) {
                if let id = deleteRegionID { model.deleteRegion(id: id) }
                deleteRegionID = nil
            }
            Button("取消", role: .cancel) { deleteRegionID = nil }
        } message: {
            Text("此区域的手势将改为任意区域；重复的触发器会停用。保存后生效。")
        }
        .confirmationDialog("恢复默认 9 区？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { model.resetRegions() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前区域会被替换；引用失效区域的手势将改为任意区域。保存后生效。")
        }
    }

    private func edgeMenu(axis: ZoneAxis, coordinate: Double, size: CGSize) -> some View {
        let raw = model.config.trackpad.regions.flatMap {
            axis == .vertical ? [$0.x, $0.x + $0.width] : [$0.y, $0.y + $0.height]
        }
        let edges = Set(raw.map { Int(($0 * 1_000_000).rounded()) }).sorted().map { Double($0) / 1_000_000 }
        let index = max(0, min(edges.count - 2, edges.lastIndex(where: { $0 <= coordinate }) ?? 0))
        let middle = (edges[index] + edges[index + 1]) / 2
        let removal = edges[index] > 0.000001 ? edges[index] : edges[index + 1]
        let column = String(UnicodeScalar(65 + index)!)
        let title = axis == .vertical ? "列 " + column : "行 \(index + 1)"
        return Menu {
            Button(axis == .vertical ? "在此列内加列" : "在此行内加行") {
                model.insertGridLine(axis: axis, at: middle)
            }.disabled(!model.canInsertGridLine(axis: axis, at: middle))
            Button(axis == .vertical ? "合并相邻列" : "合并相邻行") {
                model.removeGridLine(axis: axis, at: removal)
            }.disabled(!model.canRemoveGridLine(axis: axis, at: removal))
        } label: {
            Label(title, systemImage: "plus")
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 7).padding(.vertical, 5)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .position(x: axis == .vertical ? middle * size.width : 28,
                  y: axis == .vertical ? 16 : middle * size.height)
    }

    private func makeContextMenu(regionID: String?) -> NSMenu {
        model.prepareContextSelection(regionID: regionID)
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let zone = model.selectedZone {
            let heading = NSMenuItem(title: model.regionName(zone.id), action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            menu.addItem(BoardMenuItem("绑定手势…") { model.addGesture(regionID: zone.id) })
            menu.addItem(.separator())
            menu.addItem(BoardMenuItem("拆分为上下两格", enabled: model.regionCount < ZoneLayout.maximumRegions && zone.height >= 0.16) {
                model.splitSelectedRegion(axis: .horizontal)
            })
            menu.addItem(BoardMenuItem("拆分为左右两格", enabled: model.regionCount < ZoneLayout.maximumRegions && zone.width >= 0.16) {
                model.splitSelectedRegion(axis: .vertical)
            })
            menu.addItem(.separator())
            menu.addItem(BoardMenuItem("区域设置…") { showRegionEditor = true })
            menu.addItem(BoardMenuItem("删除区域…", enabled: model.regionCount > 1) { deleteRegionID = zone.id })
        } else if model.isMultiSelection {
            let heading = NSMenuItem(title: "已选 \(model.selectedZoneIDs.count) 个区域", action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
            menu.addItem(BoardMenuItem("合并单元格", enabled: model.canMergeSelection) { model.mergeSelectedZones() })
            if !model.canMergeSelection {
                let explanation = NSMenuItem(title: "选区需拼成完整矩形才能合并", action: nil, keyEquivalent: "")
                explanation.isEnabled = false
                menu.addItem(explanation)
            }
            menu.addItem(BoardMenuItem("清除选择") { model.clearFocus() })
        } else {
            menu.addItem(BoardMenuItem("添加区域", enabled: model.regionCount < ZoneLayout.maximumRegions) { model.addRegionInGap() })
        }
        menu.addItem(.separator())
        menu.addItem(BoardMenuItem("恢复默认 9 区…") { confirmReset = true })
        return menu
    }

    private var summaries: [String: String] {
        var result: [String: String] = [:]
        for region in model.config.trackpad.regions {
            result[region.id] = model.regionSummary(region.id)
        }
        return result
    }

    private var preview: BoardGesturePreview? {
        guard let gesture = model.selectedGesture else { return nil }
        return BoardGesturePreview(
            key: gesture.id,
            pattern: gesture.trigger.pattern,
            regionID: gesture.trigger.region == "any" ? nil : gesture.trigger.region
        )
    }
}

// MARK: - 横幅

private struct Banner: View {
    let icon: String
    let tint: Color
    let text: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 10)
            Button(actionTitle, action: action)
                .buttonStyle(PanelQuietButtonStyle())
        }
        .padding(.horizontal, PanelTheme.pagePadding)
        .padding(.vertical, 7)
        .background(tint.opacity(0.075))
        .overlay(alignment: .bottom) {
            Rectangle().fill(tint.opacity(0.14)).frame(height: 1)
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
