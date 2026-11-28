import SoulTouchCore
import Foundation
import Darwin

/// 一次配置加载的结果。失败时 `config` 是上一次有效的配置（首次加载则是
/// `SoulTouchConfig.example`），调用方据此继续运行并展示错误。
public struct ConfigLoadResult: Equatable {
    public var config: SoulTouchConfig
    public var error: String?
    public var createdDefault: Bool
    public var revision: ConfigStore.Revision?

    public init(config: SoulTouchConfig, error: String? = nil, createdDefault: Bool = false,
                revision: ConfigStore.Revision? = nil) {
        self.config = config
        self.error = error
        self.createdDefault = createdDefault
        self.revision = revision
    }

    public var valid: Bool { error == nil }
}

/// 配置文件读取、默认写入与热加载。
///
/// - 启动时文件缺失：把 `SoulTouchConfig.example` 写进支持目录；
/// - 解析或校验失败：保留上一次有效配置，只更新错误信息；
/// - 热加载：同时监听配置文件和父目录（MCP 用 rename 原子写），200ms 去抖。
public final class ConfigStore {
    public static let maxFileBytes = 64 * 1024
    public static let debounceInterval: TimeInterval = 0.2

    public let fileURL: URL

    private let stateLock = NSLock()
    private let ioLock = NSLock()
    private var storedConfig: SoulTouchConfig
    private var storedError: String?
    private var storedFingerprint: Revision?

    private let watchQueue = DispatchQueue(label: "io.github.aeeo.SoulTouch.config-watch")
    private let watchLock = NSLock()
    private var directorySource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pendingReload: DispatchWorkItem?
    private var watchHandler: ((ConfigLoadResult) -> Void)?
    private var watchDeliveryQueue: DispatchQueue = .main
    private var watching = false

    public init(fileURL: URL = ConfigStore.defaultFileURL()) {
        self.fileURL = fileURL
        self.storedConfig = .example
    }

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        PlatformPaths.fileURL(
            environmentKey: "SOULTOUCH_CONFIG",
            defaultFileName: PlatformPaths.configFileName,
            environment: environment
        )
    }

    public var config: SoulTouchConfig {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storedConfig
    }

    public var lastError: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storedError
    }

    /// 启动路径：缺失时写默认；存在但坏掉时保留 `SoulTouchConfig.example` 并报告错误。
    @discardableResult
    public func loadOrCreate() -> ConfigLoadResult {
        ioLock.lock()
        defer { ioLock.unlock() }

        if !FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                return try withWriteLock {
                    if FileManager.default.fileExists(atPath: fileURL.path) {
                        return loadFromDiskLocked(createdDefault: false)
                    }
                    let data = try SoulTouchConfig.encoder().encode(SoulTouchConfig.example)
                    try PlatformPaths.writeAtomically(data, to: fileURL)
                    let result = ConfigLoadResult(config: .example, createdDefault: true, revision: Revision(url: fileURL))
                    store(result)
                    setFingerprint(result.revision)
                    return result
                }
            } catch {
                let message = "配置：无法写入默认配置（\(fileURL.path)）：\(error.localizedDescription)"
                let result = ConfigLoadResult(config: currentConfig(), error: message)
                setError(message)
                return result
            }
        }

        return loadFromDiskLocked(createdDefault: false)
    }

    /// 手动/热加载路径：文件缺失不再补默认，保留旧配置并给出错误。
    @discardableResult
    public func reload() -> ConfigLoadResult {
        ioLock.lock()
        defer { ioLock.unlock() }
        return loadFromDiskLocked(createdDefault: false)
    }

    // MARK: - 保存

    /// 一次保存的结果。发生冲突时，revision 指向本次检查实际看到的磁盘版本。
    public struct SaveResult: Equatable {
        public var saved: Bool
        public var backupURL: URL?
        public var error: String?
        public var conflict: Bool
        public var revision: Revision?

        public init(saved: Bool, backupURL: URL? = nil, error: String? = nil,
                    conflict: Bool = false, revision: Revision? = nil) {
            self.saved = saved
            self.backupURL = backupURL
            self.error = error
            self.conflict = conflict
            self.revision = revision
        }
    }

    public var diskRevision: Revision? { Revision(url: fileURL) }

    public var currentRevision: Revision? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storedFingerprint
    }

    public static let maxBackups = 10

    public var backupDirectory: URL {
        fileURL.deletingLastPathComponent()
            .appendingPathComponent("backups", isDirectory: true)
    }

    /// 保存完整配置：先校验，再备份旧文件，最后原子写 0600。
    /// 备份失败时不写盘，避免「没有备份就覆盖」。
    public func save(_ config: SoulTouchConfig) -> SaveResult {
        save(config, expectedRevision: nil)
    }

    /// nil revision 代表草稿从「文件尚未存在」的状态开始。
    public func save(_ config: SoulTouchConfig, ifUnchangedSince revision: Revision?) -> SaveResult {
        save(config, expectedRevision: .some(revision))
    }

    private func save(_ config: SoulTouchConfig, expectedRevision: Revision??) -> SaveResult {
        ioLock.lock()
        defer { ioLock.unlock() }

        do {
            var candidate = config
            candidate.version = ConfigValidator.supportedVersion
            try ConfigValidator.validate(candidate)

            let data = try SoulTouchConfig.encoder().encode(candidate)
            guard data.count <= Self.maxFileBytes else {
                return SaveResult(
                    saved: false,
                    error: "配置 \(data.count) 字节，超过 \(Self.maxFileBytes) 字节上限"
                )
            }

            return try withWriteLock {
                let observedRevision = Revision(url: fileURL)
                if let expectedRevision, expectedRevision != observedRevision {
                    return SaveResult(saved: false, conflict: true, revision: observedRevision)
                }
                let backup = try backupCurrentFile()
                try PlatformPaths.writeAtomically(data, to: fileURL)
                let revision = Revision(url: fileURL)
                store(ConfigLoadResult(config: candidate, revision: revision))
                setFingerprint(revision)
                rearmFileSourceAfterSave()
                return SaveResult(saved: true, backupURL: backup, revision: revision)
            }
        } catch {
            return SaveResult(saved: false, error: describe(error))
        }
    }

    // MCP 通过 /usr/bin/lockf 取得同一个锁。保留锁文件，两个进程始终锁同一个 inode。
    private func withWriteLock<T>(_ body: () throws -> T) throws -> T {
        try PlatformPaths.ensureDirectory(fileURL.deletingLastPathComponent())
        let fd = open(fileURL.path + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw ConfigError.busy }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try body()
    }

    /// 原子写会替换 inode；保存后重新把文件事件源挂到新文件上，
    /// 否则后续编辑器的原地写不会再触发热重载。
    private func rearmFileSourceAfterSave() {
        guard isWatching() else { return }
        watchQueue.async { [weak self] in
            guard let self, self.isWatching() else { return }
            self.armFileSourceLocked()
        }
    }

    /// 恢复仓库模板。当前文件存在时先备份。
    public func resetToDefault() -> SaveResult {
        save(.example)
    }

    /// 备份由旧到新；目录不存在时返回空数组。
    public func backups() -> [URL] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: backupDirectory.path) else {
            return []
        }
        return names
            .filter { $0.hasPrefix("config.") && $0.hasSuffix(".json") }
            .sorted { Self.backupSortKey($0) < Self.backupSortKey($1) }
            .map { backupDirectory.appendingPathComponent($0) }
    }

    private func backupCurrentFile() throws -> URL? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory) else {
            return nil
        }
        guard !isDirectory.boolValue else {
            throw ConfigError.notRegularFile
        }

        try PlatformPaths.ensureDirectory(backupDirectory)
        _ = chmod(backupDirectory.path, 0o700)

        let stamp = Self.backupStamp()
        var target = backupDirectory.appendingPathComponent("config.\(stamp).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = backupDirectory.appendingPathComponent("config.\(stamp)-\(suffix).json")
            suffix += 1
        }

        do {
            try FileManager.default.copyItem(at: fileURL, to: target)
            _ = chmod(target.path, 0o600)
            try pruneBackups()
            return target
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private func pruneBackups() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: backupDirectory.path)
            .filter { $0.hasPrefix("config.") && $0.hasSuffix(".json") }
            .sorted { Self.backupSortKey($0) < Self.backupSortKey($1) }
            .reversed()
        for name in names.dropFirst(Self.maxBackups) {
            try FileManager.default.removeItem(
                at: backupDirectory.appendingPathComponent(name)
            )
        }
    }

    /// `config.<stamp>[-n].json` 的排序键，与 lib/config.mjs 的 BACKUP_NAME_RE 一致。
    /// 同一毫秒内的碰撞备份带 `-2`、`-3` 后缀，直接按字符串排会把它们排到 base 前面，
    /// 裁剪时可能删掉较新的那份。
    private static let backupNamePattern = try? NSRegularExpression(
        pattern: #"^config\.(\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}-\d{3}Z)(?:-(\d+))?\.json$"#
    )

    private static func backupSortKey(_ name: String) -> (String, Int) {
        guard let pattern = backupNamePattern,
              let match = pattern.firstMatch(
                  in: name,
                  range: NSRange(name.startIndex..<name.endIndex, in: name)
              )
        else {
            return (name, 1)
        }
        var stamp = name
        var index = 1
        if let range = Range(match.range(at: 1), in: name) {
            stamp = String(name[range])
        }
        if let range = Range(match.range(at: 2), in: name), let value = Int(name[range]) {
            index = value
        }
        return (stamp, index)
    }

    private static func backupStamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "-")
    }

    // MARK: - 热加载

    /// 监听配置变化。回调用 200ms 去抖后投递到 `queue`（默认主队列）。
    public func startWatching(
        on queue: DispatchQueue = .main,
        handler: @escaping (ConfigLoadResult) -> Void
    ) {
        watchLock.lock()
        watchHandler = handler
        watchDeliveryQueue = queue
        watching = true
        watchLock.unlock()

        watchQueue.sync {
            teardownLocked()
            armLocked()
            handleWatchEventLocked()
        }
    }

    public func stopWatching() {
        watchLock.lock()
        watching = false
        watchHandler = nil
        watchLock.unlock()

        watchQueue.sync {
            pendingReload?.cancel()
            pendingReload = nil
            teardownLocked()
        }
    }

    deinit {
        pendingReload?.cancel()
        directorySource?.cancel()
        fileSource?.cancel()
    }

    // MARK: - 读取

    private func loadFromDiskLocked(createdDefault: Bool) -> ConfigLoadResult {
        let previous = currentConfig()
        // 先取指纹再读内容：读取期间若文件又变了，下一次事件会因为指纹不同再加载一次。
        let fingerprint = Revision(url: fileURL)
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let type = attributes[.type] as? FileAttributeType, type != .typeRegular {
                throw ConfigError.notRegularFile
            }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            guard size <= Self.maxFileBytes else {
                throw ConfigError.tooLarge(size)
            }

            let data = try Data(contentsOf: fileURL)
            // 只接受当前操作序列格式；无效文件保持原文，不执行迁移。
            let decoded = try SoulTouchConfig.decode(from: data)
            try ConfigValidator.validate(decoded.config)

            let result = ConfigLoadResult(
                config: decoded.config,
                error: nil,
                createdDefault: createdDefault,
                revision: fingerprint
            )
            store(result)
            setFingerprint(fingerprint)
            return result
        } catch {
            let message = "配置：\(describe(error))"
            setError(message)
            setFingerprint(fingerprint)
            return ConfigLoadResult(
                config: previous,
                error: message,
                createdDefault: createdDefault,
                revision: fingerprint
            )
        }
    }

    private func describe(_ error: Error) -> String {
        if let validation = error as? ConfigValidationError {
            return "校验失败（\(validation.path)）：\(validation.message)"
        }
        if error is DecodingError {
            return "JSON 解析失败：\(error.localizedDescription)"
        }
        if let configError = error as? ConfigError {
            return configError.message
        }
        if let cocoa = error as? CocoaError, cocoa.code == .fileReadNoSuchFile {
            return "配置文件不存在（\(fileURL.path)）"
        }
        return error.localizedDescription
    }

    private func store(_ result: ConfigLoadResult) {
        stateLock.lock()
        storedConfig = result.config
        storedError = result.error
        stateLock.unlock()
    }

    private func setError(_ message: String) {
        stateLock.lock()
        storedError = message
        stateLock.unlock()
    }

    private func currentConfig() -> SoulTouchConfig {
        stateLock.lock()
        defer { stateLock.unlock() }
        return storedConfig
    }

    // MARK: - DispatchSource（只允许在 watchQueue 上调用）

    private func armLocked() {
        guard isWatching() else { return }

        do {
            try PlatformPaths.ensureDirectory(fileURL.deletingLastPathComponent())
        } catch {
            // 目录不可用时仍然可以手动 reload；热加载静默降级。
        }

        let directory = fileURL.deletingLastPathComponent()
        let directoryFD = open(directory.path, O_EVTONLY)
        if directoryFD >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: directoryFD,
                eventMask: [.write, .extend, .delete, .rename],
                queue: watchQueue
            )
            source.setEventHandler { [weak self] in
                self?.handleWatchEventLocked()
            }
            source.setCancelHandler {
                close(directoryFD)
            }
            source.resume()
            directorySource = source
        }

        armFileSourceLocked()
    }

    private func armFileSourceLocked() {
        fileSource?.cancel()
        fileSource = nil

        let fd = open(fileURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename],
            queue: watchQueue
        )
        source.setEventHandler { [weak self] in
            self?.handleWatchEventLocked()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        fileSource = source
    }

    private func teardownLocked() {
        directorySource?.cancel()
        directorySource = nil
        fileSource?.cancel()
        fileSource = nil
    }

    private func scheduleReloadLocked() {
        guard isWatching() else { return }

        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isWatching() else { return }

            let result = self.reload()

            self.watchLock.lock()
            let handler = self.watchHandler
            let queue = self.watchDeliveryQueue
            self.watchLock.unlock()
            if let handler {
                queue.async {
                    handler(result)
                }
            }

            // MCP 用 rename 替换配置；事件源会绑在旧 inode 上，重新挂一次。
            self.armFileSourceLocked()
        }
        pendingReload = work
        watchQueue.asyncAfter(
            deadline: .now() + Self.debounceInterval,
            execute: work
        )
    }

    /// runtime.json / state.json / backups 与配置同在支持目录里，目录事件会被
    /// 它们触发。只有配置文件的 inode/size/mtime 真正变化时才重新加载。
    private func handleWatchEventLocked() {
        guard isWatching() else { return }
        stateLock.lock()
        let known = storedFingerprint
        stateLock.unlock()
        guard known != Revision(url: fileURL) else { return }
        scheduleReloadLocked()
    }

    private func setFingerprint(_ fingerprint: Revision?) {
        stateLock.lock()
        storedFingerprint = fingerprint
        stateLock.unlock()
    }

    private func isWatching() -> Bool {
        watchLock.lock()
        defer { watchLock.unlock() }
        return watching
    }

    private enum ConfigError: Error {
        case busy
        case notRegularFile
        case tooLarge(Int)

        var message: String {
            switch self {
            case .busy:
                return "另一处正在保存配置，请重试。"
            case .notRegularFile:
                return "配置路径不是普通文件"
            case .tooLarge(let bytes):
                return "配置文件 \(bytes) 字节，超过 \(ConfigStore.maxFileBytes) 字节上限"
            }
        }
    }

    public struct Revision: Equatable {
        private var inode: UInt64
        private var size: Int
        private var modified: TimeInterval

        init?(url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let type = attributes[.type] as? FileAttributeType,
                  type == .typeRegular else {
                return nil
            }
            inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
            size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        }
    }
}
