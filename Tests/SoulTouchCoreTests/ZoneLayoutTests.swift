import XCTest
@testable import SoulTouchCore

final class ZoneLayoutTests: XCTestCase {
    private func coordinate(_ value: Double, _ expected: Double, accuracy: Double = 0.0001) -> Bool {
        abs(value - expected) <= accuracy
    }

    private func region(_ regions: [TrackpadRegion], _ id: String) -> TrackpadRegion {
        guard let region = regions.first(where: { $0.id == id }) else {
            XCTFail("缺少区域 \(id)")
            return TrackpadRegion(id: id, name: id, x: 0, y: 0, width: 0, height: 0)
        }
        return region
    }

    func testSpreadsheetAddressesAndMergedRanges() {
        let regions = ZoneLayout.defaultRegions()
        let labels = ZoneLayout.addresses(in: regions)
        XCTAssertEqual(labels["top-left"], "A1")
        XCTAssertEqual(labels["center"], "B2")
        XCTAssertEqual(labels["bottom-right"], "C3")
        guard let result = ZoneLayout.merge(regions, ids: ["top-left", "top"]) else {
            return XCTFail("Expected rectangular merge")
        }
        XCTAssertEqual(ZoneLayout.addresses(in: result.regions)[result.targetID], "A1:B1")
    }

    func testDefaultRegionsAreNineRingZones() {
        let regions = ZoneLayout.defaultRegions()
        XCTAssertEqual(regions.count, 9)
        XCTAssertEqual(
            regions.map(\.id),
            [
                "top-left", "top", "top-right",
                "left", "center", "right",
                "bottom-left", "bottom", "bottom-right",
            ]
        )
        XCTAssertTrue(ZoneLayout.isValid(regions))

        let center = region(regions, "center")
        XCTAssertTrue(coordinate(center.x, 0.22))
        XCTAssertTrue(coordinate(center.y, 0.22))
        XCTAssertTrue(coordinate(center.width, 0.56))
        XCTAssertTrue(coordinate(center.height, 0.56))
    }

    func testDefaultRegionsTileTheWholeSurface() {
        let regions = ZoneLayout.defaultRegions()
        let area = regions.reduce(0.0) { $0 + $1.width * $1.height }
        XCTAssertEqual(area, 1.0, accuracy: 0.0001)
    }

    func testLinesGroupSharedEdges() {
        let regions = ZoneLayout.defaultRegions()
        let lines = ZoneLayout.lines(in: regions)
        let vertical = lines.filter { $0.axis == .vertical && coordinate($0.coordinate, 0.22) }
        XCTAssertEqual(vertical.count, 1)
        let line = try! XCTUnwrap(vertical.first)
        XCTAssertEqual(line.edges.count, 6)
        XCTAssertEqual(line.segments.count, 1)
        XCTAssertTrue(coordinate(line.segments[0].lowerBound, 0))
        XCTAssertTrue(coordinate(line.segments[0].upperBound, 1))
    }

    func testMoveVerticalLineKeepsTiling() {
        let regions = ZoneLayout.defaultRegions()
        let line = try! XCTUnwrap(
            ZoneLayout.lines(in: regions).first {
                $0.axis == .vertical && coordinate($0.coordinate, 0.22)
            }
        )

        let moved = try! XCTUnwrap(ZoneLayout.move(line: line, in: regions, by: 0.05))
        XCTAssertTrue(ZoneLayout.isValid(moved))
        XCTAssertTrue(coordinate(region(moved, "top-left").width, 0.27))
        XCTAssertTrue(coordinate(region(moved, "top").x, 0.27))
        XCTAssertTrue(coordinate(region(moved, "top").width, 0.51))
        XCTAssertTrue(coordinate(region(moved, "left").width, 0.27))
        XCTAssertTrue(coordinate(region(moved, "center").x, 0.27))
        XCTAssertTrue(coordinate(region(moved, "center").width, 0.51))

        let area = moved.reduce(0.0) { $0 + $1.width * $1.height }
        XCTAssertEqual(area, 1.0, accuracy: 0.0001)
    }

    func testMoveClampsAtMinimumSize() {
        let regions = ZoneLayout.defaultRegions()
        let line = try! XCTUnwrap(
            ZoneLayout.lines(in: regions).first {
                $0.axis == .vertical && coordinate($0.coordinate, 0.22)
            }
        )

        let moved = try! XCTUnwrap(ZoneLayout.move(line: line, in: regions, by: -1))
        XCTAssertTrue(ZoneLayout.isValid(moved))
        XCTAssertTrue(coordinate(region(moved, "left").width, ZoneLayout.minimumSize))
        XCTAssertTrue(coordinate(region(moved, "top-left").width, ZoneLayout.minimumSize))
        XCTAssertTrue(coordinate(region(moved, "center").x, ZoneLayout.minimumSize))
    }

    func testSnapUsesCommonFractions() {
        let regions = ZoneLayout.defaultRegions()
        let line = try! XCTUnwrap(
            ZoneLayout.lines(in: regions).first {
                $0.axis == .vertical && coordinate($0.coordinate, 0.22)
            }
        )
        let moved = try! XCTUnwrap(ZoneLayout.move(line: line, in: regions, by: 0.02))
        let movedLine = try! XCTUnwrap(
            ZoneLayout.lines(in: moved).first {
                $0.axis == .vertical && coordinate($0.coordinate, 0.24)
            }
        )
        let snapped = try! XCTUnwrap(ZoneLayout.snap(line: movedLine, in: moved))
        XCTAssertTrue(coordinate(region(snapped, "center").x, 0.25))
        XCTAssertTrue(ZoneLayout.isValid(snapped))
    }

    func testSplitCenterVertically() {
        let regions = ZoneLayout.defaultRegions()
        let split = try! XCTUnwrap(
            ZoneLayout.split(
                regionID: "center",
                axis: .vertical,
                in: regions,
                newID: "center-right",
                newName: "中右"
            )
        )
        XCTAssertEqual(split.count, 10)
        XCTAssertTrue(ZoneLayout.isValid(split))
        XCTAssertTrue(coordinate(region(split, "center").width, 0.28))
        XCTAssertTrue(coordinate(region(split, "center-right").x, 0.5))
        XCTAssertTrue(coordinate(region(split, "center-right").width, 0.28))
    }

    func testSplitRejectsTooSmallRegion() {
        let regions = [
            TrackpadRegion(id: "a", name: "A", x: 0, y: 0, width: 0.1, height: 0.1),
        ]
        XCTAssertNil(
            ZoneLayout.split(regionID: "a", axis: .vertical, in: regions, newID: "b", newName: "B")
        )
    }

    func testFreeSpotFindsGapAfterRemovingCenter() {
        var regions = ZoneLayout.defaultRegions()
        regions.removeAll { $0.id == "center" }
        let spot = try! XCTUnwrap(ZoneLayout.freeSpot(in: regions))
        XCTAssertGreaterThanOrEqual(spot.x, 0.2 - 0.0001)
        XCTAssertGreaterThanOrEqual(spot.y, 0.2 - 0.0001)
    }

    func testFreeSpotIsNilWhenFull() {
        XCTAssertNil(ZoneLayout.freeSpot(in: ZoneLayout.defaultRegions()))
    }

    func testOverlapIsRejected() {
        let regions = [
            TrackpadRegion(id: "a", name: "A", x: 0, y: 0, width: 0.5, height: 0.5),
            TrackpadRegion(id: "b", name: "B", x: 0.4, y: 0.4, width: 0.5, height: 0.5),
        ]
        XCTAssertFalse(ZoneLayout.isValid(regions))
    }

    func testMovingVerticalLineIgnoresNonOverlappingRegionOnTheOtherSide() {
        let regions = [
            TrackpadRegion(id: "left", name: "左", x: 0, y: 0, width: 0.22, height: 0.22),
            TrackpadRegion(id: "island", name: "岛", x: 0.40, y: 0.50, width: 0.20, height: 0.20),
        ]
        let line = try! XCTUnwrap(
            ZoneLayout.lines(in: regions).first {
                $0.axis == .vertical && coordinate($0.coordinate, 0.22)
            }
        )
        let moved = try! XCTUnwrap(ZoneLayout.move(line: line, in: regions, by: 0.26))
        XCTAssertTrue(ZoneLayout.isValid(moved))
        XCTAssertTrue(coordinate(region(moved, "left").width, 0.48))
        XCTAssertTrue(coordinate(region(moved, "island").x, 0.40))
    }

    func testMovingHorizontalLineResizesTopAndCenter() {
        let regions = ZoneLayout.defaultRegions()
        let line = try! XCTUnwrap(
            ZoneLayout.lines(in: regions).first {
                $0.axis == .horizontal && coordinate($0.coordinate, 0.22)
            }
        )
        let moved = try! XCTUnwrap(ZoneLayout.move(line: line, in: regions, by: 0.06))
        XCTAssertTrue(ZoneLayout.isValid(moved))
        XCTAssertTrue(coordinate(region(moved, "top").height, 0.28))
        XCTAssertTrue(coordinate(region(moved, "center").y, 0.28))
        XCTAssertTrue(coordinate(region(moved, "top-left").height, 0.28))
    }

    func testSplitCenterHorizontally() {
        let regions = ZoneLayout.defaultRegions()
        let split = try! XCTUnwrap(
            ZoneLayout.split(
                regionID: "center",
                axis: .horizontal,
                in: regions,
                newID: "center-bottom",
                newName: "中下"
            )
        )
        XCTAssertEqual(split.count, 10)
        XCTAssertTrue(ZoneLayout.isValid(split))
        XCTAssertTrue(coordinate(region(split, "center").height, 0.28))
        XCTAssertTrue(coordinate(region(split, "center-bottom").y, 0.50))
        XCTAssertTrue(coordinate(region(split, "center-bottom").height, 0.28))
    }

    func testMovingLineCannotOverlapExternalRegion() {
        let regions = [
            TrackpadRegion(id: "left", name: "左", x: 0, y: 0, width: 0.3, height: 1),
            TrackpadRegion(id: "right", name: "右", x: 0.7, y: 0, width: 0.3, height: 1),
        ]
        let line = try! XCTUnwrap(
            ZoneLayout.lines(in: regions).first {
                $0.axis == .vertical && coordinate($0.coordinate, 0.3)
            }
        )
        let moved = try! XCTUnwrap(ZoneLayout.move(line: line, in: regions, by: 0.9))
        XCTAssertTrue(ZoneLayout.isValid(moved))
        XCTAssertLessThanOrEqual(region(moved, "left").x + region(moved, "left").width, 0.7 + 0.0001)
    }

    // MARK: - 合并

    func testMergeAdjacentRegionsKeepsTopLeftIdentity() {
        let merged = try! XCTUnwrap(
            ZoneLayout.merge(ZoneLayout.defaultRegions(), ids: ["top-left", "top"])
        )
        XCTAssertEqual(merged.targetID, "top-left")
        XCTAssertEqual(merged.absorbedIDs, ["top"])
        XCTAssertEqual(merged.regions.count, 8)
        XCTAssertFalse(merged.regions.contains { $0.id == "top" })
        let target = region(merged.regions, "top-left")
        XCTAssertTrue(coordinate(target.width, 0.78))
        XCTAssertTrue(coordinate(target.height, 0.22))
        XCTAssertTrue(ZoneLayout.isValid(merged.regions))
    }

    func testMergeRejectsNonRectangularSelection() {
        let regions = ZoneLayout.defaultRegions()
        XCTAssertNil(ZoneLayout.merge(regions, ids: ["top-left", "bottom-right"]))
        XCTAssertNil(ZoneLayout.merge(regions, ids: ["top-left", "top", "center"]))
        XCTAssertNil(ZoneLayout.merge(regions, ids: ["top-left"]))
    }

}
