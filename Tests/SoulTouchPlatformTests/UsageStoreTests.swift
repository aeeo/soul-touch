import SoulTouchCore
import XCTest
@testable import SoulTouchPlatform

final class UsageStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!
    private var calendar: Calendar!
    private var now: Date!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soul-touch-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("usage.json")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        self.calendar = calendar
        self.now = date(2026, 11, 11)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testPersistenceFailureNotifiesStatusChange() throws {
        let blocker = directory.appendingPathComponent("status-blocker")
        try Data("blocker".utf8).write(to: blocker)
        let store = UsageStore(fileURL: blocker.appendingPathComponent("usage.json"))
        store.record(zoneID: "center")
        let failed = expectation(description: "Persistence error is delivered to the panel")
        store.onChange = {
            XCTAssertNotNil(store.lastError)
            failed.fulfill()
        }
        store.flush()
        wait(for: [failed], timeout: 1)
        store.onChange = nil
    }

    func testFirstTouchNotifiesEvenWhenPersistenceCannotWrite() throws {
        let blocker = directory.appendingPathComponent("not-a-directory")
        try Data("blocker".utf8).write(to: blocker)
        let store = UsageStore(fileURL: blocker.appendingPathComponent("usage.json"))
        let changed = expectation(description: "In-memory count is delivered without a successful save")
        store.onChange = { changed.fulfill() }
        store.record(zoneID: "center")
        wait(for: [changed], timeout: 1)
        XCTAssertEqual(store.snapshot().zoneTotals["center"], 1)
        store.onChange = nil
        store.flush()
        XCTAssertNotNil(store.lastError)
    }

    func testRecordFlushWritesPrivateAtomicFile() throws {
        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: { self.now })
        store.record(zoneID: "center", at: date(2026, 11, 11, 9))
        store.record(zoneID: "left", at: date(2026, 11, 11, 10))
        store.flush()

        let data = try Data(contentsOf: fileURL)
        let archive = try JSONDecoder().decode(UsageArchive.self, from: data)
        XCTAssertEqual(archive.days.count, 1)
        XCTAssertEqual(archive.days[0].total, 2)
        XCTAssertEqual(archive.days[0].zones, ["center": 1, "left": 1])

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".tmp") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testLoadPrunesDaysOlderThanRetention() throws {
        let oldKey = UsageArchive.dateKey(
            for: calendar.date(byAdding: .day, value: -300, to: now)!,
            calendar: calendar
        )
        let currentKey = UsageArchive.dateKey(for: now, calendar: calendar)
        let archive = UsageArchive(days: [
            UsageDay(date: oldKey, total: 7, zones: ["center": 7]),
            UsageDay(date: currentKey, total: 2, zones: ["left": 2]),
        ])
        try JSONEncoder().encode(archive).write(to: fileURL)

        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: { self.now })
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.snapshot().days.map(\.date), [currentKey])
        XCTAssertEqual(store.snapshot().total, 2)
    }

    func testCorruptFileDoesNotBlockNewRecords() throws {
        try Data("{".utf8).write(to: fileURL)
        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: { self.now })
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(store.snapshot(), .empty)

        store.record(zoneID: "center", at: now)
        store.flush()
        XCTAssertNil(store.lastError)
        let archive = try JSONDecoder().decode(UsageArchive.self, from: Data(contentsOf: fileURL))
        XCTAssertEqual(archive.total, 1)
    }

    func testUnknownVersionIsIgnored() throws {
        let archive = UsageArchive(version: 99, days: [
            UsageDay(date: UsageArchive.dateKey(for: now, calendar: calendar), total: 1, zones: ["center": 1]),
        ])
        try JSONEncoder().encode(archive).write(to: fileURL)
        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: { self.now })
        XCTAssertNotNil(store.lastError)
        XCTAssertTrue(store.snapshot().days.isEmpty)
    }

    func testRecordAtKeepsRetentionWindow() {
        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: { self.now })
        let old = calendar.date(byAdding: .day, value: -300, to: now)!
        store.record(zoneID: "center", at: old)
        store.record(zoneID: "left", at: now)
        store.flush()
        XCTAssertEqual(store.snapshot().days.map(\.date), [UsageArchive.dateKey(for: now, calendar: calendar)])
    }

    func testJSONContainsOnlyAggregates() throws {
        let store = UsageStore(fileURL: fileURL, calendar: calendar, now: { self.now })
        store.record(zoneID: "center", at: now)
        store.flush()
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("\"zones\""))
        XCTAssertFalse(text.contains("\"x\""))
        XCTAssertFalse(text.contains("\"y\""))
        XCTAssertFalse(text.contains("\"pressure\""))
        XCTAssertFalse(text.contains("\"window\""))
    }

    func testDefaultPathHonorsEnvironmentOverride() {
        let url = UsageStore.defaultFileURL(environment: [
            "HOME": "/tmp/soultouch-home",
            "SOULTOUCH_USAGE": "/tmp/soultouch-usage.json",
        ])
        XCTAssertEqual(url.path, "/tmp/soultouch-usage.json")

        let defaultURL = UsageStore.defaultFileURL(environment: ["HOME": "/tmp/soultouch-home"])
        XCTAssertEqual(
            defaultURL.path,
            "/tmp/soultouch-home/Library/Application Support/soul-touch/usage.json"
        )
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
}