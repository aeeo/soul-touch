import Foundation
import SoulTouchCore

/// 独立的匿名空间计数文件；显示开关不改变采集，重置会清空累计数据。
public final class SpatialHeatmapStore {
    public let fileURL: URL
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "io.github.aeeo.SoulTouch.heatmap", qos: .utility)
    private var map = SpatialHeatmap()
    private var tracker = SpatialHeatmapTracker()
    private var pending: DispatchWorkItem?
    private var notificationPending = false
    public var onChange: (() -> Void)?
    private var storageError: String?
    private var hasSamples = false
    private var readFailure = false
    public var lastError: String? { lock.lock(); defer { lock.unlock() }; return storageError }
    public init(fileURL suppliedURL: URL? = nil) {
        let fileURL = suppliedURL ?? PlatformPaths.fileURL(environmentKey: "SOULTOUCH_HEATMAP", defaultFileName: "heatmap.json", environment: ProcessInfo.processInfo.environment)
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
                guard ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 2_000_000 else { throw HeatmapError.invalid }
                let loaded = try JSONDecoder().decode(SpatialHeatmap.self, from: Data(contentsOf: fileURL))
                guard loaded.isValid else { throw HeatmapError.invalid }
                map = loaded
                hasSamples = loaded.total > 0
            } catch { readFailure = true; storageError = "热力数据读取失败，可在图例菜单中重置。" }
        }
    }
    public func snapshot() -> SpatialHeatmap { lock.lock(); defer { lock.unlock() }; return map }
    public func record(_ frame: TouchFrame) {
        lock.lock()
        let wasEmpty = !hasSamples
        let changed = tracker.consume(frame, into: &map)
        if changed {
            hasSamples = true
            pending?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.writeSnapshot() }
            pending = item
            queue.asyncAfter(deadline: .now() + 0.5, execute: item)
        }
        lock.unlock()
        if changed { notify(immediate: wasEmpty) }
    }
    private func notify(immediate: Bool = false) {
        lock.lock()
        guard !notificationPending else { lock.unlock(); return }
        notificationPending = true
        lock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediate ? 0 : 0.1)) { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.notificationPending = false; self.lock.unlock()
            self.onChange?()
        }
    }
    public func reset() {
        queue.sync {
            lock.lock(); pending?.cancel(); pending = nil
            map = SpatialHeatmap(); tracker = SpatialHeatmapTracker(); hasSamples = false; readFailure = false; lock.unlock()
            writeSnapshot()
        }
        notify(immediate: true)
    }
    public func flush() { queue.sync { writeSnapshot() } }
    private func writeSnapshot() {
        lock.lock(); pending?.cancel(); pending = nil; let snapshot = map; let mayWrite = !readFailure; lock.unlock()
        guard mayWrite else { return }
        do {
            try PlatformPaths.writeAtomically(try JSONEncoder().encode(snapshot), to: fileURL)
            lock.lock(); let hadError = storageError != nil; storageError = nil; lock.unlock()
            if hadError { notify() }
        } catch {
            lock.lock(); storageError = "热力数据无法保存，请检查支持目录的写入权限。"; lock.unlock()
            notify()
        }
    }
    private enum HeatmapError: Error { case invalid }
}
