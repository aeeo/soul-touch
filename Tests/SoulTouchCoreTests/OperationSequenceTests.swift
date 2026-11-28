import XCTest
import SoulTouchCore

final class OperationSequenceTests: XCTestCase {
    private func binding(_ id: String, _ operations: [GestureOperation], region: String = "any") -> GestureBinding {
        var b = GestureBinding(id: id, fingers: 1, pattern: .tap(count: 1), action: .system(name: "copy"))
        b.trigger = GestureTrigger(fingers: 1, region: region, operations: operations)
        return b
    }
    private func recognizer(_ bindings: [GestureBinding]) -> GestureRecognizer {
        GestureRecognizer(bindings: bindings, rules: GestureRules(minimumFingers: 1, enableOneFinger: true))
    }
    private func frame(_ t: Double, x: Float = 0.5, y: Float = 0.5, pressure: Float = 0) -> TouchFrame {
        TouchFrame(deviceID: 1, timestamp: t, number: 1, contacts: [TouchContact(id: 1, state: 4, x: x, y: y, pressure: pressure)])
    }
    private func lift(_ t: Double) -> TouchFrame { TouchFrame(deviceID: 1, timestamp: t, number: 1, contacts: []) }
    @discardableResult private func tap(_ r: GestureRecognizer, at t: Double, pressure: Float = 0) -> [GestureEvent] {
        r.handle(frame(t, pressure: pressure)) + r.handle(frame(t + 0.04, pressure: pressure)) + r.handle(lift(t + 0.08))
    }
    func testTouchThenSwipeWithoutLiftIsOneOperationAndWaitsForRelease() {
        let r = recognizer([binding("tap", [.init()]), binding("swipe", [.init(swipe: true, directions: [.right])])])
        XCTAssertEqual(r.handle(frame(0)), [])
        XCTAssertEqual(r.handle(frame(0.05)), [])
        XCTAssertEqual(r.handle(frame(0.1, x: 0.6)), [])
        XCTAssertEqual(r.handle(lift(0.15)), [.recognized(bindingID: "swipe")])
    }
    func testDifferentPrefixAndLastForceAreRecognizedAsOneSequence() {
        let r = recognizer([binding("mixed", [.init(press: .light), .init(systemPress: .hard)])])
        XCTAssertEqual(tap(r, at: 0), [])
        XCTAssertTrue(r.hasPendingTap)
        XCTAssertEqual(r.handle(frame(0.15)), [])
        XCTAssertEqual(r.handle(frame(0.19)), [])
        XCTAssertEqual(r.updateSystemPress(deviceID: 1, stage: 1, timestamp: 0.2), [])
        XCTAssertEqual(r.updateSystemPress(deviceID: 1, stage: 2, timestamp: 0.21), [])
        XCTAssertEqual(r.updateSystemPress(deviceID: 1, stage: 0, timestamp: 0.22), [])
        XCTAssertEqual(r.handle(lift(0.24)), [.recognized(bindingID: "mixed")])
    }
    func testLongAndLongSwipeAreResolvedOnlyOnLift() {
        for moving in [false, true] {
            let r = recognizer([binding("long", [.init(long: true)]), binding("longSwipe", [.init(long: true, swipe: true, directions: [.right])])])
            XCTAssertEqual(r.handle(frame(0)), [])
            XCTAssertEqual(r.handle(frame(0.05)), [])
            XCTAssertEqual(r.handle(frame(0.6)), [])
            if moving { XCTAssertEqual(r.handle(frame(0.7, x: 0.6)), []) }
            XCTAssertEqual(r.handle(lift(0.8)), [.recognized(bindingID: moving ? "longSwipe" : "long")])
        }
    }
    func testMovingBeforeHoldingDoesNotQualifyAsLongThenSwipe() {
        let r = recognizer([binding("longSwipe", [.init(long: true, swipe: true, directions: [.right])])])
        _ = r.handle(frame(0)); _ = r.handle(frame(0.05, x: 0.6)); _ = r.handle(frame(0.8, x: 0.6))
        XCTAssertEqual(r.handle(lift(0.9)), [])
    }
    func testSystemLongClockStartsAtRequiredStageAndHeavyDoesNotEmitLight() {
        for longEnough in [false, true] {
            let r = recognizer([binding("heavy", [.init(systemPress: .hard, long: true)]), binding("light", [.init(systemPress: .light, long: true)])])
            _ = r.handle(frame(0)); _ = r.handle(frame(0.05)); _ = r.handle(frame(0.7))
            _ = r.updateSystemPress(deviceID: 1, stage: 1, timestamp: 0.71)
            _ = r.updateSystemPress(deviceID: 1, stage: 2, timestamp: 0.72)
            _ = r.handle(frame(longEnough ? 1.3 : 0.75))
            XCTAssertEqual(r.handle(lift(longEnough ? 1.4 : 0.8)), longEnough ? [.recognized(bindingID: "heavy")] : [])
        }
    }
    func testEightDirectionsAndLockSurviveReversal() {
        for direction in SwipeDirection.compass {
            let angle = Double(SwipeDirection.compass.firstIndex(of: direction)!) * -Double.pi / 4 + Double.pi
            XCTAssertEqual(SwipeDirection.from(dx: cos(angle), dy: sin(angle)), direction)
            let r = recognizer([binding("direction", [.init(swipe: true, directions: [direction])])])
            _ = r.handle(frame(0)); _ = r.handle(frame(0.05))
            _ = r.handle(frame(0.1, x: 0.5 + Float(cos(angle)) * 0.1, y: 0.5 + Float(sin(angle)) * 0.16))
            _ = r.handle(frame(0.15, x: 0.5 - Float(cos(angle)) * 0.1, y: 0.5 - Float(sin(angle)) * 0.16))
            XCTAssertEqual(r.handle(lift(0.2)), [.recognized(bindingID: "direction")], direction.rawValue)
        }
        XCTAssertEqual(SwipeDirection.from(dx: cos(Double.pi / 8 - 0.001), dy: sin(Double.pi / 8 - 0.001)), .right)
        XCTAssertEqual(SwipeDirection.from(dx: cos(Double.pi / 8 + 0.001), dy: sin(Double.pi / 8 + 0.001)), .upRight)
    }
    func testTripleWinsAndLongContinuationPausesTimeout() {
        let t = GestureOperation()
        let r = recognizer([binding("single", [t]), binding("triple", [t, t, .init(long: true)])])
        XCTAssertEqual(tap(r, at: 0), [])
        XCTAssertEqual(tap(r, at: 0.15), [])
        _ = r.handle(frame(0.3)); _ = r.handle(frame(0.34))
        XCTAssertFalse(r.hasPendingTap)
        XCTAssertEqual(r.flushPendingTaps(), [])
        _ = r.handle(frame(0.9))
        XCTAssertEqual(r.handle(lift(1.0)), [.recognized(bindingID: "triple")])
    }
    func testTimeoutAndFailedContinuationReturnCompletedPrefixExactlyOnce() {
        let t = GestureOperation()
        let r = recognizer([binding("single", [t]), binding("double", [t, .init(press: .hard)])])
        XCTAssertEqual(tap(r, at: 0), [])
        XCTAssertEqual(r.flushPendingTaps(), [.recognized(bindingID: "single")])
        XCTAssertEqual(r.flushPendingTaps(), [])
        XCTAssertEqual(tap(r, at: 1), [])
        XCTAssertEqual(tap(r, at: 1.15), [.recognized(bindingID: "single")])
        XCTAssertEqual(r.flushPendingTaps(), [.recognized(bindingID: "single")])
    }
    func testLostFrameOnOneDeviceDoesNotCancelAnotherDevicesPendingSequence() {
        let t = GestureOperation()
        let r = recognizer([binding("single", [t]), binding("double", [t,t])])
        _ = tap(r, at: 0)
        var down = frame(0.1); down.deviceID = 2
        var up = lift(0.18); up.deviceID = 2
        _ = r.handle(down); _ = r.handle(up)
        _ = r.handle(frame(0.2)); _ = r.handle(frame(0.24))
        XCTAssertEqual(r.forceFinish(deviceID: 1), [])
        XCTAssertEqual(r.flushPendingTaps(), [.recognized(bindingID: "single")])
        XCTAssertFalse(r.hasPendingTap)
    }

    func testOrdinaryRegionAndDirectionOverridesPreventGlobalSwitcherPreview() throws {
        for localRegion in ["center", "any"] {
            var switcher = binding("switcher", [.init(swipe: true, directions: [.left, .right])])
            switcher.action = .switcher
            let local = binding("local", [.init(swipe: true, directions: [.right])], region: localRegion)
            var config = SoulTouchConfig.example; config.gestures = [switcher, local]
            XCTAssertNoThrow(try ConfigValidator.validate(config))
            let r = recognizer(config.gestures)
            XCTAssertEqual(r.handle(frame(0)), [])
            XCTAssertEqual(r.handle(frame(0.05)), [])
            XCTAssertEqual(r.handle(frame(0.1, x: 0.6)), [])
            XCTAssertEqual(r.handle(lift(0.2)), [.recognized(bindingID: "local")])
        }
    }
    func testLatePressureOverrideCancelsPreviewInsteadOfCommittingWindow() {
        var switcher = binding("switcher", [.init(swipe: true, directions: [.left, .right])])
        switcher.action = .switcher
        let local = binding("local", [.init(systemPress: .hard, swipe: true, directions: [.right])])
        let r = recognizer([switcher, local])
        _ = r.handle(frame(0)); _ = r.handle(frame(0.05))
        XCTAssertEqual(r.handle(frame(0.1, x: 0.6)), [.switcherOpened(axis: .horizontal), .switcherMoved(steps: 0)])
        _ = r.updateSystemPress(deviceID: 1, stage: 2, timestamp: 0.15)
        XCTAssertEqual(r.handle(lift(0.2)), [.switcherCancelled, .recognized(bindingID: "local")])
    }
    func testShortAndLongTimingIntervalsCannotOverlap() throws {
        var config = SoulTouchConfig.example
        for (short, long) in [(600,250), (300,300)] {
            config.trackpad.thresholds.tapMaxMs=short; config.trackpad.thresholds.holdMs=long
            XCTAssertThrowsError(try ConfigValidator.validate(config))
        }
        config.trackpad.thresholds.tapMaxMs=300; config.trackpad.thresholds.holdMs=301
        config.gestures=[binding("short", [.init()]), binding("long", [.init(long: true)])]
        XCTAssertNoThrow(try ConfigValidator.validate(config))
        for (duration, expected) in [(0.3,"short"), (0.302,"long")] {
            let r=GestureRecognizer(bindings: config.gestures, rules: GestureRules(trackpad: config.trackpad, minimumFingers: 1, enableOneFinger: true))
            _=r.handle(frame(0)); _=r.handle(frame(0.04))
            XCTAssertEqual(r.handle(lift(duration)), [.recognized(bindingID: expected)])
        }
    }

    func testCancelAndLostFrameCannotCompletePendingSequence() {
        let t = GestureOperation()
        let r = recognizer([binding("single", [t]), binding("double", [t,t])])
        _ = tap(r, at: 0); _ = r.cancel()
        XCTAssertEqual(r.flushPendingTaps(), [])
        _ = tap(r, at: 1); _ = r.handle(frame(1.15)); _ = r.handle(frame(1.2))
        XCTAssertEqual(r.forceFinish(), [])
        XCTAssertEqual(r.flushPendingTaps(), [])
        XCTAssertEqual(r.handle(lift(1.4)), [])
    }
}
