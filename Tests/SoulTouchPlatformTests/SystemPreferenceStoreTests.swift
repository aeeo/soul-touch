import XCTest
@testable import SoulTouchCore
@testable import SoulTouchPlatform

/// 系统偏好快照调度：代次单调、连发合并、超时保留旧值、失败不冒充 fresh。
final class SystemPreferenceStoreTests: XCTestCase {
    private func snapshot(
        generation: Int,
        value: Int = 0,
        fresh: Bool = true,
        notes: [String] = []
    ) -> SystemPreferenceSnapshot {
        SystemPreferenceSnapshot(
            generation: generation,
            fresh: fresh,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: value)]
                )
            ],
            notes: notes
        )
    }

    func testGenerationIsMonotonicAndLateResultsDoNotOverwriteNewer() {
        let lock = NSLock()
        var reads = 0
        let store = SystemPreferenceStore(watchdog: 5) { generation in
            lock.lock()
            reads += 1
            lock.unlock()
            Thread.sleep(forTimeInterval: 0.05)
            return self.snapshot(generation: generation, value: generation)
        }

        let first = expectation(description: "first")
        let second = expectation(description: "second")
        var delivered: [Int] = []
        store.onUpdate = { snapshot in
            lock.lock()
            delivered.append(snapshot.generation)
            lock.unlock()
            if delivered.count == 1 { first.fulfill() }
            if delivered.count == 2 { second.fulfill() }
        }

        store.refresh(reason: "测试一")
        // 连发：第一次还在读，第二次只排队，不并发丢结果。
        store.refresh(reason: "测试二")
        wait(for: [first, second], timeout: 3)

        lock.lock()
        let readCount = reads
        let generations = delivered
        lock.unlock()
        XCTAssertEqual(generations, [1, 2], "过时结果不能覆盖更新的代次")
        XCTAssertEqual(readCount, 2, "连发只合并成一次补读")
        XCTAssertEqual(store.snapshot.generation, 2)
    }

    func testTimeoutKeepsOldSnapshotMarkedStale() {
        let lock = NSLock()
        var calls = 0
        let store = SystemPreferenceStore(watchdog: 0.05) { generation in
            lock.lock()
            calls += 1
            let current = calls
            lock.unlock()
            if current > 1 { Thread.sleep(forTimeInterval: 0.25) }
            return self.snapshot(generation: generation, value: generation)
        }

        let ready = expectation(description: "首次读取")
        store.onUpdate = { _ in ready.fulfill() }
        store.refresh(reason: "首次")
        wait(for: [ready], timeout: 2)

        let stale = expectation(description: "超时标记旧值")
        var sawStale = false
        store.onUpdate = { snapshot in
            guard !sawStale, !snapshot.fresh else { return }
            sawStale = true
            // 保留的是第一次成功读取的数据（代次 1），只把它标成过期，不冒充新快照。
            XCTAssertEqual(snapshot.generation, 1)
            XCTAssertTrue(snapshot.notes.contains { $0.contains("超时") })
            stale.fulfill()
        }
        store.refresh(reason: "第二次")
        wait(for: [stale], timeout: 2)
        // 慢读最终返回时仍然可以更新成新代次：超时只影响展示，不丢弃后来的正确结果。
        let recovered = expectation(description: "慢读结果")
        store.onUpdate = { snapshot in
            if snapshot.generation == 2, snapshot.fresh { recovered.fulfill() }
        }
        wait(for: [recovered], timeout: 2)
    }

    func testReadFailureIsNotPresentedAsFresh() {
        let store = SystemPreferenceStore(watchdog: 5) { generation in
            SystemPreferenceSnapshot.unavailable(generation: generation, note: "读取失败")
        }
        let delivered = expectation(description: "失败结果")
        store.onUpdate = { snapshot in
            XCTAssertFalse(snapshot.fresh)
            XCTAssertTrue(snapshot.notes.contains("读取失败"))
            delivered.fulfill()
        }
        store.refresh(reason: "失败")
        wait(for: [delivered], timeout: 2)
    }

    func testAllDomainsFailingKeepsPreviousValuesAndMarksStale() {
        let lock = NSLock()
        var calls = 0
        let store = SystemPreferenceStore(watchdog: 5) { generation in
            lock.lock()
            calls += 1
            let current = calls
            lock.unlock()
            if current == 1 {
                return self.snapshot(generation: generation, value: 1)
            }
            // 与真实读取失败同形：三个域都带 error，fresh=false。
            return SystemPreferenceSnapshot(
                generation: generation,
                fresh: false,
                domains: [
                    SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                        domain: SystemPreferenceDomain.builtInTrackpad,
                        error: "无法读取偏好域（可能不存在或没有读取权限）"
                    ),
                    SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                        domain: SystemPreferenceDomain.bluetoothTrackpad,
                        error: "无法读取偏好域（可能不存在或没有读取权限）"
                    ),
                    SystemPreferenceDomain.dock: SystemDomainSnapshot(
                        domain: SystemPreferenceDomain.dock,
                        error: "无法读取偏好域（可能不存在或没有读取权限）"
                    ),
                ],
                notes: ["读取失败的偏好域：全部"]
            )
        }

        let first = expectation(description: "首次成功")
        store.onUpdate = { _ in first.fulfill() }
        store.refresh(reason: "首次")
        wait(for: [first], timeout: 2)

        let failed = expectation(description: "失败后保留旧值")
        store.onUpdate = { snapshot in
            guard snapshot.generation == 2 else { return }
            XCTAssertFalse(snapshot.fresh)
            XCTAssertEqual(
                snapshot.domains[SystemPreferenceDomain.builtInTrackpad]?.values["TrackpadThreeFingerDrag"]?.int,
                1,
                "读取失败时上一次成功的值要保留供查看"
            )
            failed.fulfill()
        }
        store.refresh(reason: "失败")
        wait(for: [failed], timeout: 2)
    }

    func testInvalidateMarksSnapshotStale() {
        let store = SystemPreferenceStore(watchdog: 5) { generation in
            self.snapshot(generation: generation, value: 1)
        }
        let ready = expectation(description: "就绪")
        store.onUpdate = { _ in ready.fulfill() }
        store.refresh(reason: "首次")
        wait(for: [ready], timeout: 2)

        let invalid = expectation(description: "失效")
        store.onUpdate = { snapshot in
            XCTAssertFalse(snapshot.fresh)
            XCTAssertTrue(snapshot.notes.contains { $0.contains("失去焦点") })
            invalid.fulfill()
        }
        store.invalidate(reason: "App 失去焦点，系统手势快照待刷新")
        wait(for: [invalid], timeout: 2)
    }

    func testInitialSnapshotIsUnknownNotFresh() {
        let store = SystemPreferenceStore()
        XCTAssertEqual(store.snapshot.generation, 0)
        XCTAssertFalse(store.snapshot.fresh)
        XCTAssertTrue(store.snapshot.domains.isEmpty)
    }
}