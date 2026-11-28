import SoulTouchCore
import Darwin
import Foundation

/// 使用统计的持久化。只在 App 进程内被 GestureCoordinator 写、PanelModel 读。
///
/// - 路径默认 `~/Library/Application Support/soul-touch/usage.json`，可用 `SOULTOUCH_USAGE` 覆盖。
/// - 0600 原子写；失败只记录错误，不影响手势识别。
/// - 30 天保留、每天最多 12 个区域；文件超过 512 KB 视为损坏，不读不写。
public final class UsageStore {
    public static let maximumFileBytes = 512 * 1024
    public static let saveDelay: TimeInterval = 0.5

    public let fileURL: URL

    private let calendar: Calendar
    private let now: () -> Date
    private let lock = NSLock()
    private let saveQueue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.usage",
        qos: .utility
    )
    private var archive: UsageArchive
    private var pendingSave: DispatchWorkItem?
    public private(set) var lastError: String?

    /// 计数变化或保存结果变化时回调（主线程）；显示不等待磁盘写入。
    public var onChange: (() -> Void)?

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        PlatformPaths.fileURL(
            environmentKey: "SOULTOUCH_USAGE",
            defaultFileName: "usage.json",
            environment: environment
        )
    }

    public init(
        fileURL: URL = UsageStore.defaultFileURL(),
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.fileURL = fileURL
        self.calendar = calendar
        self.now = now
        self.archive = .empty
        load()
    }

    public func snapshot() -> UsageArchive {
        lock.lock()
        defer { lock.unlock() }
        return archive
    }

    /// 新触摸会话记一次；同一天同一区域累加。zoneID 为空时忽略。
    public func record(zoneID: String, at date: Date? = nil) {
        let stamp = date ?? now()
        lock.lock()
        let changed = archive.record(zoneID: zoneID, on: stamp, calendar: calendar)
        if changed {
            archive.prune(now: stamp, calendar: calendar)
        }
        lock.unlock()
        guard changed else { return }
        if let onChange { DispatchQueue.main.async { onChange() } }
        scheduleSave()
    }

    /// 同步落盘；测试与退出前调用。失败不抛出，只记 lastError。
    public func flush() {
        lock.lock()
        pendingSave?.cancel()
        pendingSave = nil
        let archive = self.archive
        lock.unlock()
        if archive.days.isEmpty, !FileManager.default.fileExists(atPath: fileURL.path) {
            return
        }
        guard let data = try? Self.encoder.encode(archive) else {
            setError("使用统计编码失败")
            return
        }
        guard data.count <= Self.maximumFileBytes else {
            setError("使用统计超过 \(Self.maximumFileBytes) 字节上限，未写入")
            return
        }
        do {
            try PlatformPaths.writeAtomically(data, to: fileURL)
            _ = chmod(fileURL.path, 0o600)
            lock.lock()
            lastError = nil
            lock.unlock()
            if let onChange {
                DispatchQueue.main.async { onChange() }
            }
        } catch {
            setError("使用统计写入失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 读写

    private func load() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        do {
            let attributes = try fileManager.attributesOfItem(atPath: fileURL.path)
            if let size = attributes[.size] as? NSNumber,
               size.intValue > Self.maximumFileBytes {
                setError("使用统计文件超过 \(Self.maximumFileBytes) 字节，已忽略")
                return
            }
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode(UsageArchive.self, from: data)
            guard let normalized = decoded.normalized(now: now(), calendar: calendar) else {
                setError("使用统计版本未知，已忽略")
                return
            }
            lock.lock()
            archive = normalized
            lock.unlock()
            _ = chmod(fileURL.path, 0o600)
            // 读路径已裁掉超期/超限数据时立即回写，避免旧数据继续留在盘上。
            if normalized != decoded {
                flush()
            }
        } catch {
            setError("使用统计读取失败：\(error.localizedDescription)")
        }
    }

    private func scheduleSave() {
        lock.lock()
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.flush()
        }
        pendingSave = item
        lock.unlock()
        saveQueue.asyncAfter(deadline: .now() + Self.saveDelay, execute: item)
    }

    private func setError(_ message: String) {
        lock.lock()
        lastError = message
        lock.unlock()
        if let onChange { DispatchQueue.main.async { onChange() } }
        FileHandle.standardError.write(Data(("soul-touch usage: \(message)\n").utf8))
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
}