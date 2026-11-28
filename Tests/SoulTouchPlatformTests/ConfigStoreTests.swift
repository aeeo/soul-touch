import SoulTouchCore
import XCTest
@testable import SoulTouchPlatform

final class ConfigStoreTests: XCTestCase {
    private var directory: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("soul-touch-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("config.json")
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testMissingFileWritesDefaultTemplateWithPrivatePermissions() throws {
        let store = ConfigStore(fileURL: fileURL)

        let result = store.loadOrCreate()

        XCTAssertTrue(result.valid)
        XCTAssertTrue(result.createdDefault)
        XCTAssertEqual(result.config, SoulTouchConfig.example)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let data = try Data(contentsOf: fileURL)
        let decoded = try SoulTouchConfig.decoder().decode(SoulTouchConfig.self, from: data)
        XCTAssertEqual(decoded, SoulTouchConfig.example)

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(permissions, 0o600)
    }

    func testBrokenJsonKeepsPreviousValidConfiguration() throws {
        var valid = SoulTouchConfig.example
        valid.switcher.wrap = true
        valid.switcher.stepMillimeters = 12
        try write(valid)

        let store = ConfigStore(fileURL: fileURL)
        let first = store.loadOrCreate()
        XCTAssertTrue(first.valid)
        XCTAssertTrue(first.config.switcher.wrap)

        try Data(#"{"version":2,"switcher":"#.utf8).write(to: fileURL)

        let second = store.reload()
        XCTAssertNotNil(second.error)
        XCTAssertEqual(second.config, first.config)
        XCTAssertEqual(store.config, first.config)

        let data = try Data(contentsOf: fileURL)
        XCTAssertFalse(data.isEmpty, "坏配置不能被静默覆盖")
    }

    func testBrokenJsonKeepsDefaultTemplateOnFirstLoad() throws {
        try Data(#"{"version":2,"gestures":[{"id":"#.utf8).write(to: fileURL)

        let store = ConfigStore(fileURL: fileURL)
        let result = store.loadOrCreate()

        XCTAssertFalse(result.valid)
        XCTAssertNotNil(result.error)
        XCTAssertFalse(result.createdDefault)
        XCTAssertEqual(result.config, SoulTouchConfig.example)
        XCTAssertEqual(store.config, SoulTouchConfig.example)
    }

    func testOldConfigurationIsRejectedAndNeverOverwritten() throws {
        let old = Data(#"{"version":2,"gestures":[]}"#.utf8)
        try old.write(to: fileURL)
        let result = ConfigStore(fileURL: fileURL).loadOrCreate()
        XCTAssertFalse(result.valid)
        XCTAssertNotNil(result.error)
        XCTAssertEqual(try Data(contentsOf: fileURL), old)
    }

    func testCurrentFileLoadsDirectly() throws {
        var config = SoulTouchConfig.example
        config.switcher.wrap = true
        config.switcher.stepMillimeters = 18
        try write(config)

        let store = ConfigStore(fileURL: fileURL)
        let result = store.loadOrCreate()

        XCTAssertTrue(result.valid)
        XCTAssertFalse(result.createdDefault)
        XCTAssertEqual(result.config.version, 4)
        XCTAssertTrue(result.config.switcher.wrap)
        XCTAssertEqual(result.config.switcher.stepMillimeters, 18)
        XCTAssertEqual(result.config, config)
    }

    func testInvalidValuesKeepPreviousValidConfiguration() throws {
        let store = ConfigStore(fileURL: fileURL)
        try write(SoulTouchConfig.example)
        XCTAssertTrue(store.loadOrCreate().valid)

        var invalid = SoulTouchConfig.example
        invalid.switcher.stepMillimeters = 2
        try write(invalid)

        let result = store.reload()
        XCTAssertFalse(result.valid)
        XCTAssertNotNil(result.error)
        XCTAssertEqual(result.config, SoulTouchConfig.example)
        XCTAssertEqual(store.config, SoulTouchConfig.example)
    }

    func testReloadAppliesValidChange() throws {
        let store = ConfigStore(fileURL: fileURL)
        try write(SoulTouchConfig.example)
        XCTAssertTrue(store.loadOrCreate().valid)

        var changed = SoulTouchConfig.example
        changed.switcher.wrap = true
        changed.switcher.stepMillimeters = 18
        try write(changed)

        let result = store.reload()
        XCTAssertTrue(result.valid)
        XCTAssertTrue(result.config.switcher.wrap)
        XCTAssertEqual(result.config.switcher.stepMillimeters, 18)
        XCTAssertNil(store.lastError)
    }

    func testMissingFileOnReloadKeepsPreviousAndDoesNotRecreate() throws {
        let store = ConfigStore(fileURL: fileURL)
        try write(SoulTouchConfig.example)
        XCTAssertTrue(store.loadOrCreate().valid)

        try FileManager.default.removeItem(at: fileURL)
        let result = store.reload()

        XCTAssertFalse(result.valid)
        XCTAssertEqual(result.config, SoulTouchConfig.example)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testHotReloadAppliesWrapChangeAfterDebounce() throws {
        var initial = SoulTouchConfig.example
        initial.switcher.wrap = false
        try write(initial)

        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)

        let changed = expectation(description: "hot reload")
        var fulfilled = false
        let changedConfig = {
            var updated = initial
            updated.switcher.wrap = true
            return updated
        }()

        store.startWatching { result in
            guard result.valid, result.config.switcher.wrap, !fulfilled else { return }
            fulfilled = true
            changed.fulfill()
        }

        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
            try? SoulTouchConfig.encoder().encode(changedConfig).write(
                to: self.fileURL,
                options: .atomic
            )
        }

        wait(for: [changed], timeout: 3.0)
        store.stopWatching()

        XCTAssertTrue(store.config.switcher.wrap)
        XCTAssertNil(store.lastError)
    }

    func testSiblingRuntimeWritesDoNotTriggerConfigReload() throws {
        try write(SoulTouchConfig.example)
        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)

        let lock = NSLock()
        var callbackCount = 0
        let configChanged = expectation(description: "config changed")

        store.startWatching(on: DispatchQueue(label: "soul-touch-config-events")) { _ in
            lock.lock()
            callbackCount += 1
            let current = callbackCount
            lock.unlock()
            if current == 1 {
                configChanged.fulfill()
            }
        }

        // runtime.json 与配置同目录；目录事件不能把它当成配置变化。
        try Data("{}".utf8).write(
            to: directory.appendingPathComponent("runtime.json"),
            options: .atomic
        )
        Thread.sleep(forTimeInterval: 0.5)
        lock.lock()
        let afterSiblingWrite = callbackCount
        lock.unlock()
        XCTAssertEqual(afterSiblingWrite, 0)

        var changed = SoulTouchConfig.example
        changed.switcher.wrap = true
        try write(changed)

        wait(for: [configChanged], timeout: 3.0)
        store.stopWatching()
        XCTAssertTrue(store.config.switcher.wrap)
    }

    func testSaveValidatesAndBacksUpPreviousFile() throws {
        var original = SoulTouchConfig.example
        original.switcher.wrap = false
        try write(original)

        let store = ConfigStore(fileURL: fileURL)
        _ = store.loadOrCreate()

        var changed = original
        changed.switcher.wrap = true
        changed.switcher.stepMillimeters = 16
        let result = store.save(changed)

        XCTAssertTrue(result.saved)
        XCTAssertNil(result.error)
        let backup = try XCTUnwrap(result.backupURL)
        XCTAssertEqual(try read(backup), original)
        XCTAssertEqual(store.config.switcher.wrap, true)

        let saved = try read(fileURL)
        XCTAssertEqual(saved.switcher.stepMillimeters, 16)

        for url in [fileURL!, backup] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }

        let directoryAttributes = try FileManager.default.attributesOfItem(
            atPath: store.backupDirectory.path
        )
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testWatcherCatchesReplacementBeforeItStarts() {
        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)
        var changed = SoulTouchConfig.example
        changed.trackpad.regions[0].name = "启动期间写入"
        XCTAssertTrue(ConfigStore(fileURL: fileURL).save(changed).saved)

        let caughtUp = expectation(description: "reload replacement before watch")
        store.startWatching { result in
            XCTAssertEqual(result.config, changed)
            caughtUp.fulfill()
        }
        defer { store.stopWatching() }
        wait(for: [caughtUp], timeout: 3)
    }

    func testSaveRearmsWatcherForInPlaceEdit() throws {
        var initial = SoulTouchConfig.example
        initial.switcher.stepMillimeters = 11
        try write(initial)

        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)

        let changed = expectation(description: "in-place edit after save")
        store.startWatching { result in
            if result.valid, result.config.switcher.stepMillimeters == 17 {
                changed.fulfill()
            }
        }

        var saved = initial
        saved.switcher.stepMillimeters = 12
        XCTAssertTrue(store.save(saved).saved)

        // 让保存后的文件事件源重挂完成，再模拟编辑器原地写（不 replace inode）。
        Thread.sleep(forTimeInterval: 0.4)
        var external = initial
        external.switcher.stepMillimeters = 17
        let data = try SoulTouchConfig.encoder().encode(external)
        try data.write(to: fileURL)

        wait(for: [changed], timeout: 3.0)
        store.stopWatching()
        XCTAssertEqual(store.config.switcher.stepMillimeters, 17)
    }

    func testSaveRejectsInvalidConfigWithoutTouchingFile() throws {
        var original = SoulTouchConfig.example
        original.switcher.stepMillimeters = 12
        try write(original)

        let store = ConfigStore(fileURL: fileURL)
        _ = store.loadOrCreate()

        var invalid = original
        invalid.switcher.stepMillimeters = 2
        let result = store.save(invalid)

        XCTAssertFalse(result.saved)
        XCTAssertNotNil(result.error)
        XCTAssertEqual(try read(fileURL), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupDirectory.path))
    }

    func testResetToDefaultBacksUpAndPrunesOldFiles() throws {
        try write(SoulTouchConfig.example)
        let store = ConfigStore(fileURL: fileURL)
        _ = store.loadOrCreate()

        for index in 0..<(ConfigStore.maxBackups + 2) {
            var config = SoulTouchConfig.example
            config.switcher.stepMillimeters = 10 + (index % 5)
            XCTAssertTrue(store.save(config).saved)
        }

        let reset = store.resetToDefault()
        XCTAssertTrue(reset.saved)
        XCTAssertEqual(try read(fileURL), SoulTouchConfig.example)
        XCTAssertEqual(store.backups().count, ConfigStore.maxBackups)
    }

    /// 备份命名是跨语言契约：MCP 侧的 lib/config.mjs 生成同样的
    /// `config.<ISO8601>.json`；改格式要同步改 scripts/smoke.mjs 的断言。
    func testBackupNameFollowsPinnedFormat() throws {
        try write(SoulTouchConfig.example)
        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)

        for _ in 0..<2 {
            XCTAssertTrue(store.save(.example).saved)
        }

        let pattern = #"^config\.\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z(?:-\d+)?\.json$"#
        let backups = store.backups()
        XCTAssertEqual(backups.count, 2)
        for url in backups {
            XCTAssertNotNil(
                url.lastPathComponent.range(of: pattern, options: .regularExpression),
                url.lastPathComponent
            )
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
    }

    /// 超过上限后只保留最近 10 份，留下的内容必须是最新那 10 次备份。
    func testBackupPruneKeepsNewestTen() throws {
        try write(SoulTouchConfig.example)
        let store = ConfigStore(fileURL: fileURL)
        XCTAssertTrue(store.loadOrCreate().valid)

        for index in 0..<(ConfigStore.maxBackups + 2) {
            var config = SoulTouchConfig.example
            config.switcher.stepMillimeters = 5 + index
            XCTAssertTrue(store.save(config).saved)
        }

        let backups = store.backups()
        XCTAssertEqual(backups.count, ConfigStore.maxBackups)
        let steps = try backups.map { try read($0).switcher.stepMillimeters }.sorted()
        XCTAssertEqual(steps, Array(6...15))
    }

    /// 同一毫秒内的碰撞备份带 `-2`、`-10` 后缀；字符串排序会把它们排到 base 前面，
    /// 裁剪会因此删掉较新的那份。`backups()` 必须按「时间戳 + 序号」排。
    func testBackupsSortCollisionSuffixAfterBase() throws {
        let store = ConfigStore(fileURL: fileURL)
        try FileManager.default.createDirectory(
            at: store.backupDirectory,
            withIntermediateDirectories: true
        )
        let base = "config.2026-01-02T03-04-05-006Z.json"
        let second = "config.2026-01-02T03-04-05-006Z-2.json"
        let tenth = "config.2026-01-02T03-04-05-006Z-10.json"
        for name in [tenth, base, second] {
            try Data("{}".utf8).write(
                to: store.backupDirectory.appendingPathComponent(name)
            )
        }

        XCTAssertEqual(
            store.backups().map(\.lastPathComponent),
            [base, second, tenth]
        )
    }

    func testDefaultFileURLHonorsEnvironmentOverride() {
        let override = ConfigStore.defaultFileURL(
            environment: ["SOULTOUCH_CONFIG": "/tmp/soul-touch-custom/config.json"]
        )
        XCTAssertEqual(override.path, "/tmp/soul-touch-custom/config.json")

        let fallback = ConfigStore.defaultFileURL(environment: ["HOME": "/tmp/soul-touch-home"])
        XCTAssertEqual(
            fallback.path,
            "/tmp/soul-touch-home/Library/Application Support/soul-touch/config.json"
        )
    }

    private func write(_ config: SoulTouchConfig) throws {
        let data = try SoulTouchConfig.encoder().encode(config)
        try data.write(to: fileURL, options: .atomic)
    }

    private func read(_ url: URL) throws -> SoulTouchConfig {
        try SoulTouchConfig.decode(from: Data(contentsOf: url)).config
    }
}