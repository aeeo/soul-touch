import AppKit
import XCTest
@testable import SoulTouchPlatform

final class ThumbnailServiceTests: XCTestCase {
    func testCacheHitDoesNotCaptureAgain() {
        let provider = MockThumbnailProvider()
        let service = makeService(provider: provider)

        let first = expectation(description: "first capture")
        service.request(windowIDs: [42]) { windowID, image in
            XCTAssertEqual(windowID, 42)
            XCTAssertNotNil(image)
            first.fulfill()
        }
        wait(for: [first], timeout: 2)
        XCTAssertEqual(provider.captureCount, 1)

        let second = expectation(description: "cache hit")
        service.request(windowIDs: [42]) { windowID, image in
            XCTAssertEqual(windowID, 42)
            XCTAssertNotNil(image)
            second.fulfill()
        }
        wait(for: [second], timeout: 1)
        XCTAssertEqual(provider.captureCount, 1, "缓存命中不能重复抓")
    }

    func testCacheExpiresAfterTTL() {
        let provider = MockThumbnailProvider()
        let clock = TestClock(100)
        let service = makeService(provider: provider, clock: clock, cacheTTL: 30)

        let first = expectation(description: "first")
        service.request(windowIDs: [7]) { _, _ in first.fulfill() }
        wait(for: [first], timeout: 2)
        XCTAssertEqual(provider.captureCount, 1)

        clock.set(131)
        let second = expectation(description: "after ttl")
        service.request(windowIDs: [7]) { _, _ in second.fulfill() }
        wait(for: [second], timeout: 2)
        XCTAssertEqual(provider.captureCount, 2)
    }

    func testCancelPendingSuppressesCompletion() {
        let provider = MockThumbnailProvider(delay: 0.5)
        let service = makeService(provider: provider)

        let cancelled = expectation(description: "no callback after cancel")
        cancelled.isInverted = true
        service.request(windowIDs: [9]) { _, _ in
            cancelled.fulfill()
        }

        Thread.sleep(forTimeInterval: 0.05)
        service.cancelPending()
        wait(for: [cancelled], timeout: 0.7)
        XCTAssertEqual(provider.captureCount, 1)
    }

    func testFailureDoesNotCrashOrCallback() {
        let provider = MockThumbnailProvider(image: nil)
        let service = makeService(provider: provider)

        let noCallback = expectation(description: "failed capture has no image")
        noCallback.isInverted = true
        service.request(windowIDs: [3]) { _, _ in
            noCallback.fulfill()
        }
        wait(for: [noCallback], timeout: 0.4)
        XCTAssertEqual(provider.captureCount, 1)
    }

    func testConcurrencyIsCappedAtThree() {
        let provider = MockThumbnailProvider(delay: 0.1)
        let service = makeService(provider: provider)

        let all = expectation(description: "all captures")
        all.expectedFulfillmentCount = 6
        service.request(windowIDs: [1, 2, 3, 4, 5, 6]) { _, image in
            XCTAssertNotNil(image)
            all.fulfill()
        }
        wait(for: [all], timeout: 3)
        XCTAssertEqual(provider.captureCount, 6)
        XCTAssertLessThanOrEqual(provider.maxActive, 3)
    }

    func testMissingPermissionPromptsOnceAndSkipsProvider() {
        let provider = MockThumbnailProvider()
        var promptCount = 0
        let service = ThumbnailService(
            provider: provider,
            isScreenRecordingAuthorized: { false },
            requestScreenRecordingAccess: {
                promptCount += 1
                return false
            }
        )

        let noCallback = expectation(description: "no thumbnail without permission")
        noCallback.isInverted = true
        service.request(windowIDs: [1]) { _, _ in noCallback.fulfill() }
        service.request(windowIDs: [2]) { _, _ in noCallback.fulfill() }
        wait(for: [noCallback], timeout: 0.3)

        XCTAssertEqual(promptCount, 1, "权限提示只触发一次")
        XCTAssertEqual(provider.captureCount, 0)
    }

    private func makeService(
        provider: MockThumbnailProvider,
        clock: TestClock = TestClock(0),
        cacheTTL: TimeInterval = 30
    ) -> ThumbnailService {
        ThumbnailService(
            provider: provider,
            maxConcurrent: 3,
            cacheTTL: cacheTTL,
            maxWidth: 640,
            isScreenRecordingAuthorized: { true },
            requestScreenRecordingAccess: { true },
            now: { clock.now }
        )
    }
}

private final class MockThumbnailProvider: ThumbnailProviding {
    private let lock = NSLock()
    private let fixedImage: NSImage?
    private let delay: TimeInterval
    private var captured: [CGWindowID] = []
    private var active = 0
    private var peakActive = 0

    init(
        image: NSImage? = NSImage(size: NSSize(width: 10, height: 10)),
        delay: TimeInterval = 0
    ) {
        self.fixedImage = image
        self.delay = delay
    }

    func capture(windowID: CGWindowID, maxWidth: CGFloat) async -> NSImage? {
        recordStart(windowID: windowID)

        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }

        recordFinish()
        return fixedImage
    }

    private func recordStart(windowID: CGWindowID) {
        lock.lock()
        captured.append(windowID)
        active += 1
        peakActive = max(peakActive, active)
        lock.unlock()
    }

    private func recordFinish() {
        lock.lock()
        active -= 1
        lock.unlock()
    }

    var captureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return captured.count
    }

    var maxActive: Int {
        lock.lock()
        defer { lock.unlock() }
        return peakActive
    }
}

private final class TestClock {
    private let lock = NSLock()
    private var value: TimeInterval

    init(_ value: TimeInterval) {
        self.value = value
    }

    var now: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ value: TimeInterval) {
        lock.lock()
        self.value = value
        lock.unlock()
    }
}
