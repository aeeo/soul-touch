import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// 可注入的窗口截图来源，便于在单测里替换成 mock。
public protocol ThumbnailProviding {
    func capture(windowID: CGWindowID, maxWidth: CGFloat) async -> NSImage?
}

/// ScreenCaptureKit 实现：只抓目标 CGWindowID 对应的单个窗口。
public final class ScreenCaptureThumbnailProvider: ThumbnailProviding {
    public init() {}

    public func capture(windowID: CGWindowID, maxWidth: CGFloat) async -> NSImage? {
        if Task.isCancelled { return nil }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                return nil
            }

            let selfPID = ProcessInfo.processInfo.processIdentifier
            guard window.owningApplication?.processID != selfPID else { return nil }
            guard window.windowLayer == 0 else { return nil }

            let frame = window.frame
            guard frame.width >= 100, frame.height >= 80 else { return nil }
            let width = min(maxWidth, frame.width)
            let height = width * frame.height / frame.width
            guard width >= 1, height >= 1 else { return nil }

            let filter = SCContentFilter(desktopIndependentWindow: window)
            let configuration = SCStreamConfiguration()
            configuration.width = Int(width.rounded())
            configuration.height = Int(height.rounded())
            configuration.scalesToFit = true
            configuration.preservesAspectRatio = true
            configuration.ignoreShadowsSingleWindow = true
            configuration.showsCursor = false
            configuration.captureResolution = .best

            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
            if Task.isCancelled { return nil }

            return NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
        } catch {
            return nil
        }
    }
}

/// 屏幕录制缩略图服务：内存缓存 + TTL + 并发上限 + 可取消。
///
/// 缓存命中的 completion 在调用 `request` 的队列上同步回调；异步抓图的
/// completion 在内部串行队列上回调，调用方需要自己 hop 到主线程。
public final class ThumbnailService {
    public typealias Completion = (CGWindowID, NSImage) -> Void

    private struct CacheEntry {
        let image: NSImage
        let storedAt: TimeInterval
    }

    private let provider: ThumbnailProviding
    private let maxConcurrent: Int
    private let cacheTTL: TimeInterval
    private let maxWidth: CGFloat
    private let isScreenRecordingAuthorized: () -> Bool
    private let requestScreenRecordingAccess: () -> Bool
    private let now: () -> TimeInterval

    private let stateQueue = DispatchQueue(
        label: "io.github.aeeo.SoulTouch.thumbnail-service"
    )
    private let permissionLock = NSLock()
    private var hasRequestedAccess = false
    private var didLogPermissionFailure = false

    private var cache: [CGWindowID: CacheEntry] = [:]
    private var pending: [CGWindowID] = []
    private var running: [UUID: Task<Void, Never>] = [:]
    private var completion: Completion?
    private var generation = 0

    public init(
        provider: ThumbnailProviding = ScreenCaptureThumbnailProvider(),
        maxConcurrent: Int = 3,
        cacheTTL: TimeInterval = 30,
        maxWidth: CGFloat = 640,
        isScreenRecordingAuthorized: @escaping () -> Bool = {
            CGPreflightScreenCaptureAccess()
        },
        requestScreenRecordingAccess: @escaping () -> Bool = {
            CGRequestScreenCaptureAccess()
        },
        now: @escaping () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        }
    ) {
        self.provider = provider
        self.maxConcurrent = max(1, maxConcurrent)
        self.cacheTTL = cacheTTL
        self.maxWidth = maxWidth
        self.isScreenRecordingAuthorized = isScreenRecordingAuthorized
        self.requestScreenRecordingAccess = requestScreenRecordingAccess
        self.now = now
    }

    /// 请求一组窗口的缩略图。缓存命中立即回调；未命中异步抓图。
    /// 同一时间最多 `maxConcurrent` 个抓取任务。
    public func request(windowIDs: [CGWindowID], completion: @escaping Completion) {
        guard ensureScreenRecordingPermission() else { return }

        let uniqueIDs = Array(Set(windowIDs)).sorted()
        var cacheHits: [(CGWindowID, NSImage)] = []

        stateQueue.sync {
            self.completion = completion
            for windowID in uniqueIDs {
                if let image = self.cachedImageLocked(windowID) {
                    cacheHits.append((windowID, image))
                } else if !self.pending.contains(windowID) {
                    self.pending.append(windowID)
                }
            }
            self.pumpLocked()
        }

        for (windowID, image) in cacheHits {
            completion(windowID, image)
        }
    }

    /// 面板关闭时调用：清空排队任务、取消在途任务，并抑制旧回调。
    /// 已完成的内存缓存保留，供下次打开复用。
    public func cancelPending() {
        stateQueue.sync {
            self.generation += 1
            self.pending.removeAll()
            self.completion = nil
            for task in self.running.values {
                task.cancel()
            }
        }
    }

    // MARK: - Permission

    private func ensureScreenRecordingPermission() -> Bool {
        if isScreenRecordingAuthorized() { return true }

        permissionLock.lock()
        let shouldRequest = !hasRequestedAccess
        hasRequestedAccess = true
        let shouldLog = !didLogPermissionFailure
        didLogPermissionFailure = true
        permissionLock.unlock()

        if shouldRequest {
            // 不在面板打开路径上阻塞；系统授权弹窗异步触发一次。
            let requestAccess = requestScreenRecordingAccess
            DispatchQueue.main.async {
                _ = requestAccess()
            }
        }

        if shouldLog {
            log(
                "屏幕录制未授权：缩略图保持占位图。请在系统设置 → 隐私与安全性 → 屏幕录制中授权；"
                    + "如刚授权仍抓不到，请重新打开面板或重启 SoulTouch。"
            )
        }
        return false
    }

    // MARK: - Queue / cache（stateQueue 独占）

    private func pumpLocked() {
        guard completion != nil else { return }

        while running.count < maxConcurrent, !pending.isEmpty {
            let windowID = pending.removeFirst()
            let token = UUID()
            let taskGeneration = generation
            let task = Task { [weak self] in
                guard let self else { return }
                if Task.isCancelled {
                    self.finish(
                        token: token,
                        windowID: windowID,
                        image: nil,
                        generation: taskGeneration
                    )
                    return
                }
                let image = await self.provider.capture(
                    windowID: windowID,
                    maxWidth: self.maxWidth
                )
                self.finish(
                    token: token,
                    windowID: windowID,
                    image: image,
                    generation: taskGeneration
                )
            }
            running[token] = task
        }
    }

    private func finish(
        token: UUID,
        windowID: CGWindowID,
        image: NSImage?,
        generation: Int
    ) {
        stateQueue.async {
            self.running.removeValue(forKey: token)

            guard generation == self.generation else {
                self.pumpLocked()
                return
            }

            if let image {
                self.cache[windowID] = CacheEntry(image: image, storedAt: self.now())
                self.completion?(windowID, image)
            }
            self.pumpLocked()
        }
    }

    private func cachedImageLocked(_ windowID: CGWindowID) -> NSImage? {
        guard let entry = cache[windowID] else { return nil }
        if now() - entry.storedAt <= cacheTTL {
            return entry.image
        }
        cache.removeValue(forKey: windowID)
        return nil
    }

    private func log(_ message: String) {
        FileHandle.standardError.write(Data(("thumbnail: " + message + "\n").utf8))
    }
}
