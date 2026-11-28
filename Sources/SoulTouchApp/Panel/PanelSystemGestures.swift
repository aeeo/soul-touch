import AppKit
import SoulTouchCore
import SwiftUI

/// 冲突结论的视觉表达：颜色只做辅助，必须配图标与文字。
enum ConflictStyle {
    static func color(_ verdict: SystemConflictVerdict) -> Color {
        switch verdict {
        case .conflict: return .red
        case .potential: return .orange
        case .unknown: return .yellow
        case .noKnownConflict: return .secondary
        }
    }

    static func symbol(_ verdict: SystemConflictVerdict) -> String {
        switch verdict {
        case .conflict: return "exclamationmark.octagon.fill"
        case .potential: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle.fill"
        case .noKnownConflict: return "checkmark.circle"
        }
    }

    static func stateSymbol(_ state: PreferenceState) -> String {
        switch state {
        case .on: return "checkmark.circle.fill"
        case .off: return "circle"
        case .unknown: return "questionmark.circle"
        }
    }

    static func stateColor(_ state: PreferenceState) -> Color {
        switch state {
        case .on: return PanelTheme.accentDeep
        case .off: return .secondary
        case .unknown: return .orange
        }
    }
}

/// 绑定列表里的冲突标记：图标 + 颜色 + 可读文本，颜色不是唯一表达。
struct BindingConflictBadge: View {
    let assessment: SystemConflictAssessment?
    let configuredEnabled: Bool

    var body: some View {
        if let assessment, configuredEnabled, assessment.verdict != .noKnownConflict {
            HStack(spacing: 3) {
                Image(systemName: ConflictStyle.symbol(assessment.verdict))
                    .font(.system(size: 9, weight: .semibold))
                Text(assessment.verdict.label)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(ConflictStyle.color(assessment.verdict))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                ConflictStyle.color(assessment.verdict).opacity(0.12),
                in: Capsule()
            )
            .help(assessment.reasons.first ?? assessment.verdict.label)
            .accessibilityLabel("系统手势冲突：\(assessment.verdict.label)")
        }
    }
}

/// 手势编辑器里的冲突说明：为什么、影响什么、下一步做什么。
struct BindingConflictBlock: View {
    @ObservedObject var model: PanelModel
    let binding: GestureBinding

    private var assessment: SystemConflictAssessment? {
        model.systemAssessment(for: binding)
    }

    var body: some View {
        if let assessment, assessment.verdict != .noKnownConflict || assessment.blocked {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: ConflictStyle.symbol(assessment.verdict))
                        .font(.system(size: 11, weight: .semibold))
                    Text(title(assessment))
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer(minLength: 4)
                    if assessment.blocked {
                        Text("已暂缓")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
                .foregroundStyle(ConflictStyle.color(assessment.verdict))

                DisclosureGroup("冲突详情") {
                    ForEach(assessment.reasons, id: \.self) { reason in
                        Text("· \(reason)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    ForEach(assessment.coverageNotes, id: \.self) { note in
                        Text("· 覆盖范围：\(note)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !assessment.settingIds.isEmpty {
                        Text("涉及系统设置：\(settingDetails(assessment.settingIds))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                }
                .font(.subheadline)

                HStack(spacing: 6) {
                    Button("重新检测") { model.requestSystemConflictRefresh() }
                        .buttonStyle(PanelQuietButtonStyle())
                        .disabled(model.systemConflictsRefreshing)
                    Button("打开触控板设置") { openTrackpadSettings() }
                        .buttonStyle(PanelQuietButtonStyle())
                    if binding.enabled {
                        Button("停用本绑定") { model.toggleGesture(id: binding.id, enabled: false) }
                            .buttonStyle(PanelQuietButtonStyle())
                    }
                }
            }
            .padding(10)
            .background(
                ConflictStyle.color(assessment.verdict).opacity(0.08),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(ConflictStyle.color(assessment.verdict).opacity(0.28))
            )
        }
    }

    private func title(_ assessment: SystemConflictAssessment) -> String {
        if assessment.blocked && assessment.verdict == .noKnownConflict { return "系统手势检测暂缓此绑定" }
        switch assessment.verdict {
        case .conflict: return "与系统手势冲突"
        case .potential: return "可能与系统手势同时执行"
        case .unknown: return "系统手势状态未确定"
        case .noKnownConflict: return "未发现已知冲突"
        }
    }

    /// 设置名 + 当前值解释，例如「四指上下轻扫=开启（调度中心或 App Exposé）」。
    private func settingDetails(_ ids: [String]) -> String {
        let items = model.systemConflicts?.settings ?? []
        return ids.compactMap { id in
            guard let item = items.first(where: { $0.id == id }) else { return nil }
            return "\(item.name)=\(item.stateText)"
        }.joined(separator: "、")
    }
}

/// 系统手势体检：已开启/已关闭/未确定三组、刷新状态、策略与解决路径。
struct SystemGestureSheet: View {
    @ObservedObject var model: PanelModel
    @Environment(\.dismiss) private var dismiss

    private var report: SystemConflictReport? { model.systemConflicts }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    policySection
                    statusSection
                    settingsSection
                    coverageSection
                    pathsSection
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.scrollIndicators(.never)
        }
        .frame(width: 560, height: 640)
        .background(.regularMaterial)
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("系统手势体检").font(.system(size: 16, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if model.systemConflictsRefreshing {
                ProgressView().controlSize(.small)
            }
            Button {
                model.requestSystemConflictRefresh()
            } label: {
                Label("重新检测", systemImage: "arrow.clockwise")
            }
            .buttonStyle(PanelQuietButtonStyle())
            .disabled(model.systemConflictsRefreshing)
            Button("完成") { dismiss() }.buttonStyle(PanelQuietButtonStyle())
        }
        .padding(18)
    }

    private var subtitle: String {
        guard let report else { return "还没有检测结果" }
        let when = report.evaluatedAt.replacingOccurrences(of: "T", with: " ").prefix(19)
        let freshness = report.fresh ? "本次结果" : "旧结果（读取失败或超时，已过期）"
        return "\(freshness) · 检测于 \(when) · 快照代次 \(report.snapshotGeneration)"
    }

    private var policySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelSectionLabel(title: "冲突策略")
            Picker("", selection: Binding(
                get: { model.systemConflictPolicy },
                set: { model.setSystemConflictPolicy($0) }
            )) {
                Text("系统优先（默认）").tag(SystemConflictPolicy.systemFirst)
                Text("仅提示").tag(SystemConflictPolicy.warnOnly)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: model.systemConflictPolicy) { _, _ in
                model.notice = "冲突策略已修改，保存后生效"
            }
            Text(model.systemConflictPolicy == .systemFirst
                 ? "识别到系统手势竞争时暂缓 soul-touch 对应绑定；用户配置里的启用状态保持不变。"
                 : "只提示风险，继续尝试执行；soul-touch 无法阻止系统动作，可能双触发。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusSection: some View {
        HStack(spacing: 10) {
            summaryPill("冲突", count: model.systemConflictSummary.conflict, color: .red)
            summaryPill("潜在竞争", count: model.systemConflictSummary.potential, color: .orange)
            summaryPill("未确定", count: model.systemConflictSummary.unknown, color: .yellow)
            summaryPill("已暂缓", count: model.systemConflictSummary.blocked, color: .secondary)
            Spacer()
        }
    }

    private func summaryPill(_ title: String, count: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)").font(.system(size: 16, weight: .semibold, design: .rounded))
            Text(title).font(.system(size: 9.5)).foregroundStyle(.secondary)
        }
        .frame(width: 62)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(color.opacity(0.25)))
    }

    @ViewBuilder
    private var settingsSection: some View {
        if let report {
            ForEach(groups(report), id: \.title) { group in
                VStack(alignment: .leading, spacing: 6) {
                    PanelSectionLabel(title: group.title)
                    ForEach(group.items) { item in
                        settingRow(item)
                    }
                }
            }
            if !report.snapshotNotes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    PanelSectionLabel(title: "读取说明")
                    ForEach(report.snapshotNotes, id: \.self) { note in
                        Text("· \(note)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            ForEach(Array(report.domainErrors.keys.sorted()), id: \.self) { domain in
                Text("· \(domain) 读取失败：\(report.domainErrors[domain] ?? "")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("还没有读取到系统手势设置。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private struct SettingGroup {
        let title: String
        let items: [SystemSettingItem]
    }

    private func groups(_ report: SystemConflictReport) -> [SettingGroup] {
        [
            SettingGroup(title: "系统已开启", items: report.settings.filter { $0.state == .on }),
            SettingGroup(title: "系统已关闭", items: report.settings.filter { $0.state == .off }),
            SettingGroup(title: "未确定", items: report.settings.filter { $0.state == .unknown }),
        ].filter { !$0.items.isEmpty }
    }

    private func settingRow(_ item: SystemSettingItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ConflictStyle.stateSymbol(item.state))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ConflictStyle.stateColor(item.state))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.system(size: 11.5, weight: .medium))
                    if !item.verified {
                        Text("未验证映射")
                            .font(.system(size: 9))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text("\(item.key) · \(item.stateText)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("适用域：\(domainLabels(item.domains)) · \(item.evidence)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(item.notes.prefix(2), id: \.self) { note in
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var coverageSection: some View {
        if let report, !report.riskCoverage.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                PanelSectionLabel(title: "检测覆盖范围")
                ForEach(report.riskCoverage, id: \.self) { note in
                    Text("· \(note)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(report.deviceScopeNote)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func domainLabels(_ domains: [String]) -> String {
        domains.map { domain in
            switch domain {
            case SystemPreferenceDomain.builtInTrackpad: return "内置触控板"
            case SystemPreferenceDomain.bluetoothTrackpad: return "蓝牙触控板"
            case SystemPreferenceDomain.dock: return "Dock"
            default: return domain
            }
        }.joined(separator: "、")
    }

    private var pathsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            PanelSectionLabel(title: "解决路径")
            Text("保留系统手势：在系统设置里关闭对应手势后回到 App，会自动重新检测；解除后从下一次完整触摸会话恢复。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("交给 soul-touch：关闭系统的同一手势，再把它绑定到新的手势或快捷键。深链只打开设置页面，不保证定位到开关。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("打开触控板设置") { openTrackpadSettings() }
                    .buttonStyle(PanelQuietButtonStyle())
                Text("系统设置 → 触控板 → 更多手势")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button("打开辅助功能设置") { openAccessibilitySettings() }
                    .buttonStyle(PanelQuietButtonStyle())
                Text("系统设置 → 辅助功能 → 指针控制 → 触控板选项（三指拖移）")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }
}

extension Notification.Name {
    /// 面板跳系统设置时广播：AppDelegate 收到后让系统手势快照失效，回来先刷新。
    static let soulTouchDidOpenSystemSettings = Notification.Name("SoulTouchDidOpenSystemSettings")
}

/// 深链只负责打开页面；失败时保留手动导航，不循环重试。
func openTrackpadSettings() {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") else { return }
    if NSWorkspace.shared.open(url) {
        NotificationCenter.default.post(name: .soulTouchDidOpenSystemSettings, object: nil)
    } else {
        AppLog.warn("打开触控板设置失败；请手动导航到 系统设置 → 触控板 → 更多手势")
    }
}

func openAccessibilitySettings() {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") else { return }
    if NSWorkspace.shared.open(url) {
        NotificationCenter.default.post(name: .soulTouchDidOpenSystemSettings, object: nil)
    } else {
        AppLog.warn("打开辅助功能设置失败；请手动导航到 系统设置 → 辅助功能 → 指针控制")
    }
}