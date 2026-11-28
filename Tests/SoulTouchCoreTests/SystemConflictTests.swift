import XCTest
@testable import SoulTouchCore

/// 系统手势冲突：设置解释、评估结论与共享夹具。
///
/// 夹具目录 `soul-touch/lib/fixtures/system-conflicts` 同时被 JS 侧
/// `scripts/smoke.mjs` 消费；两边对同一份数据必须给出相同结论。
final class SystemConflictTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Expected: Decodable {
            var verdict: String
            var blocked: Bool
        }

        var name: String
        var policy: String
        var snapshot: SystemPreferenceSnapshot
        var bindings: [GestureBinding]
        var expected: [String: Expected]
    }

    private func fixtureDirectory() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("lib/fixtures/system-conflicts")
    }

    private func fixtures() throws -> [URL] {
        let directory = fixtureDirectory()
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "json" }
        XCTAssertFalse(urls.isEmpty, "夹具目录为空：\(directory.path)")
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func testSharedFixturesMatchSwiftEvaluation() throws {
        for url in try fixtures() {
            let data = try Data(contentsOf: url)
            let fixture = try JSONDecoder().decode(Fixture.self, from: data)
            guard let policy = SystemConflictPolicy(rawValue: fixture.policy) else {
                XCTFail("\(url.lastPathComponent)：未知策略 \(fixture.policy)")
                continue
            }
            let report = SystemConflictEvaluator.report(
                bindings: fixture.bindings,
                policy: policy,
                snapshot: fixture.snapshot
            )

            for (bindingID, expected) in fixture.expected {
                guard let assessment = report.assessment(for: bindingID) else {
                    XCTFail("\(url.lastPathComponent)：缺少 \(bindingID) 的评估")
                    continue
                }
                XCTAssertEqual(
                    assessment.verdict.rawValue,
                    expected.verdict,
                    "\(url.lastPathComponent)/\(bindingID) verdict"
                )
                XCTAssertEqual(
                    assessment.blocked,
                    expected.blocked,
                    "\(url.lastPathComponent)/\(bindingID) blocked"
                )
                XCTAssertEqual(
                    assessment.effectiveEnabled,
                    !expected.blocked && assessment.configuredEnabled,
                    "\(url.lastPathComponent)/\(bindingID) effectiveEnabled"
                )
                XCTAssertFalse(assessment.reasons.isEmpty, "\(url.lastPathComponent)：理由不能为空")
            }

            XCTAssertEqual(
                Set(report.blockedBindingIds),
                Set(fixture.expected.filter { $0.value.blocked }.map(\.key)),
                "\(url.lastPathComponent)：blockedBindingIds 不一致"
            )
        }
    }

    func testUnknownBlocksOnlyDependentBindings() throws {
        let snapshot = SystemPreferenceSnapshot(
            generation: 1,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: [
                        "TrackpadThreeFingerDrag": PreferenceRaw(int: 0),
                        "TrackpadFourFingerVertSwipeGesture": PreferenceRaw(int: 2),
                        "TrackpadFourFingerHorizSwipeGesture": PreferenceRaw(int: 0),
                    ]
                ),
                SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.bluetoothTrackpad,
                    values: [
                        "TrackpadThreeFingerDrag": PreferenceRaw(int: 0),
                        "TrackpadFourFingerVertSwipeGesture": PreferenceRaw(int: 2),
                        "TrackpadFourFingerHorizSwipeGesture": PreferenceRaw(int: 0),
                    ]
                ),
                SystemPreferenceDomain.dock: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.dock,
                    error: "无法读取偏好域"
                ),
            ]
        )
        let bindings = [
            GestureBinding(
                id: "vertical",
                fingers: 4,
                pattern: .swipe(axis: .vertical, direction: .up),
                action: .shortcut(keys: "ctrl+up")
            ),
            GestureBinding(
                id: "horizontal",
                fingers: 4,
                pattern: .swipe(axis: .horizontal, direction: nil),
                action: .shortcut(keys: "ctrl+left")
            ),
        ]
        let report = SystemConflictEvaluator.report(
            bindings: bindings,
            policy: .systemFirst,
            snapshot: snapshot
        )
        XCTAssertEqual(report.assessment(for: "vertical")?.verdict, .unknown)
        XCTAssertEqual(report.assessment(for: "horizontal")?.verdict, .noKnownConflict)
        XCTAssertEqual(report.blockedBindingIds, ["vertical"])
    }

    func testInterpreterKeepsRawValuesAndRejectsUnknownTypes() {
        let snapshot = SystemPreferenceSnapshot(
            generation: 2,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: [
                        // 非零但不是已知模式：状态必须停在 unknown，不能当成同一种开启。
                        "TrackpadThreeFingerTapGesture": PreferenceRaw(int: 7),
                        // 字符串：不按数字开关解释。
                        "TrackpadFourFingerVertSwipeGesture": PreferenceRaw(text: "2"),
                        "ForceSuppressed": PreferenceRaw(bool: true),
                    ]
                ),
                SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.bluetoothTrackpad,
                    values: [:]
                ),
            ]
        )
        let settings = SystemGestureSettings.derive(from: snapshot)
        let lookup = Dictionary(uniqueKeysWithValues: settings.map { ($0.id, $0) })
        XCTAssertEqual(lookup["threeFingerTap"]?.state, .unknown)
        XCTAssertEqual(lookup["threeFingerTap"]?.rawValues[SystemPreferenceDomain.builtInTrackpad]?.int, 7)
        XCTAssertEqual(lookup["fourFingerVerticalSwipe"]?.state, .unknown)
        // ForceSuppressed 是反相布尔：true 表示关闭。
        XCTAssertEqual(lookup["forceClick"]?.state, .off)
    }

    func testMissingKeysAreUnknownUnlessVerified() {
        let snapshot = SystemPreferenceSnapshot(
            generation: 3,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: [:]
                ),
                SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.bluetoothTrackpad,
                    values: [:]
                ),
                SystemPreferenceDomain.dock: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.dock,
                    values: [:]
                ),
            ]
        )
        let settings = SystemGestureSettings.derive(from: snapshot)
        let lookup = Dictionary(uniqueKeysWithValues: settings.map { ($0.id, $0) })
        // 触控板键缺失且没有验证过的默认值：unknown。
        XCTAssertEqual(lookup["threeFingerDrag"]?.state, .unknown)
        // dock 键缺失且有默认规则，但规则未验证：必须停在 unknown，不能解释成开启。
        XCTAssertEqual(lookup["dockMissionControl"]?.state, .unknown)
        XCTAssertEqual(lookup["dockMissionControl"]?.verified, false)
        XCTAssertEqual(
            SystemConflictEvaluator.report(
                bindings: [
                    GestureBinding(
                        id: "three",
                        fingers: 3,
                        pattern: .tap(count: 1),
                        action: .shortcut(keys: "cmd+c")
                    )
                ],
                policy: .systemFirst,
                snapshot: snapshot
            ).assessment(for: "three")?.verdict,
            .unknown
        )
    }

    func testStaleSnapshotWithAllOffStillBlocks() {
        let snapshot = SystemPreferenceSnapshot(
            generation: 6,
            fresh: false,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: 0)]
                ),
                SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.bluetoothTrackpad,
                    values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: 0)]
                ),
            ],
            notes: ["读取超时，显示的是上一次成功读取的值"]
        )
        let report = SystemConflictEvaluator.report(
            bindings: [
                GestureBinding(
                    id: "three",
                    fingers: 3,
                    pattern: .tap(count: 1),
                    action: .shortcut(keys: "cmd+c")
                )
            ],
            policy: .systemFirst,
            snapshot: snapshot
        )
        XCTAssertEqual(report.assessment(for: "three")?.verdict, .unknown)
        XCTAssertEqual(report.blockedBindingIds, ["three"], "过期的 off 值不能放行绑定")
    }

    func testCoverageNotesAreAttachedToUnmappedGestures() {
        let report = SystemConflictEvaluator.report(
            bindings: [
                GestureBinding(
                    id: "five",
                    fingers: 5,
                    pattern: .swipe(axis: .horizontal, direction: nil),
                    action: .shortcut(keys: "cmd+1")
                )
            ],
            policy: .systemFirst,
            snapshot: SystemPreferenceSnapshot(generation: 1, domains: [:])
        )
        let assessment = report.assessment(for: "five")
        // 五指没有已知映射：结论保持 noKnownConflict，但必须随绑定给出覆盖说明。
        XCTAssertEqual(assessment?.verdict, .noKnownConflict)
        XCTAssertTrue(assessment?.coverageNotes.isEmpty == false)
    }

    func testUnavailableSnapshotBlocksRelevantBindings() {
        let report = SystemConflictEvaluator.report(
            bindings: [
                GestureBinding(
                    id: "three",
                    fingers: 3,
                    pattern: .tap(count: 1),
                    action: .shortcut(keys: "cmd+c")
                )
            ],
            policy: .systemFirst,
            snapshot: .unavailable(generation: 0, note: "尚未读取")
        )
        XCTAssertFalse(report.fresh)
        XCTAssertEqual(report.assessment(for: "three")?.verdict, .unknown)
        XCTAssertEqual(report.blockedBindingIds, ["three"])
    }

    func testStaleSnapshotKeepsPreviousVerdicts() {
        let snapshot = SystemPreferenceSnapshot(
            generation: 4,
            fresh: false,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: 1)]
                ),
                SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.bluetoothTrackpad,
                    values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: 1)]
                ),
            ],
            notes: ["读取超时，显示的是旧值"]
        )
        let report = SystemConflictEvaluator.report(
            bindings: [
                GestureBinding(
                    id: "three",
                    fingers: 3,
                    pattern: .tap(count: 1),
                    action: .shortcut(keys: "cmd+c")
                )
            ],
            policy: .systemFirst,
            snapshot: snapshot
        )
        XCTAssertFalse(report.fresh)
        // 过期快照不降级已有的风险结论，旧值仍然阻断；noKnownConflict 的情况见下一个测试。
        XCTAssertEqual(report.assessment(for: "three")?.verdict, .potential)
        XCTAssertEqual(report.blockedBindingIds, ["three"])
    }

    func testSequencePrefixAndDiagonalsAreCovered() {
        let snapshot = SystemPreferenceSnapshot(
            generation: 5,
            domains: [
                SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.builtInTrackpad,
                    values: [
                        "TrackpadFourFingerHorizSwipeGesture": PreferenceRaw(int: 2),
                        "TrackpadThreeFingerDrag": PreferenceRaw(int: 0),
                    ]
                ),
                SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                    domain: SystemPreferenceDomain.bluetoothTrackpad,
                    values: [
                        "TrackpadFourFingerHorizSwipeGesture": PreferenceRaw(int: 2),
                        "TrackpadThreeFingerDrag": PreferenceRaw(int: 0),
                    ]
                ),
            ]
        )
        let trigger = GestureTrigger(
            fingers: 4,
            region: "any",
            operations: [
                GestureOperation(long: true),
                GestureOperation(swipe: true, directions: [.upRight]),
            ]
        )
        let refs = SystemConflictEvaluator.relevance(for: trigger)
        let ids = Set(refs.map(\.settingId))
        XCTAssertTrue(ids.contains("fourFingerHorizontalSwipe"))
        XCTAssertTrue(ids.contains("fourFingerVerticalSwipe"))

        let report = SystemConflictEvaluator.report(
            bindings: [
                GestureBinding(
                    id: "diag",
                    fingers: 4,
                    pattern: .sequence([
                        GestureOperation(long: true),
                        GestureOperation(swipe: true, directions: [.upRight]),
                    ]),
                    action: .shortcut(keys: "ctrl+alt+up")
                )
            ],
            policy: .warnOnly,
            snapshot: snapshot
        )
        XCTAssertEqual(report.assessment(for: "diag")?.verdict, .potential)
        XCTAssertTrue(report.blockedBindingIds.isEmpty, "warnOnly 不得阻断")
    }

    func testConfigPolicyDefaultsToSystemFirst() throws {
        XCTAssertEqual(EngineConfig().systemConflictPolicy, .systemFirst)
        XCTAssertFalse(EngineConfig().blockScrollWhileSwiping)
        let decoded = try SoulTouchConfig.decode(from: Data(#"{"version": 4}"#.utf8)).config
        XCTAssertEqual(decoded.engine.systemConflictPolicy, .systemFirst)
        XCTAssertFalse(decoded.engine.blockScrollWhileSwiping)
    }
}