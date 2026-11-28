import XCTest
import SoulTouchCore

final class GestureRecognizerTests: XCTestCase {
    private let deviceID: Int32 = 1

    // MARK: - 1. 四指横向

    func testFourFingerHorizontalRightOpensMovesAndCommits() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.05, 0.02), (0.06, 0.05), (0.08, 0.14), (0.10, 0.22)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherMoved(steps: 2),
            .switcherCommitted(steps: 2, quickFlick: false),
        ])
    }

    func testFourFingerHorizontalLeftUsesNegativeSteps() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.05, -0.02), (0.06, -0.05), (0.08, -0.14), (0.10, -0.22)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: -1),
            .switcherMoved(steps: -2),
            .switcherCommitted(steps: -2, quickFlick: false),
        ])
    }

    // MARK: - 2. 纵向不打开横向 switcher

    func testFourFingerVerticalSwitcherUsesVerticalSteps() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .vertical)])
        let xs = fourFingers()
        let ys: [Float] = [0.45, 0.48, 0.52, 0.55]

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: xs, ys: ys))
        events += recognizer.handle(frame(0.02, xs: xs, ys: ys))
        events += recognizer.handle(frame(0.04, xs: xs, ys: ys))
        events += recognizer.handle(frame(0.06, xs: xs, ys: ys.map { $0 + 0.07 }))
        events += recognizer.handle(frame(0.08, xs: xs, ys: ys.map { $0 + 0.20 }))
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .vertical),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherCommitted(steps: 1, quickFlick: false),
        ])
    }

    func testMakeTouchStateThreeCountsAsTouching() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        let makeTouch: [Int32] = [3, 3, 3, 3]

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base, states: makeTouch))
        events += recognizer.handle(frame(0.02, xs: base, states: makeTouch))
        events += recognizer.handle(frame(0.04, xs: base, states: makeTouch))
        events += recognizer.handle(frame(0.06, xs: base.map { $0 + 0.05 }, states: makeTouch))
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherCommitted(steps: 0, quickFlick: false),
        ])
    }

    func testFourFingerVerticalDoesNotOpenHorizontalSwitcher() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.06, xs: base, ys: base.map { _ in 0.70 }))
        events += recognizer.handle(frame(0.08, xs: base, ys: base.map { _ in 0.80 }))
        events += recognizer.handle(lift(0.25))

        XCTAssertTrue(events.isEmpty, "vertical movement must not open a horizontal switcher: \(events)")
    }

    // MARK: - 3. quick flick

    func testQuickFlickCommitsQuickFlickTrue() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.05, 0.02), (0.06, 0.05), (0.08, 0.12)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.20))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherCommitted(steps: 1, quickFlick: true),
        ])
    }

    // MARK: - 4. pinch 拒绝

    func testPinchWithStableCentroidIsRejected() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let spreads: [Float] = [0.100, 0.103, 0.106, 0.112, 0.118, 0.124, 0.130]

        var events: [GestureEvent] = []
        for (index, spread) in spreads.enumerated() {
            events += recognizer.handle(frame(Double(index) * 0.02, xs: fourFingers(spread: spread)))
        }
        events += recognizer.handle(lift(0.20))

        XCTAssertTrue(events.isEmpty, "pinch must not emit: \(events)")
    }

    // MARK: - 5. palm 过滤

    func testPalmContactIsFilteredAndFourFingerSwitcherStillWorks() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        let palm = TouchContact(id: 99, state: 4, x: 0.50, y: 0.90)

        func palmFrame(_ timestamp: Double, dx: Float) -> TouchFrame {
            var contacts = base.enumerated().map { index, x in
                TouchContact(id: Int32(index), state: 4, x: x + dx, y: 0.50 + Float(index) * 0.01)
            }
            contacts.append(palm)
            return TouchFrame(deviceID: deviceID, timestamp: timestamp, number: 5, contacts: contacts)
        }

        var events: [GestureEvent] = []
        events += recognizer.handle(palmFrame(0.0, dx: 0))
        events += recognizer.handle(palmFrame(0.02, dx: 0))
        events += recognizer.handle(palmFrame(0.04, dx: 0))
        events += recognizer.handle(palmFrame(0.05, dx: 0.02))
        events += recognizer.handle(palmFrame(0.06, dx: 0.05))
        events += recognizer.handle(palmFrame(0.08, dx: 0.14))
        events += recognizer.handle(palmFrame(0.10, dx: 0.22))
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherMoved(steps: 2),
            .switcherCommitted(steps: 2, quickFlick: false),
        ])
    }

    func testFiveMovingFingersDoNotTriggerFourFingerSwitcher() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base: [Float] = [0.35, 0.42, 0.50, 0.58, 0.65]

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.10), (0.10, 0.14)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.35))

        XCTAssertTrue(events.isEmpty, "5 根手指都在动时不能退回 4 指绑定：\(events)")
    }

    // MARK: - 6. settle 1 -> 2 -> 4

    func testSettleFromOneToTwoToFourFingersStillOpens() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.00, xs: [0.50]))
        events += recognizer.handle(frame(0.01, xs: [0.45, 0.55]))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.06, xs: base.map { $0 + 0.05 }))
        events += recognizer.handle(frame(0.08, xs: base.map { $0 + 0.14 }))
        events += recognizer.handle(frame(0.10, xs: base.map { $0 + 0.22 }))
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherMoved(steps: 2),
            .switcherCommitted(steps: 2, quickFlick: false),
        ])
    }

    // MARK: - 7. 三指 swipe 只触发一次

    func testThreeFingerSwipeEmitsOnlyOnce() {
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

        XCTAssertEqual(events, [.recognized(bindingID: "three-finger-swipe")])
    }

    // MARK: - 8. tap / hold

    func testTapFiresOnShortRelease() {
        let tap = GestureBinding(
            id: "four-finger-tap",
            fingers: 4,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space")
        )
        let recognizer = GestureRecognizer(bindings: [tap])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(lift(0.20))

        XCTAssertEqual(events, [.recognized(bindingID: "four-finger-tap")])
    }

    func testTapDoesNotFireAfterTravelingMoreThanThreeMillimeters() {
        let tap = GestureBinding(
            id: "four-finger-tap",
            fingers: 4,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space")
        )
        let recognizer = GestureRecognizer(bindings: [tap])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.06, xs: base.map { $0 + 0.05 }))
        events += recognizer.handle(lift(0.15))

        XCTAssertTrue(events.isEmpty, "tap must not fire after a real movement: \(events)")
    }

    func testHoldFiresAfterDelayAndSuppressesTap() {
        let tap = GestureBinding(
            id: "four-finger-tap",
            fingers: 4,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space")
        )
        let hold = GestureBinding(
            id: "four-finger-hold",
            fingers: 4,
            pattern: .hold,
            action: .shortcut(keys: "ctrl+up")
        )
        let recognizer = GestureRecognizer(bindings: [tap, hold])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.55, xs: base))
        events += recognizer.handle(lift(0.60))

        XCTAssertEqual(events, [.recognized(bindingID: "four-finger-hold")])
    }

    // MARK: - 9. 取消

    func testCancelReturnsSwitcherCancelledAndPreventsCommit() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: base))
        events += recognizer.handle(frame(0.02, xs: base))
        events += recognizer.handle(frame(0.04, xs: base))
        events += recognizer.handle(frame(0.06, xs: base.map { $0 + 0.05 }))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
        ])

        XCTAssertEqual(recognizer.cancel(), [.switcherCancelled])
        XCTAssertTrue(recognizer.handle(lift(0.20)).isEmpty)
    }

    // MARK: - 10. 连续 progress

    func testSwitcherProgressIsContinuousAndClearedAfterLift() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        var progressValues: [Double] = []

        let samples: [(Double, Float)] = [
            (0.00, 0.0),
            (0.02, 0.0),
            (0.04, 0.0),
            (0.06, -0.05),
            (0.08, -0.10),
            (0.10, -0.14),
            (0.14, -0.22),
            (0.20, -0.35),
            (0.26, -0.45),
        ]

        for (time, dx) in samples {
            _ = recognizer.handle(frame(time, xs: base.map { $0 + dx }))
            if let progress = recognizer.switcherProgress(deviceID: deviceID) {
                progressValues.append(progress)
            }
        }

        XCTAssertGreaterThanOrEqual(progressValues.count, 3)
        for value in progressValues {
            XCTAssertLessThanOrEqual(value, 0.0001, "左滑 progress 应为负或 0")
        }
        for (previous, next) in zip(progressValues, progressValues.dropFirst()) {
            XCTAssertLessThan(next, previous, "左滑 progress 必须单调变小")
        }
        XCTAssertLessThan(
            progressValues.last ?? 0,
            -5.0,
            "越过卡片边界后继续滑，progress 仍需继续变化"
        )

        _ = recognizer.handle(lift(0.60))
        XCTAssertNil(recognizer.switcherProgress(deviceID: deviceID), "抬起后 progress 必须为 nil")
    }

    // MARK: - 11. 部分抬指宽限

    func testPartialReleaseWaitsAndCommitsOnLift() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        var events: [GestureEvent] = []

        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.10)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        // 一帧掉成 3 指，等待恢复；不因时间/手指数不足提交。
        events += recognizer.handle(frame(0.10, xs: Array(base.prefix(3)).map { $0 + 0.12 }))
        events += recognizer.handle(frame(0.12, xs: base.map { $0 + 0.14 }))
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherCommitted(steps: 1, quickFlick: false),
        ])
    }

    func testPartialReleaseDoesNotCommitUntilAllLift() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        var events: [GestureEvent] = []

        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.14)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        for time in [0.10, 0.20, 0.30, 0.35] {
            events += recognizer.handle(frame(time, xs: Array(base.prefix(3)).map { $0 + 0.14 }))
        }

        XCTAssertFalse(
            events.contains { if case .switcherCommitted = $0 { return true }; return false },
            "3 指仍按着时不能提交：\(events)"
        )

        events += recognizer.handle(lift(0.40))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits, [.switcherCommitted(steps: 1, quickFlick: false)])
    }

    // MARK: - 12. 打开后不再因 pinch / 多余 contact 取消

    func testPinchAfterSwitcherOpenedDoesNotCancel() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        var events: [GestureEvent] = []

        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.10)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(frame(0.10, xs: fourFingers(spread: 0.13)))
        events += recognizer.handle(frame(0.12, xs: fourFingers(spread: 0.13)))
        events += recognizer.handle(lift(0.30))

        XCTAssertFalse(events.contains(.switcherCancelled))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits.count, 1, "打开后 spread 变化不能取消会话：\(events)")
    }

    func testMovingExtraContactAfterSwitcherOpenedDoesNotCancel() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        var events: [GestureEvent] = []

        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.10)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(frame(0.10, xs: base.map { $0 + 0.12 } + [0.50]))
        events += recognizer.handle(frame(0.12, xs: base.map { $0 + 0.15 } + [0.65]))
        events += recognizer.handle(lift(0.35))

        XCTAssertFalse(events.contains(.switcherCancelled))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits.count, 1, "打开后多余 contact 只能被 palm filter 忽略：\(events)")
    }

    // MARK: - 13. 第 4 指晚到 / progress 重锚

    func testSwitcherProgressStartsAtZeroOnOpen() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        _ = recognizer.handle(frame(0.0, xs: base))
        _ = recognizer.handle(frame(0.02, xs: base))
        _ = recognizer.handle(frame(0.04, xs: base))
        let events = recognizer.handle(frame(0.06, xs: base.map { $0 + 0.05 }))

        XCTAssertTrue(events.contains(.switcherOpened(axis: .horizontal)))
        XCTAssertEqual(recognizer.switcherProgress(deviceID: deviceID) ?? -1, 0, accuracy: 0.0001)
    }

    // MARK: - 13. 第 4 指晚到
    //
    // v2 的候选会话要求当前手指数本身有绑定，所以这里配一条 3 指绑定让候选先开始；
    // 再把 settle/滑动阈值调高，使 3 指阶段只停留在 candidate，等第 4 指到齐后
    // 由 beginSession 使用观察到的最大手指数 4 打开 switcher。

    func testThreeFingerMovementThenFourthArrivesStillOpens() {
        let decoy = GestureBinding(
            id: "three-finger-decoy",
            fingers: 3,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "ctrl+tab")
        )
        let rules = GestureRules(
            trackpad: TrackpadConfig(thresholds: TrackpadThresholds(swipeMillimeters: 10)),
            settleSeconds: 0.5
        )
        let recognizer = GestureRecognizer(
            bindings: [switcherBinding(axis: .horizontal), decoy],
            rules: rules
        )
        let base = fourFingers()
        let firstThree = Array(base.prefix(3))
        var events: [GestureEvent] = []

        events += recognizer.handle(frame(0.0, xs: firstThree))
        events += recognizer.handle(frame(0.02, xs: firstThree))
        events += recognizer.handle(frame(0.04, xs: firstThree))
        events += recognizer.handle(frame(0.06, xs: firstThree.map { $0 - 0.05 }))
        XCTAssertTrue(events.isEmpty, "3 指阶段应留在 candidate：\(events)")

        events += recognizer.handle(frame(0.08, xs: base.map { $0 - 0.10 }))
        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
        ])
        XCTAssertEqual(recognizer.switcherProgress(deviceID: deviceID) ?? -1, 0, accuracy: 0.0001)
    }

    // MARK: - 13b. begin→open 掉指 / 打开后重按换 ID

    func testRepressWithNewIDBetweenBeginAndOpenStillSlides() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        var events: [GestureEvent] = []

        // 4 指 settle 完成 beginSession，此时 switcher 还没打开。
        for time in [0.0, 0.02, 0.04] {
            events += recognizer.handle(frame(time, contacts: [
                (0, 0.45), (1, 0.47), (2, 0.53), (3, 0.55),
            ]))
        }

        // 抬起第 4 指，再换新 ID 4 重按回 4 指，并开始滑开 switcher。
        events += recognizer.handle(frame(0.06, contacts: [(0, 0.45), (1, 0.47), (2, 0.53)]))
        events += recognizer.handle(frame(0.08, contacts: [
            (0, 0.51), (1, 0.53), (2, 0.59), (4, 0.61),
        ]))
        XCTAssertTrue(events.contains(.switcherOpened(axis: .horizontal)), "\(events)")

        events += recognizer.handle(frame(0.10, contacts: [
            (0, 0.55), (1, 0.57), (2, 0.63), (4, 0.65),
        ]))
        events += recognizer.handle(frame(0.12, contacts: [
            (0, 0.65), (1, 0.67), (2, 0.73), (4, 0.75),
        ]))
        let progress = recognizer.switcherProgress(deviceID: deviceID)
        XCTAssertGreaterThan(progress ?? 0, 0.5, "换新 ID 后 progress 不能冻在 0：\(String(describing: progress))")

        events += recognizer.handle(lift(0.35))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        guard case let .switcherCommitted(steps, _)? = commits.last else {
            return XCTFail("应提交一次：\(events)")
        }
        XCTAssertNotEqual(steps, 0, "换新 ID 后提交的 steps 不能为 0：\(events)")
    }

    func testReplacingTrackedIDAfterOpenKeepsProgressContinuous() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base: [(Int32, Float)] = [(0, 0.45), (1, 0.47), (2, 0.53), (3, 0.55)]
        var events: [GestureEvent] = []

        for time in [0.0, 0.02, 0.04] {
            events += recognizer.handle(frame(time, contacts: base))
        }
        for (time, dx) in [(0.06, Float(0.05)), (0.08, Float(0.10)), (0.10, Float(0.16))] {
            events += recognizer.handle(frame(time, contacts: base.map { ($0.0, $0.1 + dx) }))
        }
        let progressBeforeRebind = recognizer.switcherProgress(deviceID: deviceID) ?? 0
        XCTAssertGreaterThan(progressBeforeRebind, 0, "打开后滑动应已有 progress")

        // 旧 ID 3 被抬起，由新 ID 5 顶替，仍是 4 指。
        events += recognizer.handle(frame(0.12, contacts: [
            (0, 0.61), (1, 0.63), (2, 0.69), (5, 0.71),
        ]))
        let progressAfterRebind = recognizer.switcherProgress(deviceID: deviceID) ?? -1
        XCTAssertEqual(
            progressAfterRebind,
            progressBeforeRebind,
            accuracy: 0.0001,
            "重绑不能让 progress 跳变"
        )

        events += recognizer.handle(frame(0.14, contacts: [
            (0, 0.71), (1, 0.73), (2, 0.79), (5, 0.81),
        ]))
        let progressAfterSlide = recognizer.switcherProgress(deviceID: deviceID) ?? -1
        XCTAssertGreaterThan(progressAfterSlide, progressBeforeRebind, "重绑后必须能继续滑动")

        events += recognizer.handle(lift(0.35))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits, [.switcherCommitted(steps: 3, quickFlick: false)])
    }

    // MARK: - 14. 无末帧时 forceFinish

    func testForceFinishWhileTouchingCancelsAndSecondCallIsNoOp() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05)] {
            _ = recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }

        XCTAssertEqual(recognizer.forceFinish(), [.switcherCancelled])
        XCTAssertNil(recognizer.switcherProgress(deviceID: deviceID))
        XCTAssertTrue(recognizer.forceFinish().isEmpty, "第二次 forceFinish 必须为空")
        XCTAssertTrue(recognizer.handle(lift(0.40)).isEmpty)
        XCTAssertTrue(recognizer.forceFinish().isEmpty)
    }

    func testEmptyFrameCommitsOnceAndForceFinishIsNoOp() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        var events: [GestureEvent] = []
        for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05)] {
            events += recognizer.handle(frame(time, xs: base.map { $0 + Float(dx) }))
        }
        events += recognizer.handle(lift(0.40))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits, [.switcherCommitted(steps: 0, quickFlick: false)])
        XCTAssertTrue(recognizer.forceFinish().isEmpty)
    }

    // MARK: - 15. 静止手指 / palm 过滤

    func testStationaryFourthFingerStillOpensAndCommitsOnLift() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()
        var xs = base
        var events: [GestureEvent] = []

        events += recognizer.handle(frame(0.0, xs: xs))
        events += recognizer.handle(frame(0.02, xs: xs))
        events += recognizer.handle(frame(0.04, xs: xs))

        for (time, dx) in [(0.06, Float(0.10)), (0.08, Float(0.15)), (0.10, Float(0.20))] {
            var moved = base
            for index in 0..<3 {
                moved[index] += dx
            }
            xs = moved
            events += recognizer.handle(frame(time, xs: xs))
        }

        XCTAssertTrue(
            events.contains(.switcherOpened(axis: .horizontal)),
            "1 根手指不动时仍应打开：\(events)"
        )
        XCTAssertFalse(
            events.contains { if case .switcherCommitted = $0 { return true }; return false },
            "抬指前不能提前 commit：\(events)"
        )

        events += recognizer.handle(lift(0.35))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits.count, 1, "最后空帧才 commit：\(events)")
    }

    func testFiveFingersWithStationaryPalmStillOpensAndCommits() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers() + [0.92]
        var events: [GestureEvent] = []

        func fiveFrame(_ time: Double, dx: Float) -> TouchFrame {
            let xs = base.enumerated().map { index, x in
                index < 4 ? x + dx : x
            }
            return frame(time, xs: xs)
        }

        for (time, dx) in [(0.0, Float(0.0)), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.14)] {
            events += recognizer.handle(fiveFrame(time, dx: dx))
        }
        events += recognizer.handle(lift(0.35))

        XCTAssertEqual(events, [
            .switcherOpened(axis: .horizontal),
            .switcherMoved(steps: 0),
            .switcherMoved(steps: 1),
            .switcherCommitted(steps: 1, quickFlick: false),
        ])
    }

    func testFiveContactsStationaryFingerAndStationaryPalmDoNotCommitEarly() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers() + [0.92]
        var events: [GestureEvent] = []

        func mixedFrame(_ time: Double, dx: Float) -> TouchFrame {
            let xs = base.enumerated().map { index, x in
                index < 3 ? x + dx : x
            }
            return frame(time, xs: xs)
        }

        for (time, dx) in [(0.0, Float(0.0)), (0.02, 0.0), (0.04, 0.0), (0.06, 0.05), (0.08, 0.14)] {
            events += recognizer.handle(mixedFrame(time, dx: dx))
        }

        XCTAssertTrue(events.contains(.switcherOpened(axis: .horizontal)))
        XCTAssertFalse(
            events.contains { if case .switcherCommitted = $0 { return true }; return false },
            "静止手指 + 静止 palm 不能提前 commit：\(events)"
        )

        events += recognizer.handle(lift(0.35))
        let commits = events.filter {
            if case .switcherCommitted = $0 { return true }
            return false
        }
        XCTAssertEqual(commits, [.switcherCommitted(steps: 0, quickFlick: false)])
    }

    // MARK: - 16. v2 新增：区域 / 连击 / 压力

    func testDefaultRulesDoNotRecognizeOneFingerTap() {
        let binding = regionTapBinding(id: "corner-tap")
        let recognizer = GestureRecognizer(bindings: [binding]) // 默认 minimumFingers = 3

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.8], ys: [0.8]))
        events += recognizer.handle(frame(0.04, xs: [0.8], ys: [0.8]))
        events += recognizer.handle(lift(0.10))

        XCTAssertTrue(events.isEmpty, "默认 rules 不识别 1 指手势：\(events)")
    }

    func testOneFingerRegionTapMatchesRegionBinding() {
        let binding = regionTapBinding(id: "corner-tap")
        let recognizer = GestureRecognizer(
            bindings: [binding],
            rules: GestureRules(minimumFingers: 1, enableOneFinger: true)
        )

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.8], ys: [0.8]))
        events += recognizer.handle(frame(0.04, xs: [0.8], ys: [0.8]))
        events += recognizer.handle(lift(0.10))

        XCTAssertEqual(events, [.recognized(bindingID: "corner-tap")])
    }

    func testRegionSpecificityPrefersTopRightOverAny() {
        let anyRegion = GestureBinding(
            id: "any-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space")
        )
        let corner = regionTapBinding(id: "corner-tap")
        let recognizer = GestureRecognizer(
            bindings: [anyRegion, corner],
            rules: GestureRules(minimumFingers: 1, enableOneFinger: true)
        )

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.8], ys: [0.8]))
        events += recognizer.handle(frame(0.04, xs: [0.8], ys: [0.8]))
        events += recognizer.handle(lift(0.10))

        XCTAssertEqual(
            events,
            [.recognized(bindingID: "corner-tap")],
            "同条件时区域更具体的绑定应优先"
        )
    }

    func testDoubleTapPendsThenFlushEmitsDoubleTap() {
        let single = GestureBinding(
            id: "single-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space")
        )
        let double = GestureBinding(
            id: "double-tap",
            fingers: 1,
            pattern: .tap(count: 2),
            action: .shortcut(keys: "cmd+shift+space")
        )
        let recognizer = GestureRecognizer(
            bindings: [single, double],
            rules: GestureRules(minimumFingers: 1, enableOneFinger: true)
        )

        var events: [GestureEvent] = []
        for (down, up) in [(0.0, 0.10), (0.20, 0.30)] {
            events += recognizer.handle(frame(down, xs: [0.5], ys: [0.5]))
            events += recognizer.handle(frame(down + 0.04, xs: [0.5], ys: [0.5]))
            events += recognizer.handle(lift(up))
        }

        XCTAssertEqual(events, [.recognized(bindingID: "double-tap")], "没有更长绑定时，完整双次应立即完成")
        XCTAssertFalse(recognizer.hasPendingTap)
        XCTAssertEqual(recognizer.flushPendingTaps(), [])
        XCTAssertFalse(recognizer.hasPendingTap)
        XCTAssertTrue(recognizer.flushPendingTaps().isEmpty, "flush 只能交付一次")
    }

    func testHardPressTapMatchesHardBinding() {
        let hard = GestureBinding(
            id: "hard-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space"),
            press: .hard
        )
        let recognizer = GestureRecognizer(
            bindings: [hard],
            rules: GestureRules(minimumFingers: 1, enableOneFinger: true)
        )

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.5], ys: [0.5], pressure: 90))
        events += recognizer.handle(frame(0.04, xs: [0.5], ys: [0.5], pressure: 90))
        events += recognizer.handle(lift(0.10))

        XCTAssertEqual(events, [.recognized(bindingID: "hard-tap")])
    }

    func testLightPressDoesNotMatchHardBinding() {
        let hard = GestureBinding(
            id: "hard-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space"),
            press: .hard
        )
        let recognizer = GestureRecognizer(
            bindings: [hard],
            rules: GestureRules(minimumFingers: 1, enableOneFinger: true)
        )

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.5], ys: [0.5], pressure: 40))
        events += recognizer.handle(frame(0.04, xs: [0.5], ys: [0.5], pressure: 40))
        events += recognizer.handle(lift(0.10))

        XCTAssertTrue(events.isEmpty, "轻压不能匹配 press: .hard：\(events)")
    }

    // MARK: - 17. v2 新增：drag / pinch







    // MARK: - 18. v2 新增：rules / liveSnapshot

    func testRulesFromConfigFollowEngineSwitcherAndThresholds() {
        var config = SoulTouchConfig.example
        config.engine.enableOneFinger = true
        config.switcher.stepMillimeters = 15

        let rules = GestureRules(config: config)

        XCTAssertEqual(rules.minimumFingers, 1)
        XCTAssertEqual(rules.stepMillimeters, 15)
        XCTAssertEqual(rules.trackpadWidthMillimeters, config.trackpad.sizeMillimeters.width)
        XCTAssertEqual(rules.pressureStage(90), 2)
        XCTAssertEqual(rules.pressureStage(50), 1)
        XCTAssertEqual(rules.pressureStage(10), 0)
    }

    func testLiveSnapshotDescribesRunningSession() {
        let recognizer = GestureRecognizer(bindings: [switcherBinding(axis: .horizontal)])
        let base = fourFingers()

        _ = recognizer.handle(frame(0.0, xs: base))
        _ = recognizer.handle(frame(0.04, xs: base))

        let snapshot = recognizer.liveSnapshot(deviceID: deviceID)
        XCTAssertEqual(snapshot?.fingers, 4)
        XCTAssertEqual(snapshot?.region, "center")
        XCTAssertEqual(snapshot?.press, .any)
        XCTAssertEqual(snapshot?.elapsedMilliseconds, 40)
        XCTAssertEqual(snapshot?.consumed, false)
        XCTAssertEqual(snapshot?.candidates, ["window-switcher"])
        XCTAssertNil(snapshot?.lastEvent)

        _ = recognizer.handle(lift(0.20))
        XCTAssertNil(recognizer.liveSnapshot(deviceID: deviceID))
    }

    // MARK: - Helpers

    private func switcherBinding(
        id: String = "window-switcher",
        fingers: Int = 4,
        axis: GestureAxis
    ) -> GestureBinding {
        GestureBinding(
            id: id,
            fingers: fingers,
            pattern: .swipe(axis: axis, direction: nil),
            action: .switcher
        )
    }

    private func regionTapBinding(id: String) -> GestureBinding {
        GestureBinding(
            id: id,
            fingers: 1,
            pattern: .tap(count: 1),
            action: .shortcut(keys: "cmd+space"),
            region: "top-right"
        )
    }

    func testTwoFingerTapRequiresEnableTwoFinger() {
        let one = GestureBinding(
            id: "one-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop"),
            region: "any"
        )
        let two = GestureBinding(
            id: "two-tap",
            fingers: 2,
            pattern: .tap(count: 1),
            action: .system(name: "missionControl"),
            region: "any"
        )

        let disabledRules = GestureRules(
            minimumFingers: 1,
            enableOneFinger: true,
            enableTwoFinger: false
        )
        let disabled = GestureRecognizer(bindings: [one, two], rules: disabledRules)
        var disabledEvents: [GestureEvent] = []
        disabledEvents += disabled.handle(frame(0.0, xs: [0.42, 0.58]))
        disabledEvents += disabled.handle(frame(0.05, xs: [0.42, 0.58]))
        disabledEvents += disabled.handle(lift(0.12))
        XCTAssertEqual(disabledEvents, [], "enableTwoFinger=false 时 2 指不能触发，也不能回退到 1 指")

        let enabledRules = GestureRules(
            minimumFingers: 1,
            enableOneFinger: true,
            enableTwoFinger: true
        )
        let enabled = GestureRecognizer(bindings: [one, two], rules: enabledRules)
        var enabledEvents: [GestureEvent] = []
        enabledEvents += enabled.handle(frame(0.0, xs: [0.42, 0.58]))
        enabledEvents += enabled.handle(frame(0.05, xs: [0.42, 0.58]))
        enabledEvents += enabled.handle(lift(0.12))
        XCTAssertEqual(enabledEvents, [.recognized(bindingID: "two-tap")])
    }

    func testPalmTravelRatioIsConfigurable() {
        let binding = GestureBinding(
            id: "switcher",
            fingers: 4,
            pattern: .swipe(axis: .horizontal, direction: nil),
            action: .switcher
        )
        let base: [Float] = [0.35, 0.45, 0.55, 0.65]

        func run(ratio: Double) -> [GestureEvent] {
            var rules = GestureRules()
            rules.trackpad.thresholds.palmTravelRatio = ratio
            let recognizer = GestureRecognizer(bindings: [binding], rules: rules)
            var events: [GestureEvent] = []
            // 四指移动约 20mm，第五根（手掌）移动约 6mm ≈ 0.3 倍。
            for (time, dx) in [(0.0, 0.0), (0.02, 0.0), (0.04, 0.02), (0.06, 0.08), (0.08, 0.12)] {
                let xs = base.map { $0 + Float(dx) }
                let palm = Float(0.2 + dx * 0.3)
                events += recognizer.handle(frame(time, xs: xs + [palm]))
            }
            events += recognizer.handle(lift(0.2))
            return events
        }

        let lenient = run(ratio: 0.5)
        XCTAssertTrue(lenient.contains(.switcherOpened(axis: .horizontal)), "手掌位移低于阈值时不应拒绝会话")
        let strict = run(ratio: 0.15)
        XCTAssertEqual(strict, [], "手掌位移超过 palmTravelRatio 时应拒绝会话")
    }

    func testPendingTapFromDifferentBaseIsFlushedFirst() {
        let oneSingle = GestureBinding(
            id: "one-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop")
        )
        let oneDouble = GestureBinding(
            id: "one-double",
            fingers: 1,
            pattern: .tap(count: 2),
            action: .system(name: "playPause")
        )
        let twoTap = GestureBinding(
            id: "two-tap",
            fingers: 2,
            pattern: .tap(count: 1),
            action: .system(name: "missionControl")
        )
        let rules = GestureRules(
            minimumFingers: 1,
            enableOneFinger: true,
            enableTwoFinger: true
        )
        let recognizer = GestureRecognizer(bindings: [oneSingle, oneDouble, twoTap], rules: rules)

        var events: [GestureEvent] = []
        events += recognizer.handle(frame(0.0, xs: [0.5]))
        events += recognizer.handle(frame(0.04, xs: [0.5]))
        events += recognizer.handle(lift(0.08))
        XCTAssertTrue(events.isEmpty, "有双击绑定时单击要等连击窗口")
        XCTAssertTrue(recognizer.hasPendingTap)

        events += recognizer.handle(frame(0.20, xs: [0.42, 0.58]))
        events += recognizer.handle(frame(0.24, xs: [0.42, 0.58]))
        events += recognizer.handle(lift(0.30))
        XCTAssertEqual(events, [
            .recognized(bindingID: "one-tap"),
            .recognized(bindingID: "two-tap"),
        ], "换手指数时应先交掉上一条等待中的轻点，再执行新手势")
    }

    func testSecondFingerArrivingLateStillHonorsEnableTwoFinger() {
        let one = GestureBinding(
            id: "one-tap",
            fingers: 1,
            pattern: .tap(count: 1),
            action: .system(name: "showDesktop")
        )
        let two = GestureBinding(
            id: "two-tap",
            fingers: 2,
            pattern: .tap(count: 1),
            action: .system(name: "missionControl")
        )

        func run(enableTwoFinger: Bool) -> [GestureEvent] {
            let rules = GestureRules(
                minimumFingers: 1,
                enableOneFinger: true,
                enableTwoFinger: enableTwoFinger
            )
            let recognizer = GestureRecognizer(bindings: [one, two], rules: rules)
            var events: [GestureEvent] = []
            events += recognizer.handle(frame(0.0, xs: [0.5]))
            events += recognizer.handle(frame(0.02, xs: [0.49, 0.51]))
            events += recognizer.handle(frame(0.06, xs: [0.49, 0.51]))
            events += recognizer.handle(lift(0.12))
            return events
        }

        XCTAssertEqual(run(enableTwoFinger: false), [], "第 2 指晚到也不能绕过 enableTwoFinger=false")
        XCTAssertEqual(run(enableTwoFinger: true), [.recognized(bindingID: "two-tap")])
    }

    func testThirdTapFlushesMatchedDoubleBeforeRestarting() {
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
            action: .system(name: "missionControl")
        )
        let rules = GestureRules(minimumFingers: 1, enableOneFinger: true)
        let recognizer = GestureRecognizer(bindings: [single, double], rules: rules)

        func tap(_ down: Double, _ mid: Double, _ up: Double, into events: inout [GestureEvent]) {
            events += recognizer.handle(frame(down, xs: [0.5]))
            events += recognizer.handle(frame(mid, xs: [0.5]))
            events += recognizer.handle(lift(up))
        }

        var events: [GestureEvent] = []
        tap(0.0, 0.04, 0.08, into: &events)
        tap(0.16, 0.20, 0.24, into: &events)
        XCTAssertEqual(events, [.recognized(bindingID: "double")])
        tap(0.30, 0.34, 0.38, into: &events)
        XCTAssertEqual(events, [.recognized(bindingID: "double")], "第 3 次轻点不能把已匹配的双击吞掉")
        XCTAssertEqual(recognizer.flushPendingTaps(), [.recognized(bindingID: "single")])
    }

    private func frame(
        _ timestamp: Double,
        xs: [Float],
        ys: [Float]? = nil,
        states: [Int32]? = nil,
        pressure: Float = 0
    ) -> TouchFrame {
        let contacts = xs.enumerated().map { index, x in
            TouchContact(
                id: Int32(index),
                state: states?[index] ?? 4,
                x: x,
                y: ys?[index] ?? (0.5 + Float(index) * 0.01),
                pressure: pressure
            )
        }
        return TouchFrame(
            deviceID: deviceID,
            timestamp: timestamp,
            number: Int32(contacts.count),
            contacts: contacts
        )
    }

    private func frame(
        _ timestamp: Double,
        contacts: [(id: Int32, x: Float)]
    ) -> TouchFrame {
        let mapped = contacts.enumerated().map { index, entry in
            TouchContact(
                id: entry.id,
                state: 4,
                x: entry.x,
                y: 0.5 + Float(index) * 0.01
            )
        }
        return TouchFrame(
            deviceID: deviceID,
            timestamp: timestamp,
            number: Int32(mapped.count),
            contacts: mapped
        )
    }

    private func lift(_ timestamp: Double) -> TouchFrame {
        TouchFrame(deviceID: deviceID, timestamp: timestamp, number: 0, contacts: [])
    }

    private func fourFingers(center: Float = 0.5, spread: Float = 0.10) -> [Float] {
        [
            center - spread / 2,
            center - spread / 6,
            center + spread / 6,
            center + spread / 2,
        ]
    }
}