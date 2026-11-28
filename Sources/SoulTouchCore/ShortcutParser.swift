import Foundation

/// 快捷键修饰键。与 AppKit/CoreGraphics 解耦，方便纯逻辑单测。
public struct ShortcutModifiers: OptionSet, Equatable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let command = ShortcutModifiers(rawValue: 1 << 0)
    public static let control = ShortcutModifiers(rawValue: 1 << 1)
    public static let option = ShortcutModifiers(rawValue: 1 << 2)
    public static let shift = ShortcutModifiers(rawValue: 1 << 3)
}

/// 解析后的按键。Platform 层负责映射到 CGKeyCode。
public enum ShortcutKey: Equatable {
    case letter(Character)
    case digit(Int)
    case function(Int)
    case space
    case returnKey
    case escape
    case tab
    case delete
    case forwardDelete
    case leftArrow
    case rightArrow
    case upArrow
    case downArrow
    case symbol(Character)
}

public struct ParsedShortcut: Equatable {
    public var modifiers: ShortcutModifiers
    public var key: ShortcutKey

    public init(modifiers: ShortcutModifiers = [], key: ShortcutKey) {
        self.modifiers = modifiers
        self.key = key
    }
}

public enum ShortcutParseError: Error, Equatable, CustomStringConvertible {
    case empty
    case unknownToken(String)
    case missingKey
    case multipleKeys

    public var description: String {
        switch self {
        case .empty:
            return "快捷键为空"
        case .unknownToken(let token):
            return "无法识别的快捷键片段：\(token)"
        case .missingKey:
            return "快捷键缺少主键"
        case .multipleKeys:
            return "快捷键只能包含一个主键"
        }
    }
}

/// 解析 `cmd+shift+4`、`ctrl+up`、`f11` 这类字符串。
public enum ShortcutParser {
    private static let symbols: Set<Character> = [
        "-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`",
    ]

    public static func parse(_ text: String) throws -> ParsedShortcut {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShortcutParseError.empty }

        let tokens = trimmed
            .split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        var modifiers: ShortcutModifiers = []
        var matchedKey: ShortcutKey?

        for token in tokens {
            guard !token.isEmpty else {
                throw ShortcutParseError.unknownToken("")
            }

            if let modifier = modifier(for: token) {
                modifiers.insert(modifier)
                continue
            }

            guard let parsedKey = Self.key(for: token) else {
                throw ShortcutParseError.unknownToken(token)
            }
            guard matchedKey == nil else {
                throw ShortcutParseError.multipleKeys
            }
            matchedKey = parsedKey
        }

        guard let matchedKey else {
            throw ShortcutParseError.missingKey
        }
        return ParsedShortcut(modifiers: modifiers, key: matchedKey)
    }

    private static func modifier(for token: String) -> ShortcutModifiers? {
        switch token.lowercased() {
        case "cmd", "command":
            return .command
        case "ctrl", "control":
            return .control
        case "opt", "option", "alt":
            return .option
        case "shift":
            return .shift
        default:
            return nil
        }
    }

    private static func key(for token: String) -> ShortcutKey? {
        let lower = token.lowercased()

        if lower.count == 1, let character = lower.first {
            if character >= "a", character <= "z" {
                return .letter(character)
            }
            if let value = character.wholeNumberValue, (0...9).contains(value) {
                return .digit(value)
            }
            if symbols.contains(character) {
                return .symbol(character)
            }
        }

        if lower.first == "f",
           lower.count > 1,
           let number = Int(lower.dropFirst()),
           (1...12).contains(number) {
            return .function(number)
        }

        switch lower {
        case "space", "spacebar":
            return .space
        case "return", "enter":
            return .returnKey
        case "escape", "esc":
            return .escape
        case "tab":
            return .tab
        case "delete", "backspace":
            return .delete
        case "forwarddelete", "fwddelete":
            return .forwardDelete
        case "left", "leftarrow", "arrowleft":
            return .leftArrow
        case "right", "rightarrow", "arrowright":
            return .rightArrow
        case "up", "uparrow", "arrowup":
            return .upArrow
        case "down", "downarrow", "arrowdown":
            return .downArrow

        case "plus":
            return .symbol("+")
        case "minus":
            return .symbol("-")
        case "equal", "equals":
            return .symbol("=")
        case "leftbracket":
            return .symbol("[")
        case "rightbracket":
            return .symbol("]")
        case "semicolon":
            return .symbol(";")
        case "quote", "apostrophe":
            return .symbol("'")
        case "comma":
            return .symbol(",")
        case "period", "dot":
            return .symbol(".")
        case "slash":
            return .symbol("/")
        case "backslash":
            return .symbol("\\")
        case "grave", "backtick":
            return .symbol("`")
        default:
            return nil
        }
    }
}
