import XCTest
@testable import SoulTouchCore

final class ShortcutParserTests: XCTestCase {
    func testParsesModifiersAndLetterIgnoringCaseAndSpaces() throws {
        let shortcut = try ShortcutParser.parse(" Cmd + Shift + A ")
        XCTAssertEqual(shortcut.modifiers, [.command, .shift])
        XCTAssertEqual(shortcut.key, .letter("a"))
    }

    func testParsesCommandShiftDigitExample() throws {
        let shortcut = try ShortcutParser.parse("cmd+shift+4")
        XCTAssertEqual(shortcut.modifiers, [.command, .shift])
        XCTAssertEqual(shortcut.key, .digit(4))
    }

    func testParsesControlOptionDigit() throws {
        let shortcut = try ShortcutParser.parse("ctrl+opt+4")
        XCTAssertEqual(shortcut.modifiers, [.control, .option])
        XCTAssertEqual(shortcut.key, .digit(4))
    }

    func testParsesFunctionKeys() throws {
        XCTAssertEqual(try ShortcutParser.parse("f1").key, .function(1))
        XCTAssertEqual(try ShortcutParser.parse("CMD+F12").key, .function(12))
    }

    func testParsesNamedKeys() throws {
        XCTAssertEqual(try ShortcutParser.parse("cmd+space").key, .space)
        XCTAssertEqual(try ShortcutParser.parse("cmd+return").key, .returnKey)
        XCTAssertEqual(try ShortcutParser.parse("escape").key, .escape)
        XCTAssertEqual(try ShortcutParser.parse("tab").key, .tab)
        XCTAssertEqual(try ShortcutParser.parse("delete").key, .delete)
        XCTAssertEqual(try ShortcutParser.parse("forwarddelete").key, .forwardDelete)
    }

    func testParsesArrows() throws {
        XCTAssertEqual(try ShortcutParser.parse("cmd+left").key, .leftArrow)
        XCTAssertEqual(try ShortcutParser.parse("cmd+rightarrow").key, .rightArrow)
        XCTAssertEqual(try ShortcutParser.parse("cmd+up").key, .upArrow)
        XCTAssertEqual(try ShortcutParser.parse("cmd+arrowdown").key, .downArrow)
    }

    func testParsesSymbols() throws {
        XCTAssertEqual(try ShortcutParser.parse("cmd+-").key, .symbol("-"))
        XCTAssertEqual(try ShortcutParser.parse("cmd+=").key, .symbol("="))
        XCTAssertEqual(try ShortcutParser.parse("cmd+plus").key, .symbol("+"))
        XCTAssertEqual(try ShortcutParser.parse("cmd+[").key, .symbol("["))
        XCTAssertEqual(try ShortcutParser.parse("cmd+backslash").key, .symbol("\\"))
    }

    func testParsesKeyWithoutModifier() throws {
        let shortcut = try ShortcutParser.parse("a")
        XCTAssertEqual(shortcut.modifiers, [])
        XCTAssertEqual(shortcut.key, .letter("a"))
    }

    func testEmptyThrows() {
        XCTAssertThrowsError(try ShortcutParser.parse("   ")) { error in
            XCTAssertEqual(error as? ShortcutParseError, .empty)
        }
    }

    func testMissingKeyThrows() {
        XCTAssertThrowsError(try ShortcutParser.parse("cmd+shift")) { error in
            XCTAssertEqual(error as? ShortcutParseError, .missingKey)
        }
    }

    func testUnknownTokenThrows() {
        XCTAssertThrowsError(try ShortcutParser.parse("cmd+hyper+a")) { error in
            XCTAssertEqual(error as? ShortcutParseError, .unknownToken("hyper"))
        }
    }

    func testMultipleKeysThrow() {
        XCTAssertThrowsError(try ShortcutParser.parse("cmd+a+b")) { error in
            XCTAssertEqual(error as? ShortcutParseError, .multipleKeys)
        }
    }

    func testFunctionKeyRangeIsOneThroughTwelve() {
        XCTAssertThrowsError(try ShortcutParser.parse("f0")) { error in
            XCTAssertEqual(error as? ShortcutParseError, .unknownToken("f0"))
        }
        XCTAssertThrowsError(try ShortcutParser.parse("f13")) { error in
            XCTAssertEqual(error as? ShortcutParseError, .unknownToken("f13"))
        }
    }
}
