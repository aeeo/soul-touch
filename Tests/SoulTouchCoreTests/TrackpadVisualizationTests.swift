import XCTest
@testable import SoulTouchCore

final class TrackpadVisualizationTests: XCTestCase {
    private func frame(_ contacts: [TouchContact], timestamp: Double = 12.5) -> TouchFrame {
        TouchFrame(deviceID: 225, timestamp: timestamp, number: 3, contacts: contacts)
    }

    func testSceneFlipsYIntoTopLeftRegion() {
        let scene = TrackpadScene.make(
            frame: frame([
                TouchContact(
                    id: 7, state: 4, x: 0.10, y: 0.8,
                    pressure: 80, totalPressure: 0.6,
                    majorAxis: 10, minorAxis: 8, angle: 0.5
                )
            ]),
            trackpad: TrackpadConfig()
        )

        XCTAssertEqual(scene.contacts.count, 1)
        let contact = try! XCTUnwrap(scene.contacts.first)
        XCTAssertEqual(contact.x, 0.10, accuracy: 0.0001)
        XCTAssertEqual(contact.y, 0.2, accuracy: 0.0001)
        XCTAssertEqual(contact.regionID, "top-left")
        XCTAssertEqual(contact.majorMillimeters, 10, accuracy: 0.0001)
        XCTAssertEqual(contact.minorMillimeters, 8, accuracy: 0.0001)
        XCTAssertEqual(contact.angleRadians, -0.5, accuracy: 0.0001)
        XCTAssertEqual(contact.areaSquareMillimeters, .pi / 4 * 80, accuracy: 0.001)
        XCTAssertEqual(scene.primaryRegionID, "top-left")
        XCTAssertEqual(scene.fingerCount, 1)
        XCTAssertEqual(scene.areaSquareMillimeters, .pi / 4 * 80, accuracy: 0.001)
    }

    func testSceneIgnoresHoveringAndLiftedContacts() {
        let scene = TrackpadScene.make(
            frame: frame([
                TouchContact(id: 1, state: 1, x: 0.2, y: 0.2),
                TouchContact(id: 2, state: 5, x: 0.3, y: 0.3),
                TouchContact(id: 3, state: 4, x: 0.4, y: 0.4),
            ]),
            trackpad: TrackpadConfig()
        )

        XCTAssertEqual(scene.contacts.map(\.id), [3])
        XCTAssertEqual(scene.fingerCount, 1)
    }

    func testSessionRegionWinsOverCentroid() {
        let session = LiveSessionSnapshot(
            fingers: 1,
            region: "center",
            press: .light,
            elapsedMilliseconds: 320,
            consumed: false,
            candidates: [],
            lastEvent: nil
        )
        let scene = TrackpadScene.make(
            frame: frame([TouchContact(id: 1, state: 4, x: 0.1, y: 0.95)]),
            trackpad: TrackpadConfig(),
            session: session
        )

        XCTAssertEqual(scene.primaryRegionID, "center")
        XCTAssertEqual(scene.session?.elapsedMilliseconds, 320)
    }

    func testPressureStageUsesConfiguredThresholds() {
        var trackpad = TrackpadConfig()
        trackpad.thresholds.pressureRawMax = 100
        trackpad.thresholds.pressureLight = 0.35
        trackpad.thresholds.pressureHard = 0.75

        let scene = TrackpadScene.make(
            frame: frame([
                TouchContact(id: 1, state: 4, x: 0.2, y: 0.2, pressure: 20),
                TouchContact(id: 2, state: 4, x: 0.3, y: 0.2, pressure: 50),
                TouchContact(id: 3, state: 4, x: 0.4, y: 0.2, pressure: 90),
            ]),
            trackpad: trackpad
        )

        XCTAssertEqual(scene.contacts.map(\.pressureStage), [0, 1, 2])
        XCTAssertEqual(scene.maxPressureStage, 2)
        XCTAssertEqual(scene.peakPressure, 90)
    }

    func testMissingAxesProduceZeroArea() {
        let scene = TrackpadScene.make(
            frame: frame([TouchContact(id: 1, state: 4, x: 0.5, y: 0.5)]),
            trackpad: TrackpadConfig()
        )

        let contact = try! XCTUnwrap(scene.contacts.first)
        XCTAssertFalse(contact.hasAxes)
        XCTAssertEqual(contact.areaSquareMillimeters, 0)
        XCTAssertEqual(contact.pressureStage, 0)
    }

    func testDemoSceneIsRenderable() {
        let scene = TrackpadScene.demo()
        XCTAssertEqual(scene.fingerCount, 3)
        XCTAssertEqual(scene.primaryRegionID, "center")
        XCTAssertGreaterThan(scene.areaSquareMillimeters, 0)
        XCTAssertNotNil(scene.session)
    }
}
