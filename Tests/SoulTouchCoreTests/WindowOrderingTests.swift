import XCTest
import SoulTouchCore

final class WindowOrderingTests: XCTestCase {
    private func window(
        _ id: UInt32,
        pid: Int32,
        app: String = "App",
        title: String = ""
    ) -> WindowItem {
        WindowItem(id: id, pid: pid, appName: app, title: title)
    }

    func testAppFirstPutsFrontmostAppWindowsFirst() {
        let windows = [
            window(10, pid: 2, app: "Other"),
            window(20, pid: 1, app: "Front"),
            window(30, pid: 3, app: "Other2"),
            window(40, pid: 1, app: "Front"),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: nil,
            mruKeys: [],
            scope: .appFirst
        )

        XCTAssertEqual(ordered.map(\.id), [20, 40, 10, 30])
    }

    func testAppFirstPutsFocusedWindowFirst() {
        let windows = [
            window(20, pid: 1),
            window(21, pid: 1),
            window(22, pid: 1),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: 21,
            mruKeys: ["1:20", "1:22"],
            scope: .appFirst
        )

        XCTAssertEqual(ordered.map(\.id), [21, 20, 22])
    }

    func testAppFirstFollowsMRUOrderWithinFrontmostApp() {
        let windows = [
            window(1, pid: 7),
            window(2, pid: 7),
            window(3, pid: 7),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 7,
            focusedWindowID: nil,
            mruKeys: ["7:3", "7:1"],
            scope: .appFirst
        )

        XCTAssertEqual(ordered.map(\.id), [3, 1, 2])
    }

    func testAppFirstAppendsOtherAppsByMRU() {
        let windows = [
            window(10, pid: 1),
            window(20, pid: 2),
            window(30, pid: 3),
            window(40, pid: 2),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: 10,
            mruKeys: ["3:30", "2:40"],
            scope: .appFirst
        )

        XCTAssertEqual(ordered.map(\.id), [10, 30, 40, 20])
    }

    func testSpacePutsFocusedWindowFirstAcrossApps() {
        let windows = [
            window(10, pid: 1),
            window(20, pid: 2),
            window(30, pid: 1),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: 20,
            mruKeys: ["1:30"],
            scope: .space
        )

        XCTAssertEqual(ordered.map(\.id), [20, 30, 10])
    }

    func testAppOnlyKeepsFrontmostAppWindows() {
        let windows = [
            window(10, pid: 1),
            window(20, pid: 2),
            window(30, pid: 1),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: 30,
            mruKeys: ["1:10", "2:20"],
            scope: .appOnly
        )

        XCTAssertEqual(ordered.map(\.id), [30, 10])
    }

    func testMissingAndDuplicateMRUKeysDoNotDropWindows() {
        let windows = [
            window(10, pid: 1),
            window(20, pid: 1),
            window(30, pid: 1),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: nil,
            mruKeys: ["9:9", "1:10", "1:10", "1:10"],
            scope: .appOnly
        )

        XCTAssertEqual(ordered.map(\.id), [10, 20, 30])
    }

    func testDuplicateWindowsAreDeduplicatedByPIDAndWindowID() {
        let windows = [
            window(10, pid: 1),
            window(10, pid: 2),
            window(10, pid: 1),
            window(20, pid: 1),
        ]

        let ordered = WindowOrdering.order(
            windows,
            frontmostPID: 1,
            focusedWindowID: nil,
            mruKeys: ["2:10"],
            scope: .space
        )

        XCTAssertEqual(ordered.map { WindowOrdering.key($0) }, ["2:10", "1:10", "1:20"])
        XCTAssertEqual(ordered.count, 3)
    }
}