import SoulTouchCore
import AppKit
import SwiftUI

struct PanelInspector: View {
    @ObservedObject var model: PanelModel
    var body: some View {
        GlassCard(tint: Color.white.opacity(0.018)) {
            VStack(alignment: .leading, spacing: 0) {
                if let gesture = model.selectedGesture {
                    Button { model.returnToRegion() } label: {
                        Label(model.selectedZoneID.map { "返回 \(model.regionName($0))" } ?? "返回区域", systemImage: "chevron.left")
                    }
                    .buttonStyle(PanelQuietButtonStyle())
                    .padding(16)
                    ScrollView {
                        GestureInspector(model: model, gesture: gesture).padding(18)
                    }.scrollIndicators(.never)
                } else {
                    RegionGesturePane(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .clipped()
    }
}

private struct RegionGesturePane: View {
    @ObservedObject var model: PanelModel
    @State private var deleteID: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.heatmapError {
                    Text("\(error)\n热度暂留在本次运行中；请检查支持目录的写入权限。")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let region = model.selectedZone {
                    HStack {
                        Text(model.regionName(region.id)).font(.title2.weight(.semibold))
                        Spacer()
                        Text("区域").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("宽 \(Int(region.width * 100))% · 高 \(Int(region.height * 100))%")

                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    PanelDivider()
                    HStack {
                        PanelSectionLabel(title: "此区域的手势")
                        Spacer()
                        Button { model.addGesture(regionID: region.id) } label: {
                            Label("添加", systemImage: "plus")
                        }.buttonStyle(PanelQuietButtonStyle())
                    }
                    let bindings = model.gestures(for: region.id)
                    if bindings.isEmpty {
                        Text("还没有绑定手势。右键区域或点「添加」开始。")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(bindings) { row($0) }
                    let global = model.gestures(for: "any")
                    if !global.isEmpty {
                        PanelDivider()
                        PanelSectionLabel(title: "继承自全局")
                        ForEach(global) { row($0) }
                    }
                } else if model.isMultiSelection {
                    Text("已选 \(model.selectedZoneIDs.count) 个区域")
                        .font(.system(size: 16, weight: .semibold))
                    Text(model.canMergeSelection ? "右键选区可合并单元格。" : "选区需拼成完整矩形才能合并。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("全局手势").font(.title2.weight(.semibold))
                            Text("适用于所有区域").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            model.addGesture()
                        } label: {
                            Label("添加", systemImage: "plus")
                        }
                        .buttonStyle(PanelQuietButtonStyle())
                    }
                    let global = model.gestures(for: "any")
                    if global.isEmpty {
                        ContentUnavailableView("暂无全局手势", systemImage: "hand.tap")
                    }
                    ForEach(global) { row($0) }
                    PanelDivider()
                    Text("在触控板上选择区域，可查看该区域的手势。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }.padding(18)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.never)
        .confirmationDialog("删除这条手势？", isPresented: Binding(
            get: { deleteID != nil }, set: { if !$0 { deleteID = nil } }
        ), titleVisibility: .visible) {
            Button("删除手势", role: .destructive) {
                if let id = deleteID { model.removeGesture(id: id) }
                deleteID = nil
            }
            Button("取消", role: .cancel) { deleteID = nil }
        } message: { Text("保存后生效；保存前可放弃修改。") }
    }

    private func row(_ gesture: GestureBinding) -> some View {
        HStack(spacing: 8) {
            Button { model.selectGesture(gesture.id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.actionLabel(for: gesture))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(model.triggerLabel(for: gesture))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(model.bindingStatus(for: gesture))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("编辑手势：\(model.triggerLabel(for: gesture))")
            Toggle("启用手势", isOn: Binding(
                get: { gesture.enabled },
                set: { model.toggleGesture(id: gesture.id, enabled: $0) }
            )).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(PanelTheme.accent)
                .help(gesture.enabled ? "禁用这条手势" : "启用这条手势")
            Button { deleteID = gesture.id } label: { Image(systemName: "trash") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(model.config.gestures.count <= 1)
                .accessibilityLabel("删除手势")
                .help(model.config.gestures.count <= 1 ? "至少保留一条手势；可以先禁用" : "删除这条手势")
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct RegionEditorSheet: View {
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("区域设置").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(PanelQuietButtonStyle())
            }.padding(20)
            ScrollView {
                if let zone = model.selectedZone {
                    ZoneInspector(model: model, zone: zone).padding(20)
                }
            }
        }
        .frame(width: 420, height: 560)
        .background(.regularMaterial)
        .onChange(of: model.focus) { _, focus in
            // 绑定或打开手势后，让背后的手势编辑器接管，不能留下空白模态窗口。
            if focus?.zoneID == nil { dismiss() }
        }
    }
}

// MARK: - 区域

private struct ZoneInspector: View {
    @ObservedObject var model: PanelModel
    let zone: TrackpadRegion

    @State private var showDelete = false
    @State private var showReset = false
    @State private var showPrecise = false

    private var bindings: [GestureBinding] { model.gestures(for: zone.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            inspectorHeader(title: model.regionName(zone.id), symbol: "rectangle.3.group", accent: PanelTheme.accent)

            HStack(spacing: 8) {
                statPill("宽", percent(zone.width))
                statPill("高", percent(zone.height))
                statPill("x", percent(zone.x))
                statPill("y", percent(zone.y))
            }

            HStack(spacing: 8) {
                Button("加行") { model.splitSelectedRegion(axis: .horizontal) }
                    .buttonStyle(PanelQuietButtonStyle())
                    .disabled(model.regionCount >= ZoneLayout.maximumRegions)
                Button("加列") { model.splitSelectedRegion(axis: .vertical) }
                    .buttonStyle(PanelQuietButtonStyle())
                    .disabled(model.regionCount >= ZoneLayout.maximumRegions)
                Spacer()
            }

            HStack(spacing: 8) {
                Button("绑定手势") {
                    model.addGesture(regionID: zone.id)
                }
                .buttonStyle(PanelQuietButtonStyle())

                Spacer()
                Menu {
                    Button("恢复默认 9 区") { showReset = true }
                    Divider()
                    Button("删除区域", role: .destructive) { showDelete = true }
                        .disabled(model.regionCount <= 1)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("区域操作")
            }

            PanelDivider()

            PanelSectionLabel(title: "此区域的手势")
            if bindings.isEmpty {
                Text("还没有绑定。点「绑定手势」会新建一条，并把区域预设为「\(model.regionName(zone.id))」。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                PanelSectionLabel(title: "快速绑定")
                VStack(spacing: 2) {
                    quickBinding("轻点 → 截图", fingers: 1, pattern: .tap(count: 1), action: .system(name: "screenshotArea"))
                    quickBinding("三指上滑 → 调度中心", fingers: 3, pattern: .swipe(axis: nil, direction: .up), action: .system(name: "missionControl"))
                    quickBinding("三指下滑 → App Exposé", fingers: 3, pattern: .swipe(axis: nil, direction: .down), action: .system(name: "appExpose"))
                }
            } else {
                VStack(spacing: 2) {
                    ForEach(bindings) { binding in
                        Button {
                            model.selectGesture(binding.id)
                        } label: {
                            HStack(spacing: 7) {
                                Text("\(binding.trigger.fingers)")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .frame(width: 16)
                                    .foregroundStyle(.secondary)
                                Text(model.patternLabel(binding.trigger.pattern))
                                    .font(.system(size: 11.5))
                                Spacer()
                                Text(model.actionLabel(for: binding))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            DisclosureGroup("精确调整", isExpanded: $showPrecise) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        PanelNumberField(label: "x", value: exact(.x))
                        PanelNumberField(label: "y", value: exact(.y))
                    }
                    HStack(spacing: 8) {
                        PanelNumberField(label: "宽", value: exact(.width))
                        PanelNumberField(label: "高", value: exact(.height))
                    }
                }
                .padding(.top, 8)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .confirmationDialog(
            "删除区域「\(model.regionName(zone.id))」？",
            isPresented: $showDelete,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                model.deleteRegion(id: zone.id)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(bindings.isEmpty
                ? "删除后这块位置会变成未分区。"
                : "\(bindings.count) 条手势会改为「任意区域」。")
        }
        .confirmationDialog("恢复默认 9 区？", isPresented: $showReset, titleVisibility: .visible) {
            Button("恢复默认", role: .destructive) { model.resetRegions() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前区域会被替换；引用了不存在区域的手势会改为「任意区域」。")
        }
    }

    private func quickBinding(
        _ title: String,
        fingers: Int,
        pattern: GesturePattern,
        action: GestureAction
    ) -> some View {
        Button {
            model.addGesture(regionID: zone.id, fingers: fingers, pattern: pattern, action: action)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 10))
                    .foregroundStyle(PanelTheme.accent.opacity(0.9))
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var currentZone: TrackpadRegion {
        model.config.trackpad.regions.first(where: { $0.id == zone.id }) ?? zone
    }

    private func exact(_ field: RegionField) -> Binding<Double> {
        Binding(
            get: {
                switch field {
                case .x: return currentZone.x
                case .y: return currentZone.y
                case .width: return currentZone.width
                case .height: return currentZone.height
                }
            },
            set: { model.setRegionExact(id: zone.id, field: field, value: $0) }
        )
    }

    private func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    private func statPill(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 11, weight: .medium, design: .monospaced))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - 手势

private struct GestureInspector: View {
    @ObservedObject var model: PanelModel
    let gesture: GestureBinding

    @State private var showActionPicker = false
    @State private var showSwitcher = false
    @State private var showDelete = false

    private var binding: Binding<GestureBinding> {
        model.gestureBinding(id: gesture.id) ?? .constant(gesture)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.actionLabel(for: gesture))
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    Text(model.triggerLabel(for: gesture))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Toggle("启用这条手势", isOn: Binding(
                    get: { gesture.enabled },
                    set: { model.toggleGesture(id: gesture.id, enabled: $0) }
                ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                Menu {
                    Button("删除手势", role: .destructive) { showDelete = true }
                        .disabled(model.config.gestures.count <= 1)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("手势操作")
            }

            HStack {
                Button { showActionPicker = true } label: {
                    Label("更改动作", systemImage: "square.and.pencil")
                }
                .buttonStyle(PanelQuietButtonStyle())
                Spacer(minLength: 0)
                Text(model.bindingStatus(for: gesture))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            BindingConflictBlock(model: model, binding: gesture)
            PanelDivider()
            Text("触发条件").font(.headline)
            Picker("适用区域", selection: binding.trigger.region) {
                ForEach(model.regionChoices, id: \.id) { region in
                    Text(region.name).tag(region.id)
                }
            }
            editorRow("手指数") {
                ForEach(1...5, id: \.self) { fingers in
                    operationChip("\(fingers)", selected: gesture.trigger.fingers == fingers) {
                        binding.wrappedValue.trigger.fingers = fingers
                        if fingers == 1 { model.config.engine.enableOneFinger = true }
                        if fingers == 2 { model.config.engine.enableTwoFinger = true }
                        model.markDirty()
                    }
                }
            }
            editorRow("次数") {
                ForEach(1...3, id: \.self) { count in
                    operationChip("\(count)次", selected: gesture.trigger.operations.count == count) {
                        model.setGestureCount(id: gesture.id, count: count)
                    }
                }
            }
            if gesture.trigger.operations.count > 1 {
                operationRow("前面操作", index: 0, allowSwipe: false)
            }
            if !gesture.trigger.operations.isEmpty {
                operationRow(gesture.trigger.operations.count == 1 ? "操作" : "最后操作",
                             index: gesture.trigger.operations.count - 1, allowSwipe: true)
            }
            if lastOperation.swipe {
                directionPicker
            }

            if let issue = model.gestureEditorIssue {
                Text(issue).font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if let id = model.conflictingGestureID {
                    Button("编辑已有手势") { model.selectGesture(id) }.buttonStyle(PanelQuietButtonStyle())
                }
                if case .switcher = gesture.action {
                    Button("使用窗口切换器手势预设") { model.applySwitcherGesturePreset(id: gesture.id) }
                        .buttonStyle(PanelQuietButtonStyle())
                }
            }
            if model.sequenceWaitsForContinuation(id: gesture.id) {
                Text("这条手势还有后续操作；完成后会短暂等待，确认没有后续再执行。")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if gesture.trigger.fingers <= 2 {
                Text("1/2 指会和系统点击/滚动同时发生；关闭系统对应手势后再用。")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $showActionPicker) {
            VStack(spacing: 0) {
                ActionPicker(selected: gesture.action) { action in
                    binding.wrappedValue.action = action
                    model.markDirty()
                }
                if case .system = gesture.action {
                    EmptyView()
                } else {
                    VStack(alignment: .leading, spacing: 10) { actionControls }
                        .padding(18)
                }
            }
            .sheet(isPresented: $showSwitcher) {
                SwitcherSettingsSheet(model: model)
            }
        }
        .confirmationDialog("删除这条手势？", isPresented: $showDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { model.removeGesture(id: gesture.id) }
            Button("取消", role: .cancel) {}
        }
    }

    private var directionPicker: some View {
        editorRow("方向") {
                ForEach(SwipeDirection.compass, id: \.rawValue) { direction in
                    Button {
                        model.editGestureOperation(id: gesture.id, prefix: false) { operation in
                            if operation.directions.contains(direction) { operation.directions.removeAll { $0 == direction } }
                            else { operation.directions.append(direction) }
                        }
                    } label: {
                        Text(direction.arrow).font(.system(size: 14, weight: .medium))
                            .frame(width: 23, height: 28)
                            .background(lastOperation.directions.contains(direction) ? PanelTheme.accent.opacity(0.2) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("滑动方向 \(direction.arrow)")
                    .accessibilityValue(lastOperation.directions.contains(direction) ? "已选" : "未选")
                }
            }
    }

    private func editorRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            PanelSectionLabel(title: title).frame(width: 48, alignment: .leading)
            HStack(spacing: 3, content: content)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lastOperation: GestureOperation { gesture.trigger.operations.last ?? GestureOperation() }

    private func operationChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: selected ? .semibold : .regular)).fixedSize()
                .padding(.horizontal, 6).frame(height: 28)
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .background(selected ? PanelTheme.accent.opacity(0.18) : Color.primary.opacity(0.045), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? PanelTheme.accent.opacity(0.42) : Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .accessibilityValue(selected ? "已选" : "未选")
    }

    private func operationRow(_ title: String, index: Int, allowSwipe: Bool) -> some View {
        let operation = gesture.trigger.operations[index]
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold))
            editorRow("持续") {
                operationChip("长按", selected: operation.long) {
                    model.editGestureOperation(id: gesture.id, prefix: !allowSwipe) { $0.long.toggle() }
                }
                if allowSwipe {
                    operationChip("滑动", selected: operation.swipe) {
                        model.editGestureOperation(id: gesture.id, prefix: false) {
                            $0.swipe.toggle()
                            if !$0.swipe { $0.directions = [] }
                        }
                    }
                }
            }
            DisclosureGroup("力度条件") {
                editorRow("接触") {
                    ForEach([PressLevel.light, .hard], id: \.rawValue) { level in
                        operationChip(level == .light ? "轻触" : "重触", selected: operation.press == level) {
                            model.editGestureOperation(id: gesture.id, prefix: !allowSwipe) {
                                $0.press = $0.press == level ? .any : level
                            }
                        }
                    }
                }
                editorRow("按压") {
                    ForEach([PressLevel.light, .hard], id: \.rawValue) { level in
                        operationChip(level == .light ? "轻按" : "重按", selected: operation.systemPress == level) {
                            model.editGestureOperation(id: gesture.id, prefix: !allowSwipe) {
                                $0.systemPress = $0.systemPress == level ? .any : level
                            }
                        }
                    }
                }
            }
            .font(.subheadline)
        }
    }

    @ViewBuilder
    private var actionControls: some View {
        switch gesture.action {
        case .switcher:
            Button("打开切换器设置…") { showSwitcher = true }
                .buttonStyle(PanelQuietButtonStyle())
        case .shortcut(let keys):
            PanelTextField(label: "快捷键", text: Binding(
                get: { keys },
                set: { binding.wrappedValue.action = .shortcut(keys: $0); model.markDirty() }
            ), placeholder: "cmd+shift+4")
        case .system:
            Text("系统动作：\(model.actionLabel(for: gesture))")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        case .app(let bundleId):
            PanelTextField(label: "Bundle ID", text: Binding(
                get: { bundleId },
                set: { binding.wrappedValue.action = .app(bundleId: $0); model.markDirty() }
            ), placeholder: "com.apple.Safari")
        case .url(let url):
            PanelTextField(label: "URL", text: Binding(
                get: { url },
                set: { binding.wrappedValue.action = .url(url: $0); model.markDirty() }
            ), placeholder: "https://example.com")
        case .run(let program, let args):
            PanelTextField(label: "程序路径", text: Binding(
                get: { program },
                set: { binding.wrappedValue.action = .run(program: $0, args: args); model.markDirty() }
            ), placeholder: "/usr/bin/true")
            PanelTextField(label: "参数（空格分隔）", text: Binding(
                get: { args.joined(separator: " ") },
                set: { text in
                    binding.wrappedValue.action = .run(
                        program: program,
                        args: text.split(separator: " ").map(String.init)
                    )
                    model.markDirty()
                }
            ), placeholder: "")
        }
    }


}

// MARK: - 小部件

func inspectorHeader(title: String, symbol: String, accent: Color) -> some View {
    HStack(spacing: 7) {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(accent)
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.3)
        Spacer(minLength: 0)
    }
}

struct PanelTextField: View {
    let label: String
    @Binding var text: String
    var placeholder: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
            PanelInputField {
                PanelTextInput(text: $text, placeholder: placeholder, font: .monospacedSystemFont(ofSize: 11.5, weight: .regular))
            }
        }
    }
}

struct PanelNumberField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
            PanelInputField {
                PanelNumberInput(value: $value, placeholder: "0.00")
            }
        }
    }
}

struct PanelMenuChip<Content: View>: View {
    let title: String
    private let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.045), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct PanelIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 26, height: 26)
            .background(Color.primary.opacity(configuration.isPressed ? 0.09 : 0.045), in: Circle())
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
