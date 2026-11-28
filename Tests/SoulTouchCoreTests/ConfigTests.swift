import XCTest
import SoulTouchCore

final class ConfigTests: XCTestCase {
    func testExampleFileDecodesMatchesTemplateAndValidates() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fileURL = packageRoot.appendingPathComponent("config.example.json")

        let data = try Data(contentsOf: fileURL)
        let decoded = try SoulTouchConfig.decode(from: data)

        XCTAssertEqual(decoded.config.version, 4)
        XCTAssertEqual(decoded.config, SoulTouchConfig.example)
        XCTAssertNoThrow(try ConfigValidator.validate(decoded.config))

        let encoded = try SoulTouchConfig.encoder().encode(decoded.config)
        let roundTripped = try SoulTouchConfig.decode(from: encoded)
        XCTAssertEqual(roundTripped.config, decoded.config)
    }

    func testExampleTemplatePassesValidation() {
        XCTAssertNoThrow(try ConfigValidator.validate(SoulTouchConfig.example))
    }

    // MARK: - v1 迁移

    func testLegacyFormatsAreRejectedWithoutImplicitMigration() {
        for version in [1, 2, 3] {
            let json = "{\"version\":\(version),\"gestures\":[]}"
            XCTAssertThrowsError(try SoulTouchConfig.decode(from: Data(json.utf8)))
        }
    }

    func testUnknownVersionFailsDecoding() {
        let data = Data(#"{"version":5,"gestures":[]}"#.utf8)
        XCTAssertThrowsError(try SoulTouchConfig.decode(from: data))
    }

    func testValidatorRejectsVersionOne() {
        let error = validationError(config(version: 1, gestures: [validSwitcher()]))
        XCTAssertEqual(error?.path, "version")
    }

    // MARK: - 手指数 / 触发器

    func testOneToFiveFingersAllPassValidation() {
        for fingers in 1...5 {
            let binding = GestureBinding(
                id: "gesture-\(fingers)",
                fingers: fingers,
                pattern: .tap(count: 1),
                action: .shortcut(keys: "ctrl+tab")
            )
            XCTAssertNoThrow(
                try ConfigValidator.validate(config(gestures: [binding])),
                "\(fingers) 指绑定必须合法"
            )
        }
    }

    func testFingersOutOfRangeThrow() {
        for fingers in [0, 6] {
            let binding = GestureBinding(
                id: "bad-fingers",
                fingers: fingers,
                pattern: .swipe(axis: .horizontal, direction: nil),
                action: .shortcut(keys: "ctrl+tab")
            )
            let error = validationError(config(gestures: [binding]))
            XCTAssertEqual(error?.path, "gestures[0].trigger.fingers", "\(fingers) 指必须被拒绝")
        }
    }

    func testDuplicateTriggerThrows() {
        let first = GestureBinding(
            id: "swipe-a",
            fingers: 4,
            pattern: .swipe(axis: nil, direction: .left),
            action: .shortcut(keys: "ctrl+left")
        )
        let second = GestureBinding(
            id: "swipe-b",
            fingers: 4,
            pattern: .swipe(axis: nil, direction: .left),
            action: .shortcut(keys: "ctrl+right")
        )

        let error = validationError(config(gestures: [first, second]))
        XCTAssertNotNil(error, "同一触发器不能重复配置")
    }

    func testDuplicateIDThrows() {
        let first = validSwitcher(id: "same")
        let second = GestureBinding(
            id: "same",
            fingers: 3,
            pattern: .swipe(axis: nil, direction: .left),
            action: .shortcut(keys: "ctrl+left")
        )

        let error = validationError(config(gestures: [first, second]))
        XCTAssertEqual(error?.path, "gestures[1].id")
    }

    func testTwoEnabledSwitchersThrow() {
        let horizontal = GestureBinding(
            id: "switcher-h",
            fingers: 4,
            pattern: .swipe(axis: .horizontal, direction: nil),
            action: .switcher
        )
        let vertical = GestureBinding(
            id: "switcher-v",
            fingers: 4,
            pattern: .swipe(axis: .vertical, direction: nil),
            action: .switcher
        )

        let error = validationError(config(gestures: [horizontal, vertical]))
        XCTAssertEqual(error?.path, "gestures", "最多只能启用一条 switcher 绑定")
    }

    func testSwitcherActionRequiresSwipePattern() {
        let binding = GestureBinding(
            id: "bad-switcher",
            fingers: 4,
            pattern: .hold,
            action: .switcher
        )

        let error = validationError(config(gestures: [binding]))
        XCTAssertEqual(error?.path, "gestures[0].trigger.operations")
    }

    func testOperationDirectionsMustMatchSwipe() {
        var config = SoulTouchConfig.example
        config.gestures[0].trigger.operations[0].directions = []
        XCTAssertThrowsError(try ConfigValidator.validate(config))
        config.gestures[0].trigger.operations[0].swipe = false
        config.gestures[0].action = .system(name: "copy")
        XCTAssertNoThrow(try ConfigValidator.validate(config))
    }

    func testTapCountOutOfRangeThrows() {
        let binding = GestureBinding(
            id: "bad-tap",
            fingers: 4,
            pattern: .tap(count: 4),
            action: .shortcut(keys: "cmd+space")
        )

        let error = validationError(config(gestures: [binding]))
        XCTAssertEqual(error?.path, "gestures[0].trigger.operations")
    }

    // MARK: - 区域

    func testOverlappingRegionsThrow() {
        let regions = [
            TrackpadRegion(id: "left", name: "左", x: 0, y: 0, width: 0.5, height: 0.5),
            TrackpadRegion(id: "center", name: "中", x: 0.25, y: 0.25, width: 0.5, height: 0.5),
        ]

        let error = validationError(config(gestures: [validSwitcher()], regions: regions))
        XCTAssertEqual(error?.path, "trackpad.regions")
    }

    func testRegionOutsideTrackpadThrows() {
        let regions = [
            TrackpadRegion(id: "wide", name: "宽", x: 0.8, y: 0, width: 0.3, height: 0.5),
        ]

        let error = validationError(config(gestures: [validSwitcher()], regions: regions))
        XCTAssertEqual(error?.path, "trackpad.regions[0]")
    }

    func testRegionIDCannotBeReservedAny() {
        let regions = [
            TrackpadRegion(id: "any", name: "任意", x: 0, y: 0, width: 0.34, height: 0.5),
        ]

        let error = validationError(config(gestures: [validSwitcher()], regions: regions))
        XCTAssertEqual(error?.path, "trackpad.regions[0].id")
    }

    func testRegionCountIsLimited() {
        let regions = (1...13).map { index in
            TrackpadRegion(
                id: "region-\(index)",
                name: "区域 \(index)",
                x: 0,
                y: 0,
                width: 0.08,
                height: 0.08
            )
        }

        let error = validationError(config(gestures: [validSwitcher()], regions: regions))
        XCTAssertEqual(error?.path, "trackpad.regions")
    }

    func testBindingReferencingUnknownRegionThrows() {
        let binding = GestureBinding(
            id: "unknown-region",
            fingers: 4,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "ctrl+tab"),
            region: "missing-region"
        )

        let error = validationError(config(gestures: [binding]))
        XCTAssertEqual(error?.path, "gestures[0].trigger.region")
    }

    func testBindingReferencingConfiguredRegionPasses() {
        let regions = [
            TrackpadRegion(id: "top-right", name: "右上", x: 0.66, y: 0, width: 0.34, height: 0.5),
        ]
        let binding = GestureBinding(
            id: "corner",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "ctrl+tab"),
            region: "top-right"
        )

        XCTAssertNoThrow(
            try ConfigValidator.validate(config(gestures: [binding], regions: regions))
        )
    }

    // MARK: - switcher / 阈值

    func testStepOutOfRangeThrows() {
        let error = validationError(config(gestures: [validSwitcher()], stepMillimeters: 2))
        XCTAssertEqual(error?.path, "switcher.stepMillimeters")
    }

    func testMaxCardsOutOfRangeThrows() {
        let error = validationError(config(gestures: [validSwitcher()], maxCards: 0))
        XCTAssertEqual(error?.path, "switcher.maxCards")
    }

    func testPressureHardMustExceedPressureLight() {
        let thresholds = TrackpadThresholds(pressureLight: 0.8, pressureHard: 0.5)
        let error = validationError(
            config(gestures: [validSwitcher()], thresholds: thresholds)
        )
        XCTAssertEqual(error?.path, "trackpad.thresholds.pressureHard")
    }

    // MARK: - 动作

    func testSystemActionCatalogHasFortyOneActions() {
        XCTAssertEqual(SystemActionCatalog.actions.count, 41)
    }

    func testEveryCatalogSystemActionPassesValidation() {
        for id in SystemActionCatalog.actions.map(\.id) {
            XCTAssertNotNil(SystemActionCatalog.action(id: id), "目录应能按 id 找回 \(id)")
            let binding = GestureBinding(
                id: "system-\(id)",
                fingers: 4,
                pattern: .tap(count: 1),
                action: .system(name: id)
            )
            XCTAssertNoThrow(
                try ConfigValidator.validate(config(gestures: [binding])),
                "系统动作 \(id) 应能通过校验"
            )
        }
    }

    func testUnknownSystemActionThrows() {
        let binding = GestureBinding(
            id: "bad-system",
            fingers: 4,
            pattern: .tap(count: 1),
            action: .system(name: "definitelyNotAnAction")
        )

        let error = validationError(config(gestures: [binding]))
        XCTAssertEqual(error?.path, "gestures[0].action.name")
    }

    func testGestureActionJSONRoundTrip() throws {
        let actions: [GestureAction] = [
            .switcher,
            .shortcut(keys: "cmd+shift+4"),
            .system(name: "missionControl"),
            .app(bundleId: "com.apple.Terminal"),
            .url(url: "https://example.com/a/b"),
            .run(program: "/usr/bin/open", args: ["-a", "Terminal"]),
        ]

        for action in actions {
            let data = try SoulTouchConfig.encoder().encode(action)
            let decoded = try SoulTouchConfig.decoder().decode(GestureAction.self, from: data)
            XCTAssertEqual(decoded, action)

            let json = try XCTUnwrap(String(data: data, encoding: .utf8))
            XCTAssertTrue(json.contains("\"type\""), "missing type in \(json)")
        }

        let urlData = try SoulTouchConfig.encoder().encode(GestureAction.url(url: "https://example.com/a/b"))
        let urlJSON = try XCTUnwrap(String(data: urlData, encoding: .utf8))
        XCTAssertTrue(urlJSON.contains("https://example.com/a/b"), "slashes must not be escaped: \(urlJSON)")
    }

    func testUnknownActionTypeFailsDecoding() {
        let data = Data(#"{"type":"notify","keys":"x"}"#.utf8)
        XCTAssertThrowsError(try SoulTouchConfig.decoder().decode(GestureAction.self, from: data))
    }

    // MARK: - 默认值与警示

    func testWrapDefaultsToFalseAndDecodesTrue() throws {
        let withoutWrap = #"{"version":4,"switcher":{},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        let defaulted = try SoulTouchConfig.decode(from: Data(withoutWrap.utf8))
        XCTAssertFalse(defaulted.config.switcher.wrap)

        let withWrap = #"{"version":4,"switcher":{"wrap":true},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        let wrapped = try SoulTouchConfig.decode(from: Data(withWrap.utf8))
        XCTAssertTrue(wrapped.config.switcher.wrap)
    }

    func testSwitcherPositionDefaultsToCenterAndDecodesTop() throws {
        let withoutPosition = #"{"version":4,"switcher":{},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        let defaulted = try SoulTouchConfig.decode(from: Data(withoutPosition.utf8))
        XCTAssertEqual(defaulted.config.switcher.position, .center)

        let topJSON = #"{"version":4,"switcher":{"position":"top"},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        let top = try SoulTouchConfig.decode(from: Data(topJSON.utf8))
        XCTAssertEqual(top.config.switcher.position, .top)
    }

    func testUnknownSwitcherPositionFailsDecoding() {
        let invalid = #"{"version":4,"switcher":{"position":"left"},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        XCTAssertThrowsError(try SoulTouchConfig.decode(from: Data(invalid.utf8)))
    }

    func testScrollModeDefaultsToWindowsAndDecodesSelector() throws {
        let withoutMode = #"{"version":4,"switcher":{},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        let defaulted = try SoulTouchConfig.decode(from: Data(withoutMode.utf8))
        XCTAssertEqual(defaulted.config.switcher.scrollMode, .windows)

        let selectorJSON = #"{"version":4,"switcher":{"scrollMode":"selector"},"gestures":[{"id":"g","enabled":true,"trigger":{"fingers":4,"region":"any","operations":[{"press":"any","systemPress":"any","long":false,"swipe":false,"directions":[]}]},"action":{"type":"shortcut","keys":"ctrl+tab"}}]}"#
        let selector = try SoulTouchConfig.decode(from: Data(selectorJSON.utf8))
        XCTAssertEqual(selector.config.switcher.scrollMode, .selector)
    }

    func testWarningsForFourFingerVerticalBinding() {
        let binding = GestureBinding(
            id: "mission-control",
            fingers: 4,
            pattern: .swipe(axis: nil, direction: .up),
            action: .system(name: "missionControl")
        )
        let config = config(gestures: [binding])

        XCTAssertNoThrow(try ConfigValidator.validate(config))
        let warnings = ConfigValidator.warnings(for: config)
        XCTAssertTrue(
            warnings.contains { $0.contains("Mission Control") },
            "expected Mission Control warning, got \(warnings)"
        )
    }

    func testWarningsForThreeFingerBinding() {
        let binding = GestureBinding(
            id: "three-finger-drag",
            fingers: 3,
            pattern: .swipe(axis: nil, direction: .left),
            action: .shortcut(keys: "ctrl+left")
        )
        let config = config(gestures: [binding])

        let warnings = ConfigValidator.warnings(for: config)
        XCTAssertTrue(
            warnings.contains { $0.contains("三指拖移") },
            "expected three-finger drag warning, got \(warnings)"
        )
    }

    func testEmptyGesturesThrows() {
        let error = validationError(config(gestures: []))
        XCTAssertEqual(error?.path, "gestures")
    }

    // MARK: - Helpers

    private func validSwitcher(id: String = "window-switcher") -> GestureBinding {
        GestureBinding(
            id: id,
            fingers: 4,
            pattern: .swipe(axis: .horizontal, direction: nil),
            action: .switcher
        )
    }

    private func config(
        version: Int = 4,
        gestures: [GestureBinding],
        regions: [TrackpadRegion] = TrackpadConfig.defaultRegions,
        thresholds: TrackpadThresholds = TrackpadThresholds(),
        stepMillimeters: Int = 10,
        maxCards: Int = 12
    ) -> SoulTouchConfig {
        SoulTouchConfig(
            version: version,
            engine: EngineConfig(),
            trackpad: TrackpadConfig(regions: regions, thresholds: thresholds),
            switcher: SwitcherConfig(stepMillimeters: stepMillimeters, maxCards: maxCards),
            gestures: gestures
        )
    }

    private func validationError(_ config: SoulTouchConfig) -> ConfigValidationError? {
        do {
            try ConfigValidator.validate(config)
            return nil
        } catch {
            return error as? ConfigValidationError
        }
    }
}