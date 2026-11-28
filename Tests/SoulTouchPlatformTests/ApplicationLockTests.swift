import XCTest
@testable import SoulTouchPlatform

final class ApplicationLockTests: XCTestCase {
    private var directory: URL!
    private var lockURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soul-touch-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        lockURL = directory.appendingPathComponent("app.lock")
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testSecondInstanceCannotAcquireUntilRelease() {
        let first = ApplicationLock.acquire(at: lockURL)
        XCTAssertNotNil(first)

        let second = ApplicationLock.acquire(at: lockURL)
        XCTAssertNil(second, "同一把锁只能被一个实例持有")

        first?.release()
        let third = ApplicationLock.acquire(at: lockURL)
        XCTAssertNotNil(third)
        third?.release()
    }

    func testDefaultFileURLHonorsEnvironmentOverride() {
        let override = ApplicationLock.defaultFileURL(
            environment: ["SOULTOUCH_LOCK": "/tmp/soul-touch-test/app.lock"]
        )
        XCTAssertEqual(override.path, "/tmp/soul-touch-test/app.lock")

        let fallback = ApplicationLock.defaultFileURL(environment: ["HOME": "/tmp/soul-touch-home"])
        XCTAssertEqual(
            fallback.path,
            "/tmp/soul-touch-home/Library/Application Support/soul-touch/app.lock"
        )
    }
}