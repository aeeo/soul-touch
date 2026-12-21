import SoulTouchCore
import SwiftUI

// MARK: - 动作选择器

struct ActionPicker: View {
    let selected: GestureAction
    var onSelect: (GestureAction) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private struct ActionTypeOption: Identifiable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let action: GestureAction
    }

    private let types: [ActionTypeOption] = [
        ActionTypeOption(id: "switcher", title: "窗口切换器", detail: "内置切换器，松手才切换", symbol: "macwindow.on.rectangle", action: .switcher),
        ActionTypeOption(id: "shortcut", title: "快捷键", detail: "执行设定的组合键", symbol: "command", action: .shortcut(keys: "ctrl+tab")),
        ActionTypeOption(id: "system", title: "系统动作", detail: "调度中心、截图、媒体键等 41 个", symbol: "square.grid.2x2", action: .system(name: "missionControl")),
        ActionTypeOption(id: "app", title: "打开 App", detail: "切换到应用，未运行时启动", symbol: "app", action: .app(bundleId: "com.apple.Safari")),
        ActionTypeOption(id: "url", title: "打开 URL", detail: "用默认浏览器打开", symbol: "link", action: .url(url: "https://example.com")),
        ActionTypeOption(id: "run", title: "运行程序", detail: "选择要执行的程序与参数", symbol: "terminal", action: .run(program: "/usr/bin/true", args: [])),
    ]

    private var filteredSystemActions: [SystemActionDefinition] {
        guard !query.isEmpty else { return SystemActionCatalog.actions }
        return SystemActionCatalog.actions.filter {
            $0.label.localizedCaseInsensitiveContains(query)
                || $0.id.localizedCaseInsensitiveContains(query)
                || $0.detail.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredTypes: [ActionTypeOption] {
        guard !query.isEmpty else { return types }
        return types.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.detail.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("选择动作")
                        .font(.system(size: 15, weight: .semibold))
                    Text("先选类型，再选具体动作")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(PanelQuietButtonStyle())
            }
            .padding(18)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                PanelTextInput(text: $query, placeholder: "搜索动作", font: .systemFont(ofSize: 12))
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.horizontal, 18)
            .padding(.bottom, 10)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !filteredTypes.isEmpty {
                        PanelSectionLabel(title: "类型")
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                        ForEach(filteredTypes, id: \.id) { type in
                            actionRow(
                                title: type.title,
                                detail: type.detail,
                                symbol: type.symbol,
                                selected: isSelected(type.action)
                            ) {
                                onSelect(type.action)
                                dismiss()
                            }
                        }
                    }

                    if !filteredSystemActions.isEmpty {
                        PanelSectionLabel(title: "系统动作 · \(filteredSystemActions.count)")
                            .padding(.horizontal, 8)
                            .padding(.top, 12)
                        ForEach(filteredSystemActions, id: \.id) { action in
                            actionRow(
                                title: action.label,
                                detail: action.detail,
                                symbol: "command.square",
                                selected: isSelected(.system(name: action.id))
                            ) {
                                onSelect(.system(name: action.id))
                                dismiss()
                            }
                        }
                    }

                    if filteredTypes.isEmpty && filteredSystemActions.isEmpty {
                        ContentUnavailableView("没有匹配的动作", systemImage: "magnifyingglass")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
        }
        .frame(width: 540, height: 600)
        .background(.regularMaterial)
    }

    private func actionRow(
        title: String,
        detail: String,
        symbol: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? PanelTheme.accent : .secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(PanelTheme.accent)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                selected ? PanelTheme.accent.opacity(0.08) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func isSelected(_ action: GestureAction) -> Bool {
        switch (selected, action) {
        case (.switcher, .switcher): return true
        case (.shortcut(let a), .shortcut(let b)): return a == b
        case (.system(let a), .system(let b)): return a == b
        case (.app(let a), .app(let b)): return a == b
        case (.url(let a), .url(let b)): return a == b
        case (.run(let a, let b), .run(let c, let d)): return a == c && b == d
        default: return false
        }
    }
}

// MARK: - 切换器设置

struct SwitcherSettingsSheet: View {
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("窗口切换器")
                        .font(.system(size: 15, weight: .semibold))
                    Text("四指横滑时出现的卡片条")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(PanelQuietButtonStyle())
            }
            .padding(18)

            Form {
                Section {
                    if !isMultiRow {
                        Picker("出现位置", selection: $model.config.switcher.position) {
                            Text("顶部").tag(SwitcherPosition.top)
                            Text("居中").tag(SwitcherPosition.center)
                            Text("底部").tag(SwitcherPosition.bottom)
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("出现屏幕", selection: $model.config.switcher.screen) {
                        Text("指针所在屏").tag(SwitcherScreen.pointer)
                        Text("主屏").tag(SwitcherScreen.main)
                    }
                } header: {
                    Text("位置")
                } footer: {
                    Text(isMultiRow
                         ? "多行网格固定垂直居中，不需要纵向位置。"
                         : "顶部/底部会避开菜单栏与 Dock。")
                }

                Section {
                    Picker("窗口范围", selection: $model.config.switcher.scope) {
                        Text("先当前 App").tag(SwitcherScope.appFirst)
                        Text("按空间").tag(SwitcherScope.space)
                        Text("仅当前 App").tag(SwitcherScope.appOnly)
                    }
                    Picker("滚动语义", selection: $model.config.switcher.scrollMode) {
                        Text("卡片条滚动").tag(SwitcherScrollMode.windows)
                        Text("高亮移动").tag(SwitcherScrollMode.selector)
                    }
                    Toggle("首尾环绕", isOn: $model.config.switcher.wrap)
                    Toggle("快速轻扫", isOn: $model.config.switcher.quickFlick)
                    Toggle("包含最小化窗口", isOn: $model.config.switcher.includeMinimized)
                    Toggle("按应用分组", isOn: $model.config.switcher.groupByApp)
                } header: {
                    Text("行为")
                } footer: {
                    Text("分组后每行一个应用：横向换窗口，纵向换应用；超出可见列时横向滚动。")
                }

                Section {
                    Toggle("真实窗口缩略图", isOn: $model.config.switcher.thumbnails)
                    Toggle("显示切换器卡片标题", isOn: $model.config.switcher.showTitles)
                    Picker("卡片大小", selection: $model.config.switcher.cardSize) {
                        Text("小").tag(SwitcherCardSize.small)
                        Text("中").tag(SwitcherCardSize.medium)
                        Text("大").tag(SwitcherCardSize.large)
                    }
                    .pickerStyle(.segmented)
                    Stepper("可见列数 \(model.config.switcher.columns)", value: $model.config.switcher.columns, in: 1...12)
                    Stepper("可见行数 \(model.config.switcher.rows)", value: $model.config.switcher.rows, in: 1...8)
                    Stepper("步长 \(model.config.switcher.stepMillimeters) mm", value: $model.config.switcher.stepMillimeters, in: 5...25)
                    Stepper("最大卡片数 \(model.config.switcher.maxCards)", value: $model.config.switcher.maxCards, in: 1...50)
                } header: {
                    Text("外观")
                } footer: {
                    Text("行列数与卡片大小共同决定能排下多少：超过屏幕 80% 宽或 70% 高的部分滚动显示。")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 460, height: 620)
        .background(.regularMaterial)
        .onChange(of: model.config.switcher) { _, _ in
            model.markDirty()
        }
    }

    /// 多行网格固定居中，纵向位置没有意义。
    /// 用屏幕夹住后的实际行数判断，而不是用户填的值：填 2 行但屏幕只放得下 1 行时，
    /// 面板仍是单行，位置选项必须留着。
    private var isMultiRow: Bool {
        let layout = SwitcherLayout(
            config: model.config.switcher,
            screenSize: (Double(NSScreen.main?.frame.width ?? 1512), Double(NSScreen.main?.frame.height ?? 982))
        )
        return layout.isMultiRow
    }
}

// MARK: - 高级设置

struct AdvancedSheet: View {
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss

    @State private var showReset = false
    @State private var showMoreThresholds = false
    @State private var showRaw = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("高级设置")
                        .font(.system(size: 15, weight: .semibold))
                    Text("阈值、配置文件与运行时状态")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(PanelQuietButtonStyle())
            }
            .padding(18)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    permissionsSection
                    engineSection
                    thresholdsSection
                    configSection
                    aboutSection
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .frame(width: 560, height: 660)
        .background(.regularMaterial)
        .confirmationDialog("恢复默认配置？", isPresented: $showReset, titleVisibility: .visible) {
            Button("载入到草稿", role: .destructive) { model.resetToDefault() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("默认配置会替换当前草稿。保存时会备份磁盘上的配置。")
        }
    }

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelSectionLabel(title: "运行状态")
            advancedRow("触摸板", model.status.multitouchRunning ? "运行中 · \(model.status.deviceCount) 个设备" : "未运行")
            advancedRow("辅助功能", model.status.permissions.accessibility ? "已授权" : "未授权")
            advancedRow("屏幕录制", model.status.permissions.screenRecording ? "已授权" : "未授权")
            HStack(spacing: 8) {
                if !model.status.permissions.accessibility {
                    Button("打开辅助功能设置…") { model.onOpenAccessibility?() }
                        .buttonStyle(PanelQuietButtonStyle())
                }
                if !model.status.permissions.screenRecording {
                    Button("打开屏幕录制设置…") { model.onOpenScreenRecording?() }
                        .buttonStyle(PanelQuietButtonStyle())
                }
            }
        }
    }

    private var engineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelSectionLabel(title: "引擎")
            Toggle("自定义滑动时抑制滚动（实验性）", isOn: Binding(
                get: { model.config.engine.blockScrollWhileSwiping },
                set: { model.setBlockScrollWhileSwiping($0) }
            ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))
            Text("只在已命中滑动绑定、手指数达标的会话里抑制连续滚动；会话结束后只继续抑制 200ms 内"
                 + "可关联的惯性滚动。不能阻止调度中心、桌面切换等系统全局手势。离散滚轮事件放行，"
                 + "但 Magic Mouse 或平滑滚动软件产生的连续滚动仍可能被抑制。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.config.engine.blockScrollWhileSwiping {
                HStack(spacing: 5) {
                    Image(systemName: model.status.scrollGuardInstalled
                          ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text(model.status.scrollGuardInstalled
                         ? "事件 tap 已安装，会话内会抑制滚动"
                         : "事件 tap 未安装（需要辅助功能权限）；当前不会抑制滚动")
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(model.status.scrollGuardInstalled ? Color.secondary : .orange)
            }
        }
    }

    private var thresholdsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelSectionLabel(title: "识别阈值")
            thresholdSlider("长按", key: \.holdMs, range: 250...1600, suffix: "ms")
            thresholdSlider("滑动距离", key: \.swipeMillimeters, range: 3...30, suffix: "mm")

            DisclosureGroup("更多阈值", isExpanded: $showMoreThresholds) {
                VStack(spacing: 10) {
                    thresholdSlider("连击窗口", key: \.multiTapMs, range: 120...700, suffix: "ms")
                    thresholdSlider("拖动距离", key: \.dragMillimeters, range: 5...50, suffix: "mm")
                    thresholdSlider("捏合比例", key: \.pinchRatio, range: 0.05...0.6, suffix: "")
                    thresholdSlider("旋转角度", key: \.rotateDegrees, range: 5...60, suffix: "°")
                    thresholdSlider("手掌位移比", key: \.palmTravelRatio, range: 0.1...0.9, suffix: "")
                }
                .padding(.top, 6)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)

        }
    }

    private var configSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            PanelSectionLabel(title: "配置")
            Text(model.configURL.path)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(2)
            advancedRow("备份", "\(model.backups.count) 份")
            HStack(spacing: 8) {
                Button("打开目录") { model.onOpenConfigDirectory?() }
                    .buttonStyle(PanelQuietButtonStyle())
                Button("重新读取") { model.reloadFromDisk() }
                    .buttonStyle(PanelQuietButtonStyle())
                Button("恢复默认") { showReset = true }
                    .buttonStyle(PanelQuietButtonStyle())
            }
            DisclosureGroup("查看当前 JSON", isExpanded: $showRaw) {
                ScrollView {
                    Text(model.rawJSON.isEmpty ? "（还没有配置文件）" : model.rawJSON)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 220)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 6)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
        }
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelSectionLabel(title: "关于")
            advancedRow("版本", SoulTouchCore.version)
            if let lastError = model.status.lastError {
                Text(lastError)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Text("实时触摸只在本机内存中绘制；使用统计只记区域与次数，不写窗口内容。")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
    }

    private func advancedRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 11, weight: .medium))
        }
    }

    private func thresholdSlider(
        _ label: String,
        key: WritableKeyPath<TrackpadThresholds, Int>,
        range: ClosedRange<Int>,
        suffix: String
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Slider(value: Binding(
                get: { Double(model.config.trackpad.thresholds[keyPath: key]) },
                set: {
                    model.config.trackpad.thresholds[keyPath: key] = Int($0)
                    model.markDirty()
                }
            ), in: Double(range.lowerBound)...Double(range.upperBound))
            .controlSize(.small)
            Text("\(model.config.trackpad.thresholds[keyPath: key])\(suffix)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }

    private func thresholdSlider(
        _ label: String,
        key: WritableKeyPath<TrackpadThresholds, Double>,
        range: ClosedRange<Double>,
        suffix: String
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Slider(value: Binding(
                get: { model.config.trackpad.thresholds[keyPath: key] },
                set: {
                    model.config.trackpad.thresholds[keyPath: key] = $0
                    model.markDirty()
                }
            ), in: range)
            .controlSize(.small)
            Text(String(format: "%.2f\(suffix)", model.config.trackpad.thresholds[keyPath: key]))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}
