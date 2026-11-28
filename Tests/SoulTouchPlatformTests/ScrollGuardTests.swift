import ApplicationServices
import XCTest
@testable import SoulTouchPlatform

/// 滚动抑制：候选会话、连续事件、冷却、超时与取消全部用可控时钟验证。
final class ScrollGuardTests: XCTestCase {
    private final class Clock {
        var now: TimeInterval = 1000
        func advance(_ seconds: TimeInterval) { now += seconds }
    }

    private func makeGuard(_ clock: Clock) -> ScrollGuard {
        ScrollGuard(clock: { clock.now })
    }

    func testOnlyCandidateSessionAndShortCooldownAreSwallowed() {
        let clock = Clock()
        let guardObject = makeGuard(clock)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: false), "没有会话时放行")

        // 四指落下但还没有滑动候选：不能仅凭接触就吞滚动。
        guardObject.noteSession(touchingCount: 4, candidate: false)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: false))

        guardObject.noteSession(touchingCount: 4, candidate: true)
        XCTAssertTrue(guardObject.shouldSwallow(isContinuous: true, momentum: false))

        // 离散滚轮事件始终放行。
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: false, momentum: false))

        guardObject.noteSession(touchingCount: 0, candidate: false)
        // 会话结束后只继续吞可关联的惯性；新的普通滚动立即放行。
        XCTAssertFalse(
            guardObject.shouldSwallow(isContinuous: true, momentum: false),
            "抬指后新的普通滚动不能被当成旧会话吞掉"
        )
        XCTAssertTrue(
            guardObject.shouldSwallow(isContinuous: true, momentum: true),
            "同一次滑动的惯性尾巴在冷却内仍可抑制"
        )

        clock.advance(ScrollGuard.cooldown + 0.01)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: true))
    }

    func testFingerCountBelowCandidateStopsSwallowingImmediately() {
        let clock = Clock()
        let guardObject = makeGuard(clock)
        guardObject.noteSession(touchingCount: 4, candidate: true)
        XCTAssertTrue(guardObject.shouldSwallow(isContinuous: true, momentum: false))

        // 掉到三指：会话立即失去资格，普通滚动当场放行。
        guardObject.noteSession(touchingCount: 3, candidate: false)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: false))
        XCTAssertTrue(guardObject.shouldSwallow(isContinuous: true, momentum: true), "惯性尾巴仍可关联")
        clock.advance(ScrollGuard.cooldown + 0.01)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: true))
    }

    func testMissingLiftFrameDoesNotSwallowForever() {
        let clock = Clock()
        let guardObject = makeGuard(clock)
        guardObject.noteSession(touchingCount: 4, candidate: true)

        clock.advance(ScrollGuard.frameTimeout + 0.01)
        XCTAssertFalse(
            guardObject.shouldSwallow(isContinuous: true, momentum: false),
            "没有抬帧时必须靠超时兜底放行普通滚动"
        )
    }

    func testCooldownEndsBeforeNewScrollSession() {
        let clock = Clock()
        let guardObject = makeGuard(clock)
        guardObject.noteSession(touchingCount: 4, candidate: true)
        guardObject.noteSession(touchingCount: 0, candidate: false)

        // 新的正常滚动会话（两指，没有候选）必须立即放行，不等冷却结束。
        guardObject.noteSession(touchingCount: 2, candidate: false)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: false))
        clock.advance(ScrollGuard.cooldown + 0.01)
    }

    func testDisabledSessionAndCancelNeverSwallow() {
        let clock = Clock()
        let guardObject = makeGuard(clock)

        guardObject.setSessionEnabled(false)
        guardObject.noteSession(touchingCount: 4, candidate: true)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: false))

        guardObject.setSessionEnabled(true)
        guardObject.noteSession(touchingCount: 4, candidate: true)
        XCTAssertTrue(guardObject.shouldSwallow(isContinuous: true, momentum: false))

        // 取消（Esc / 丢帧 / 阻断 / 配置变更）立即放行，连惯性尾巴也不留。
        guardObject.noteSession(touchingCount: 0, candidate: false)
        XCTAssertTrue(guardObject.shouldSwallow(isContinuous: true, momentum: true))
        guardObject.cancelSession()
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: true))

        // 关闭配置：清空会话，即使重新打开也要求新的候选帧。
        guardObject.noteSession(touchingCount: 4, candidate: true)
        guardObject.setSessionEnabled(false)
        guardObject.setSessionEnabled(true)
        XCTAssertFalse(guardObject.shouldSwallow(isContinuous: true, momentum: true))
    }

    func testInstallWithoutAccessibilityKeepsPassingThrough() throws {
        // 测试进程没有辅助功能授权时 install 必须失败并保持放行；
        // 已授权的机器上跳过，避免把真实 tap 装进测试进程。
        try XCTSkipIf(AXIsProcessTrusted(), "测试进程已授权，跳过未授权分支")
        let clock = Clock()
        let guardObject = makeGuard(clock)
        XCTAssertFalse(guardObject.install())
        XCTAssertFalse(guardObject.isInstalled)
        guardObject.noteSession(touchingCount: 4, candidate: true)
        XCTAssertTrue(guardObject.shouldSwallow(isContinuous: true, momentum: false))
    }
}