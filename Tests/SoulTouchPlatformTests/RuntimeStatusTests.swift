import SoulTouchCore
import XCTest
@testable import SoulTouchPlatform

final class RuntimeStatusTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soul-touch-runtime-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("runtime.json")
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testStartupSnapshotHasFieldsConsumedByMcp() throws {
        let runtime = RuntimeStatus(fileURL: fileURL, pid: 4_242, version: "test-version")
        runtime.writeStartup(
            configPath: "/tmp/soul-touch/config.json",
            configValid: true,
            configError: nil,
            permissions: PermissionStatus(accessibility: true, screenRecording: false),
            devices: 1,
            gesturesEnabled: true
        )
        runtime.setSwitcherVisible(true)

        let json = try readJSON()
        XCTAssertEqual(json["schema"] as? Int, 1)
        XCTAssertEqual(json["pid"] as? Int, 4_242)
        XCTAssertEqual(json["version"] as? String, "test-version")
        XCTAssertNotNil(json["startedAt"] as? String)
        XCTAssertNotNil(json["updatedAt"] as? String)

        let permissions = try XCTUnwrap(json["permissions"] as? [String: Any])
        XCTAssertEqual(permissions["accessibility"] as? Bool, true)
        XCTAssertEqual(permissions["screenRecording"] as? Bool, false)

        XCTAssertEqual(json["devices"] as? Int, 1)

        let config = try XCTUnwrap(json["config"] as? [String: Any])
        XCTAssertEqual(config["path"] as? String, "/tmp/soul-touch/config.json")
        XCTAssertEqual(config["valid"] as? Bool, true)
        XCTAssertTrue(config.keys.contains("error"))

        let switcher = try XCTUnwrap(json["switcher"] as? [String: Any])
        XCTAssertEqual(switcher["visible"] as? Bool, true)

        XCTAssertTrue(json.keys.contains("lastError"))
        XCTAssertTrue(json["lastError"] is NSNull)
        XCTAssertFalse((json["events"] as? [Any])?.isEmpty ?? true)

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual(
            (attributes[.posixPermissions] as? NSNumber)?.intValue,
            0o600
        )

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".tmp") }
        XCTAssertTrue(leftovers.isEmpty, "原子写不能留下临时文件")
    }

    func testErrorsAndUnsupportedActionsAreRecorded() throws {
        let runtime = RuntimeStatus(fileURL: fileURL, pid: 7, version: "test")
        runtime.recordError("boom")

        var json = try readJSON()
        XCTAssertEqual(json["lastError"] as? String, "boom")

        runtime.recordUnsupported("unsupported action for tap(4)")
        json = try readJSON()
        XCTAssertEqual(
            json["lastUnsupported"] as? String,
            "unsupported action for tap(4)"
        )
        XCTAssertEqual(json["lastError"] as? String, "boom")

        runtime.recordActivation(
            window: WindowItem(id: 9, pid: 8, appName: "Code", title: "main.swift"),
            result: ActivationResult(
                success: false,
                requestedWindowID: 9,
                attempts: 3,
                message: "not focused"
            )
        )
        json = try readJSON()
        let activation = try XCTUnwrap(json["lastActivation"] as? [String: Any])
        XCTAssertEqual(activation["windowID"] as? Int, 9)
        XCTAssertEqual(activation["success"] as? Bool, false)
        XCTAssertTrue((json["lastError"] as? String)?.contains("激活窗口") ?? false)
    }

    func testDefaultFileURLHonorsEnvironmentOverride() {
        let override = RuntimeStatus.defaultFileURL(
            environment: ["SOULTOUCH_RUNTIME": "/tmp/soul-touch-runtime.json"]
        )
        XCTAssertEqual(override.path, "/tmp/soul-touch-runtime.json")

        let fallback = RuntimeStatus.defaultFileURL(environment: ["HOME": "/tmp/soul-touch-home"])
        XCTAssertEqual(
            fallback.path,
            "/tmp/soul-touch-home/Library/Application Support/soul-touch/runtime.json"
        )
    }

    func testRuntimeCarriesEffectiveConflictSnapshot() throws {
        let runtime = RuntimeStatus(fileURL: fileURL, pid: 7_777, version: "test")
        let report = SystemConflictEvaluator.report(
            bindings: [
                GestureBinding(
                    id: "three-tap",
                    fingers: 3,
                    pattern: .tap(count: 1),
                    action: .shortcut(keys: "cmd+c")
                )
            ],
            policy: .systemFirst,
            snapshot: SystemPreferenceSnapshot(
                generation: 9,
                domains: [
                    SystemPreferenceDomain.builtInTrackpad: SystemDomainSnapshot(
                        domain: SystemPreferenceDomain.builtInTrackpad,
                        values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: 1)]
                    ),
                    SystemPreferenceDomain.bluetoothTrackpad: SystemDomainSnapshot(
                        domain: SystemPreferenceDomain.bluetoothTrackpad,
                        values: ["TrackpadThreeFingerDrag": PreferenceRaw(int: 1)]
                    ),
                ]
            )
        )
        runtime.updateSystemConflicts(
            report,
            scrollGuard: RuntimeScrollGuardState(configured: true, installed: false, active: false)
        )

        let json = try readJSON()
        let conflicts = try XCTUnwrap(json["systemConflicts"] as? [String: Any])
        XCTAssertEqual(conflicts["appRunning"] as? Bool, true)
        let inner = try XCTUnwrap(conflicts["report"] as? [String: Any])
        XCTAssertEqual(inner["snapshotGeneration"] as? Int, 9)
        XCTAssertEqual(inner["policy"] as? String, "systemFirst")
        XCTAssertEqual(inner["blockedBindingIds"] as? [String], ["three-tap"])
        let scrollGuard = try XCTUnwrap(conflicts["scrollGuard"] as? [String: Any])
        XCTAssertEqual(scrollGuard["configured"] as? Bool, true)
        XCTAssertEqual(scrollGuard["installed"] as? Bool, false)
        XCTAssertEqual(scrollGuard["active"] as? Bool, false)
    }

    private func readJSON() throws -> [String: Any] {
        let data = try Data(contentsOf: fileURL)
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
    }
}