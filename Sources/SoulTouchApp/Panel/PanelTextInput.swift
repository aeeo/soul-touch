import AppKit
import SwiftUI

/// AppKit 文本输入：macOS 的 SwiftUI TextField 在玻璃面板上会保留白色 field editor 背景，
/// 这里用无边框、无背景的 NSTextField，保证和面板材质一致。
struct PanelTextInput: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var font: NSFont = .systemFont(ofSize: 12)
    var alignment: NSTextAlignment = .left

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.font = font
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.alignment = alignment
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
        field.placeholderString = placeholder
        field.font = font
        field.alignment = alignment
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PanelTextInput

        init(_ parent: PanelTextInput) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
    }
}

/// 带玻璃底色的输入框；内部仍是 `PanelTextInput`，避免白色 field editor。
struct PanelInputField<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        content()
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                Color.black.opacity(scheme == .dark ? 0.20 : 0.035),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        scheme == .dark
                            ? Color.white.opacity(0.10)
                            : Color.black.opacity(0.08),
                        lineWidth: 1
                    )
            }
    }
}

/// 数值输入：内部用字符串草稿，提交时再转 Double；外部值变化时同步。
struct PanelNumberInput: View {
    @Binding var value: Double
    var placeholder: String = ""

    @State private var draft = ""

    var body: some View {
        PanelTextInput(text: $draft, placeholder: placeholder, alignment: .right)
            .onAppear { draft = Self.format(value) }
            .onChange(of: value) { _, newValue in
                let formatted = Self.format(newValue)
                if Double(draft) != newValue {
                    draft = formatted
                }
            }
            .onChange(of: draft) { _, newValue in
                let normalized = newValue.replacingOccurrences(of: ",", with: ".")
                if let parsed = Double(normalized), parsed.isFinite {
                    value = parsed
                }
            }
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }
}
