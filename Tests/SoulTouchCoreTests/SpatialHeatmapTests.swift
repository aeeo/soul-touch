import XCTest
@testable import SoulTouchCore

final class SpatialHeatmapTests: XCTestCase {
    func testCoordinatesCornersAndInvalidInput() {
        XCTAssertEqual(SpatialHeatmap.index(x: 0, y: 0), 0)
        XCTAssertEqual(SpatialHeatmap.index(x: 1, y: 1), 19999)
        XCTAssertNil(SpatialHeatmap.index(x: .nan, y: 0))
        XCTAssertNil(SpatialHeatmap.index(x: -0.1, y: 0))
    }
    func testFirstTouchMovementReentryAndRefreshRateIndependence() {
        var tracker = SpatialHeatmapTracker()
        var map = SpatialHeatmap()
        func frame(_ x: Float, contacts: Bool = true) -> TouchFrame {
            TouchFrame(deviceID: 1, timestamp: 1, number: 1,
                       contacts: contacts ? [TouchContact(id: 3, state: 4, x: x, y: 1)] : [])
        }
        XCTAssertTrue(tracker.consume(frame(0), into: &map))
        for _ in 0..<120 { XCTAssertFalse(tracker.consume(frame(0), into: &map)) }
        XCTAssertEqual(map.bins[0], 1)
        XCTAssertTrue(tracker.consume(frame(0.1), into: &map))
        XCTAssertTrue(tracker.consume(frame(0), into: &map))
        XCTAssertEqual(map.bins[0], 2)
        _ = tracker.consume(frame(0, contacts: false), into: &map)
        XCTAssertTrue(tracker.consume(frame(0), into: &map))
        XCTAssertEqual(map.bins[0], 3)
    }
    func testWholeColumnInsertionAndRemovalPlans() {
        let regions = ZoneLayout.defaultRegions()
        let inserted = ZoneLayout.insertingLine(in: regions, axis: .vertical, at: 0.5, newIDs: ["n1", "n2", "n3"])
        XCTAssertEqual(inserted?.count, 12)
        XCTAssertNil(ZoneLayout.insertingLine(in: regions, axis: .vertical, at: 0.01, newIDs: ["n1", "n2", "n3"]))
        XCTAssertEqual(ZoneLayout.removalPairs(in: regions, axis: .vertical, at: 0.22)?.count, 3)
        XCTAssertNil(ZoneLayout.removalPairs(in: regions, axis: .vertical, at: 0))
    }
}
