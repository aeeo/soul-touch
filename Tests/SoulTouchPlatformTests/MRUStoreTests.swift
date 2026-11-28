import XCTest
@testable import SoulTouchPlatform

final class MRUStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soul-touch-mru-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("state.json")
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testNoteMovesToFrontDeduplicatesAndPersists() {
        let store = MRUStore(fileURL: fileURL)
        store.note(pid: 1, windowID: 10)
        store.note(pid: 1, windowID: 20)
        store.note(pid: 1, windowID: 10)

        XCTAssertEqual(store.keys, ["1:10", "1:20"])

        let reloaded = MRUStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.keys, ["1:10", "1:20"])
    }

    func testPruneDropsUnknownAndDuplicateKeys() throws {
        let store = MRUStore(fileURL: fileURL)
        store.note(pid: 1, windowID: 10)
        store.note(pid: 1, windowID: 20)
        store.note(pid: 1, windowID: 30)

        store.prune(validKeys: ["1:30", "1:10", "9:99"])

        XCTAssertEqual(store.keys, ["1:30", "1:10"])
        XCTAssertEqual(MRUStore(fileURL: fileURL).keys, ["1:30", "1:10"])
    }

    func testLoadReadsExistingStateAndToleratesDuplicates() throws {
        let json = #"{"schema":1,"mru":["2:5","2:5","1:7"]}"#
        try Data(json.utf8).write(to: fileURL)

        let store = MRUStore(fileURL: fileURL)
        XCTAssertEqual(store.load(), ["2:5", "1:7"])
        XCTAssertEqual(store.keys, ["2:5", "1:7"])
    }

    func testMalformedStateBecomesEmptyWithoutCrashing() throws {
        try Data("not json".utf8).write(to: fileURL)

        let store = MRUStore(fileURL: fileURL)
        XCTAssertEqual(store.keys, [])

        store.note(pid: 3, windowID: 9)
        XCTAssertEqual(MRUStore(fileURL: fileURL).keys, ["3:9"])
    }

    func testEntriesAreCappedAtMaximum() {
        let store = MRUStore(fileURL: fileURL)
        for index in 0..<(MRUStore.maxEntries + 5) {
            store.note(pid: 1, windowID: UInt32(index))
        }

        XCTAssertEqual(store.keys.count, MRUStore.maxEntries)
        XCTAssertEqual(store.keys.first, "1:\(MRUStore.maxEntries + 4)")
        XCTAssertEqual(MRUStore(fileURL: fileURL).keys.count, MRUStore.maxEntries)
    }

    func testDefaultFileURLHonorsEnvironmentOverride() {
        let url = MRUStore.defaultFileURL(environment: ["SOULTOUCH_STATE": "/tmp/soul-touch-test-state.json"])
        XCTAssertEqual(url.path, "/tmp/soul-touch-test-state.json")

        let fallback = MRUStore.defaultFileURL(environment: [:])
        XCTAssertTrue(fallback.path.hasSuffix("Library/Application Support/soul-touch/state.json"))
    }
}