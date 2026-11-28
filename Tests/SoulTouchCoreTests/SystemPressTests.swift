import XCTest
@testable import SoulTouchCore

final class SystemPressTests: XCTestCase {
    private func binding() -> GestureBinding {
        GestureBinding(id: "native", trigger: GestureTrigger(fingers: 4, press: .light, systemPress: .hard, pattern: .tap(count: 1)), action: .system(name: "missionControl"))
    }
    func testTouchAndSystemStagesAreIndependent() {
        let b = binding()
        XCTAssertTrue(ActionMatcher.candidates([b], fingers: 4, region: "any", pressStage: 0, systemPressStage: 0).isEmpty)
        XCTAssertTrue(ActionMatcher.candidates([b], fingers: 4, region: "any", pressStage: 0, systemPressStage: 1).isEmpty)
        XCTAssertEqual(ActionMatcher.candidates([b], fingers: 4, region: "any", pressStage: 0, systemPressStage: 2).map(\.id), ["native"])
        XCTAssertTrue(ActionMatcher.candidates([b], fingers: 4, region: "any", pressStage: 2, systemPressStage: 2).isEmpty)
    }
    func testPressureTimestampUsesTouchClockEpoch() {
        var association = SystemPressAssociation()
        let frame = TouchFrame(deviceID: 9, timestamp: 10, number: 1, contacts: [TouchContact(id: 1, state: 4, x: 0.5, y: 0.5)])
        association.observe(frame, at: 1000)
        XCTAssertEqual(association.device(at: 1000.1), 9)
        XCTAssertEqual(association.frameTimestamp(for: 9, at: 1000.1)!, 10.1, accuracy: 0.0001)
    }

    func testSystemPressNeedsCurrentConfigurationVersion() throws {
        var config = SoulTouchConfig.example
        config.gestures[3].trigger.operations[0].systemPress = .hard
        XCTAssertNoThrow(try ConfigValidator.validate(config))
        config.version = 3
        XCTAssertThrowsError(try ConfigValidator.validate(config))
    }

    func testAssociationRejectsStaleAndAmbiguousDevices() {
        var association = SystemPressAssociation()
        func frame(_ id: Int32, touching: Bool = true) -> TouchFrame {
            TouchFrame(deviceID: id, timestamp: 0, number: 0, contacts: touching ? [TouchContact(id: 1, state: 4, x: 0, y: 0)] : [])
        }
        association.observe(frame(1), at: 1)
        XCTAssertEqual(association.device(at: 1.1), 1)
        XCTAssertNil(association.device(at: 1.3))
        association.observe(frame(2), at: 1.1)
        XCTAssertNil(association.device(at: 1.1))
        association.observe(frame(1, touching: false), at: 1.1)
        XCTAssertEqual(association.device(at: 1.1), 2)
        XCTAssertNil(association.device(at: 0.9))
    }
}
