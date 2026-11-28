import Foundation

public struct SelfTestCaseResult: Equatable {
    public let name: String
    public let passed: Bool
    public let detail: String

    public init(name: String, passed: Bool, detail: String) {
        self.name = name
        self.passed = passed
        self.detail = detail
    }
}

public struct SelfTestReport: Equatable {
    public let passed: Int
    public let failed: Int
    public let cases: [SelfTestCaseResult]

    public init(passed: Int, failed: Int, cases: [SelfTestCaseResult]) {
        self.passed = passed
        self.failed = failed
        self.cases = cases
    }
}

/// 合成触控帧的自检。不读真实触控板、不需要任何权限，可在 CI 或任意终端运行。
public enum SelfTest {
    private static let deviceID: Int32 = 7

    public static func run() -> SelfTestReport {
        var results: [SelfTestCaseResult] = []
        results.append(horizontalSwitcherCase())
        results.append(verticalDoesNotOpenCase())
        results.append(threeFingerSwipeOnceCase())
        results.append(pinchRejectedCase())
        results.append(quickFlickCase())
        results.append(configExampleCase())
        results.append(regionTapCase())
        results.append(bindingSpecificityCase())
        results.append(doubleTapCase())
        results.append(longSwipeCase())
        results.append(hardPressCase())
        results.append(oneFingerGateCase())

        let passed = results.filter(\.passed).count
        return SelfTestReport(passed: passed, failed: results.count - passed, cases: results)
    }

    // MARK: - Cases

    private static func switcherBinding() -> GestureBinding {
        GestureBinding(
            id: "window-switcher",
            fingers: 4,
            pattern: .swipe(axis: .horizontal, direction: nil),
            action: .switcher
        )
    }

    private static func horizontalSwitcherCase() -> SelfTestCaseResult {
        let recognizer = GestureRecognizer(bindings: [switcherBinding()])
        let base = fourFingers()

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.05, 0.02), (0.06, 0.05), (0.08, 0.14), (0.10, 0.22)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.35))

        let expected: [GestureEvent] = [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherMoved(steps: 2),
            .switcherCommitted(steps: 2, quickFlick: false),
        ]
        return result(name: "four-finger-horizontal", passed: events == expected, detail: describe(events))
    }

    private static func verticalDoesNotOpenCase() -> SelfTestCaseResult {
        let recognizer = GestureRecognizer(bindings: [switcherBinding()])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.06, xs: base, ys: base.map { _ in 0.70 }))
        events += recognizer.handle(frame(0.08, xs: base, ys: base.map { _ in 0.80 }))
        events += recognizer.handle(lift(0.25))

        return result(name: "four-finger-vertical-no-open", passed: events.isEmpty, detail: describe(events))
    }

    private static func threeFingerSwipeOnceCase() -> SelfTestCaseResult {
        let binding = GestureBinding(
            id: "three-finger-swipe",
            fingers: 3,
            pattern: .swipe(axis: nil, direction: .left),
            action: .shortcut(keys: "ctrl+left")
        )
        let recognizer = GestureRecognizer(bindings: [binding])
        let base: [Float] = [0.45, 0.50, 0.55]

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.06, xs: base.map { $0 - 0.06 }))
        events += recognizer.handle(frame(0.08, xs: base.map { $0 - 0.12 }))
        events += recognizer.handle(frame(0.10, xs: base.map { $0 - 0.16 }))
        events += recognizer.handle(lift(0.20))

        let expected: [GestureEvent] = [.recognized(bindingID: "three-finger-swipe")]
        return result(name: "three-finger-swipe-once", passed: events == expected, detail: describe(events))
    }

    private static func pinchRejectedCase() -> SelfTestCaseResult {
        let recognizer = GestureRecognizer(bindings: [switcherBinding()])
        let spreads: [Float] = [0.100, 0.103, 0.106, 0.112, 0.118, 0.124, 0.130]

        var events: [GestureEvent] = []
        for (index, spread) in spreads.enumerated() {
            events += recognizer.handle(frame(Double(index) * 0.02, xs: fourFingers(spread: spread)))
        }
        events += recognizer.handle(lift(0.20))

        return result(name: "pinch-rejected", passed: events.isEmpty, detail: describe(events))
    }

    private static func quickFlickCase() -> SelfTestCaseResult {
        let recognizer = GestureRecognizer(bindings: [switcherBinding()])
        let base = fourFingers()

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.05, 0.02), (0.06, 0.05), (0.08, 0.12)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.20))

        let expected: [GestureEvent] = [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherCommitted(steps: 1, quickFlick: true),
        ]
        return result(name: "quick-flick", passed: events == expected, detail: describe(events))
    }

    private static func configExampleCase() -> SelfTestCaseResult {
        do {
            try ConfigValidator.validate(SoulTouchConfig.example)
            let warnings = ConfigValidator.warnings(for: SoulTouchConfig.example)
            return result(
                name: "config-example",
                passed: true,
                detail: warnings.isEmpty ? "example config valid" : "valid with \(warnings.count) warnings"
            )
        } catch {
            return result(name: "config-example", passed: false, detail: "\(error)")
        }
    }

    private static func regionTapCase() -> SelfTestCaseResult {
        let binding = GestureBinding(
            id: "corner-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "screenshotArea"),
            region: "top-right"
        )
        let rules = GestureRules(minimumFingers: 1, enableOneFinger: true)
        let recognizer = GestureRecognizer(bindings: [binding], rules: rules)

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.8], ys: [0.9]))
        events += recognizer.handle(frame(0.05, xs: [0.8], ys: [0.9]))
        events += recognizer.handle(lift(0.12))

        let expected: [GestureEvent] = [.recognized(bindingID: "corner-tap")]
        return result(name: "region-tap", passed: events == expected, detail: describe(events))
    }

    private static func bindingSpecificityCase() -> SelfTestCaseResult {
        let anyBinding = GestureBinding(
            id: "any-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop")
        )
        let cornerBinding = GestureBinding(
            id: "corner-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "screenshotArea"),
            region: "top-right"
        )
        let rules = GestureRules(minimumFingers: 1, enableOneFinger: true)
        let recognizer = GestureRecognizer(bindings: [anyBinding, cornerBinding], rules: rules)

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.8], ys: [0.9]))
        events += recognizer.handle(frame(0.05, xs: [0.8], ys: [0.9]))
        events += recognizer.handle(lift(0.12))

        let expected: [GestureEvent] = [.recognized(bindingID: "corner-tap")]
        return result(name: "specificity", passed: events == expected, detail: describe(events))
    }

    private static func doubleTapCase() -> SelfTestCaseResult {
        let single = GestureBinding(
            id: "single",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop")
        )
        let double = GestureBinding(
            id: "double",
            fingers: 1,
            pattern: .tap(count: 2),
            action: .system(name: "playPause")
        )
        let rules = GestureRules(minimumFingers: 1, enableOneFinger: true)
        let recognizer = GestureRecognizer(bindings: [single, double], rules: rules)

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.5], ys: [0.5]))
        events += recognizer.handle(frame(0.04, xs: [0.5], ys: [0.5]))
        events += recognizer.handle(lift(0.10))
        events += recognizer.handle(frame(0.20, xs: [0.5], ys: [0.5]))
        events += recognizer.handle(frame(0.24, xs: [0.5], ys: [0.5]))
        events += recognizer.handle(lift(0.30))
        events += recognizer.flushPendingTaps()

        let expected: [GestureEvent] = [.recognized(bindingID: "double")]
        return result(name: "double-tap", passed: events == expected, detail: describe(events))
    }

    private static func longSwipeCase() -> SelfTestCaseResult {
        var binding = GestureBinding(
            id: "long-swipe",
            fingers: 3,
            pattern: .swipe(axis: nil, direction: .right),
            action: .system(name: "missionControl")
        )
        binding.trigger.operations[0].long = true
        let recognizer = GestureRecognizer(bindings: [binding])
        let base: [Float] = [0.45, 0.50, 0.55]

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.60, xs: base))
        events += recognizer.handle(frame(0.70, xs: base.map { $0 + 0.20 }))
        events += recognizer.handle(lift(0.80))

        let expected: [GestureEvent] = [.recognized(bindingID: "long-swipe")]
        return result(name: "long-swipe", passed: events == expected, detail: describe(events))
    }

    private static func hardPressCase() -> SelfTestCaseResult {
        let binding = GestureBinding(
            id: "hard-tap",
            fingers: 4,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop"),
            press: .hard
        )
        let recognizer = GestureRecognizer(bindings: [binding])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base, pressures: Array(repeating: 40, count: 4)))
        events += recognizer.handle(frame(0.05, xs: base, pressures: Array(repeating: 90, count: 4)))
        events += recognizer.handle(lift(0.12))

        let expected: [GestureEvent] = [.recognized(bindingID: "hard-tap")]
        return result(name: "hard-press", passed: events == expected, detail: describe(events))
    }

    private static func oneFingerGateCase() -> SelfTestCaseResult {
        let binding = GestureBinding(
            id: "corner-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop"),
            region: "top-right"
        )
        let recognizer = GestureRecognizer(bindings: [binding])

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.8], ys: [0.9]))
        events += recognizer.handle(frame(0.05, xs: [0.8], ys: [0.9]))
        events += recognizer.handle(lift(0.12))

        return result(name: "one-finger-gated-off", passed: events.isEmpty, detail: describe(events))
    }

    // MARK: - Helpers

    private static func result(name: String, passed: Bool, detail: String) -> SelfTestCaseResult {
        SelfTestCaseResult(name: name, passed: passed, detail: detail)
    }

    private static func describe(_ events: [GestureEvent]) -> String {
        events.isEmpty ? "no events" : "events: \(events)"
    }

    private static func frame(
        _ timestamp: Double,
        xs: [Float],
        ys: [Float]? = nil,
        pressures: [Float]? = nil
    ) -> TouchFrame {
        let contacts = xs.enumerated().map { index, x in
            TouchContact(
                id: Int32(index),
                state: 4,
                x: x,
                y: ys?[index] ?? (0.5 + Float(index) * 0.01),
                pressure: pressures?[index] ?? 0
            )
        }
        return TouchFrame(
            deviceID: deviceID,
            timestamp: timestamp,
            number: Int32(contacts.count),
            contacts: contacts
        )
    }

    private static func lift(_ timestamp: Double) -> TouchFrame {
        TouchFrame(deviceID: deviceID, timestamp: timestamp, number: 0, contacts: [])
    }

    /// 四指横排，`spread` 是首尾 x 的归一化距离。
    private static func fourFingers(spread: Float = 0.10) -> [Float] {
        let center: Float = 0.5
        return [
            center - spread / 2,
            center - spread / 6,
            center + spread / 6,
            center + spread / 2,
        ]
    }
}