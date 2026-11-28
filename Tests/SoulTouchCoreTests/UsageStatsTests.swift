import SoulTouchCore
import XCTest

final class UsageStatsTests: XCTestCase {
    private var calendar: Calendar!
    private var now: Date!

    override func setUp() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 2
        self.calendar = calendar
        self.now = date(2026, 11, 11, 12)
    }

    func testHeatIntensityStartsAtFirstTouchAndIncreases() {
        XCTAssertEqual(UsageHeatScale.intensity(count: 0), 0)
        XCTAssertEqual(UsageHeatScale.intensity(count: -1), 0)
        XCTAssertGreaterThan(UsageHeatScale.intensity(count: 1), 0)
        XCTAssertLessThan(UsageHeatScale.intensity(count: 1), UsageHeatScale.intensity(count: 10))
        XCTAssertLessThan(UsageHeatScale.intensity(count: 10), UsageHeatScale.intensity(count: 100))
        XCTAssertEqual(UsageHeatScale.intensity(count: Int.max), 1)
    }

    func testRecordAggregatesSameDayAndZone() {
        var archive = UsageArchive.empty
        XCTAssertTrue(archive.record(zoneID: "center", on: date(2026, 11, 15, 9), calendar: calendar))
        XCTAssertTrue(archive.record(zoneID: "center", on: date(2026, 11, 15, 10), calendar: calendar))
        XCTAssertTrue(archive.record(zoneID: "left", on: date(2026, 11, 15, 11), calendar: calendar))

        XCTAssertEqual(archive.days.count, 1)
        XCTAssertEqual(archive.days[0].date, "2026-11-15")
        XCTAssertEqual(archive.days[0].total, 3)
        XCTAssertEqual(archive.days[0].zones, ["center": 2, "left": 1])
        XCTAssertEqual(archive.total, 3)
    }

    func testRecordRejectsBlankLongAndOverLimitZones() {
        var archive = UsageArchive.empty
        XCTAssertFalse(archive.record(zoneID: "  ", on: now, calendar: calendar))
        XCTAssertFalse(archive.record(zoneID: String(repeating: "x", count: 80), on: now, calendar: calendar))

        for index in 0..<UsageArchive.maximumZonesPerDay {
            XCTAssertTrue(archive.record(zoneID: "zone-\(index)", on: now, calendar: calendar))
        }
        XCTAssertFalse(archive.record(zoneID: "one-too-many", on: now, calendar: calendar))
        XCTAssertEqual(archive.days[0].total, UsageArchive.maximumZonesPerDay)
    }

    func testPruneKeepsOnlyRetentionWindow() {
        XCTAssertEqual(UsageArchive.retentionDays, 30)
        let cutoff = calendar.date(byAdding: .day, value: -(UsageArchive.retentionDays - 1), to: now)!
        let old = calendar.date(byAdding: .day, value: -UsageArchive.retentionDays, to: now)!
        var archive = UsageArchive(days: [
            UsageDay(date: UsageArchive.dateKey(for: old, calendar: calendar), total: 1, zones: ["center": 1]),
            UsageDay(date: UsageArchive.dateKey(for: cutoff, calendar: calendar), total: 2, zones: ["left": 2]),
            UsageDay(date: "not-a-date", total: 9, zones: ["center": 9]),
            UsageDay(date: UsageArchive.dateKey(for: now, calendar: calendar), total: 3, zones: ["right": 3]),
        ])
        archive.prune(now: now, calendar: calendar)
        XCTAssertEqual(archive.days.map(\.date), [
            UsageArchive.dateKey(for: cutoff, calendar: calendar),
            UsageArchive.dateKey(for: now, calendar: calendar),
        ])
        XCTAssertEqual(archive.total, 5)
    }

    func testNormalizedDropsInvalidValuesAndMergesDuplicates() {
        let key = UsageArchive.dateKey(for: now, calendar: calendar)
        let archive = UsageArchive(days: [
            UsageDay(date: key, total: 99, zones: ["center": 2, "left": -1, "": 4]),
            UsageDay(date: key, total: 1, zones: ["center": 3]),
        ])
        let normalized = try! XCTUnwrap(archive.normalized(now: now, calendar: calendar))
        XCTAssertEqual(normalized.days.count, 1)
        XCTAssertEqual(normalized.days[0].total, 5)
        XCTAssertEqual(normalized.days[0].zones, ["center": 5])
    }

    func testSessionCountsOnlyTheFirstFrame() {
        var tracker = UsageSessionTracker()
        let trackpad = TrackpadConfig()
        let first = frame(xs: [0.5], ys: [0.5])
        XCTAssertEqual(tracker.consume(first, trackpad: trackpad), "center")
        XCTAssertNil(tracker.consume(frame(xs: [0.6], ys: [0.6], number: 1), trackpad: trackpad))
        XCTAssertNil(tracker.consume(frame(xs: [], ys: []), trackpad: trackpad))
        XCTAssertEqual(tracker.consume(frame(xs: [0.1], ys: [0.1], number: 2), trackpad: trackpad), "top-left")
    }

    func testSessionTreatsNewDeviceAsNewTouch() {
        var tracker = UsageSessionTracker()
        let trackpad = TrackpadConfig()
        XCTAssertEqual(tracker.consume(frame(xs: [0.5], ys: [0.5], deviceID: 1), trackpad: trackpad), "center")
        XCTAssertEqual(tracker.consume(frame(xs: [0.5], ys: [0.5], deviceID: 2), trackpad: trackpad), "center")
    }

    func testSessionDoesNotInventZoneInGap() {
        var tracker = UsageSessionTracker()
        let trackpad = TrackpadConfig(regions: [
            TrackpadRegion(id: "left", name: "左", x: 0, y: 0, width: 0.4, height: 1),
            TrackpadRegion(id: "right", name: "右", x: 0.6, y: 0, width: 0.4, height: 1),
        ])
        XCTAssertNil(tracker.consume(frame(xs: [0.5], ys: [0.5]), trackpad: trackpad))
        XCTAssertNil(tracker.consume(frame(xs: [0.5], ys: [0.5], number: 1), trackpad: trackpad))
    }

    func testDateKeyRejectsImpossibleDates() {
        XCTAssertTrue(UsageArchive.isValidDateKey("2024-02-29"))
        XCTAssertFalse(UsageArchive.isValidDateKey("2026-02-29"))
        XCTAssertFalse(UsageArchive.isValidDateKey("2026-13-01"))
        XCTAssertFalse(UsageArchive.isValidDateKey("26-11-15"))
        XCTAssertFalse(UsageArchive.isValidDateKey("2026/11/15"))
    }

    // MARK: - Helpers

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour
        ))!
    }

    private func frame(
        xs: [Float],
        ys: [Float],
        number: Int32 = 0,
        deviceID: Int32 = 0
    ) -> TouchFrame {
        let contacts = zip(xs, ys).enumerated().map { (index, pair) in
            TouchContact(
                id: Int32(index),
                state: 4,
                x: pair.0,
                y: pair.1
            )
        }
        return TouchFrame(deviceID: deviceID, timestamp: Double(number), number: number, contacts: contacts)
    }
}