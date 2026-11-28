import AppKit
import SwiftUI

/// 面板的视觉 token。颜色都从系统语义和低饱和强调色里取，避免浅色/深色各写一套。
enum PanelTheme {
    static let accent = Color(red: 0.30, green: 0.90, blue: 0.80)
    static let accentDeep = Color(red: 0.16, green: 0.66, blue: 0.62)
    static let indigo = Color(red: 0.48, green: 0.54, blue: 0.98)
    static let rose = Color(red: 0.94, green: 0.58, blue: 0.74)

    static let pagePadding: CGFloat = 26
    static let inspectorWidth: CGFloat = 336
    static let boardRadius: CGFloat = 28
    static let cardRadius: CGFloat = 24
    static let controlRadius: CGFloat = 14
    static let pillRadius: CGFloat = 16

    static let boardAspect: CGFloat = 157.0 / 97.0

    static func accentGradient(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: scheme == .dark
                ? [accent.opacity(0.92), accentDeep.opacity(0.80)]
                : [accent.opacity(0.90), accentDeep.opacity(0.92)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func aurora(_ scheme: ColorScheme) -> MeshGradient {
        let dark: [Color] = [
            Color(red: 0.020, green: 0.032, blue: 0.048),
            Color(red: 0.026, green: 0.058, blue: 0.078),
            Color(red: 0.044, green: 0.054, blue: 0.108),
            Color(red: 0.022, green: 0.074, blue: 0.082),
            Color(red: 0.038, green: 0.064, blue: 0.102),
            Color(red: 0.082, green: 0.052, blue: 0.116),
            Color(red: 0.016, green: 0.024, blue: 0.036),
            Color(red: 0.024, green: 0.042, blue: 0.068),
            Color(red: 0.038, green: 0.026, blue: 0.058),
        ]
        let light: [Color] = [
            Color(red: 0.918, green: 0.954, blue: 0.952),
            Color(red: 0.884, green: 0.936, blue: 0.948),
            Color(red: 0.902, green: 0.902, blue: 0.966),
            Color(red: 0.936, green: 0.962, blue: 0.952),
            Color(red: 0.910, green: 0.925, blue: 0.974),
            Color(red: 0.950, green: 0.902, blue: 0.952),
            Color(red: 0.956, green: 0.954, blue: 0.978),
            Color(red: 0.894, green: 0.934, blue: 0.952),
            Color(red: 0.948, green: 0.918, blue: 0.962),
        ]
        return MeshGradient(
            width: 3,
            height: 3,
            points: [
                .init(0, 0), .init(0.48, 0), .init(1, 0),
                .init(0, 0.48), .init(0.54, 0.46), .init(1, 0.52),
                .init(0, 1), .init(0.52, 1), .init(1, 1),
            ],
            colors: scheme == .dark ? dark : light
        )
    }
}

// MARK: - 背景

struct PanelBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            VisualEffectBackground()
            Rectangle()
                .fill(PanelTheme.aurora(scheme))
                .opacity(scheme == .dark ? 0.80 : 0.42)
            RadialGradient(
                colors: [PanelTheme.accent.opacity(0.10), .clear],
                center: .init(x: 0.12, y: 0.04),
                startRadius: 0,
                endRadius: 520
            )
            RadialGradient(
                colors: [PanelTheme.indigo.opacity(0.09), .clear],
                center: .init(x: 0.92, y: 0.96),
                startRadius: 0,
                endRadius: 620
            )
            LinearGradient(
                colors: [
                    .white.opacity(scheme == .dark ? 0.025 : 0.42),
                    .clear,
                ],
                startPoint: .top,
                endPoint: .init(x: 0.5, y: 0.55)
            )
            LinearGradient(
                colors: [.clear, .black.opacity(scheme == .dark ? 0.22 : 0.03)],
                startPoint: .center,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 让窗口透视桌面；点击穿透，不抢画布的鼠标事件。
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = PassThroughVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

private final class PassThroughVisualEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - 玻璃表面

/// 编辑卡片用系统材质与细边缘高光；浮动胶囊可用系统 Liquid Glass。
struct GlassCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat = PanelTheme.cardRadius
    var tint: Color?
    var shadow: Bool = true
    private let content: () -> Content

    init(
        radius: CGFloat = PanelTheme.cardRadius,
        tint: Color? = nil,
        shadow: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.radius = radius
        self.tint = tint
        self.shadow = shadow
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content()
            .background(
                scheme == .dark ? Material.ultraThinMaterial : Material.thinMaterial,
                in: shape
            )
            .overlay {
                shape.fill(tint ?? Color.clear)
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [.white.opacity(0.055), .clear, .black.opacity(0.03)]
                            : [.white.opacity(0.16), .clear, .black.opacity(0.055)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [.white.opacity(0.20), .white.opacity(0.04)]
                            : [.white.opacity(0.62), .black.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
            }
            .shadow(
                color: .black.opacity(shadow ? 0.14 : 0),
                radius: shadow ? 18 : 0,
                y: shadow ? 8 : 0
            )
    }
}

struct GlassCapsule<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var tint: Color?
    var shadow: Bool = true
    private let content: () -> Content

    init(
        tint: Color? = nil,
        shadow: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.tint = tint
        self.shadow = shadow
        self.content = content
    }

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                content()
                    .glassEffect(.regular.tint(tint), in: .capsule)
            } else {
                content()
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [.white.opacity(0.28), .white.opacity(0.02)]
                            : [.white.opacity(0.70), .black.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(shadow ? 0.18 : 0), radius: shadow ? 18 : 0, y: shadow ? 9 : 0)
    }
}

// MARK: - 小部件

struct PanelSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.secondary)
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.065))
            .frame(height: 1)
    }
}

struct PanelChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var systemImage: String?
    var selected: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .fixedSize()
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background {
                Capsule(style: .continuous)
                    .fill(selected ? PanelTheme.accent.opacity(0.18) : Color.primary.opacity(0.045))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        selected ? PanelTheme.accent.opacity(0.42) : Color.primary.opacity(0.07),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
    }
}

struct PanelIconButton: View {
    let systemImage: String
    var help: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.05), in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// 悬浮在窗口里的状态条；用系统噪声小的方式提示保存结果。
struct PanelToast: View {
    let text: String
    let kind: Kind

    enum Kind { case success, info }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: kind == .success ? "checkmark.circle.fill" : "info.circle.fill")
                .foregroundStyle(kind == .success ? PanelTheme.accent : Color.secondary)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - 按钮样式

struct PanelPrimaryButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.88))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(PanelTheme.accentGradient(scheme), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: PanelTheme.accent.opacity(0.22), radius: 9, y: 4)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

struct PanelQuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(configuration.isPressed ? 0.09 : 0.045), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.45)
    }
}
