import SoulTouchCore
import CMultitouchShim
import Foundation

public struct MultitouchInfo: Equatable {
    public var available: Bool
    public var deviceCount: Int32
    public var error: String?

    public init(available: Bool, deviceCount: Int32, error: String? = nil) {
        self.available = available
        self.deviceCount = deviceCount
        self.error = error
    }
}

/// MultitouchSupport 的 Swift 包装：C 回调线程只负责把原始帧转成 `TouchFrame`，
/// 不做识别、不做 AX、不碰 UI。调用方必须在自己选定的串行队列上喂状态机。
///
/// 生命周期约定：C 侧回调用 `Unmanaged.passUnretained(self)` 传 context，
/// 因此本对象在 `stop()` 之前不能被释放；`stop()` 会先标记不再接收，再注销 C 回调。
public final class MultitouchSource {
    public var onFrame: ((TouchFrame) -> Void)?

    private let lock = NSLock()
    private var active = false
    private var running = false
    private var lastStartError: String?

    public init() {}

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    public var startError: String? {
        lock.lock()
        defer { lock.unlock() }
        return lastStartError
    }

    public static func query() -> MultitouchInfo {
        let available = soultouch_mt_available()
        let count = soultouch_mt_device_count()
        let error = currentError()
        return MultitouchInfo(
            available: available,
            deviceCount: max(0, count),
            error: error.isEmpty ? nil : error
        )
    }

    @discardableResult
    public func start() -> Bool {
        lock.lock()
        if running {
            lock.unlock()
            return true
        }
        guard onFrame != nil else {
            lastStartError = "没有注册帧回调"
            lock.unlock()
            return false
        }
        active = true
        lastStartError = nil
        lock.unlock()

        let code = soultouch_mt_start(
            soulTouchMultitouchFrameCallback,
            Unmanaged.passUnretained(self).toOpaque()
        )

        lock.lock()
        defer { lock.unlock() }
        if code == 0 {
            running = true
            active = true
            return true
        }

        running = false
        active = false
        lastStartError = "启动 MultitouchSupport 失败（\(code)）：\(Self.currentError())"
        return false
    }

    public func stop() {
        lock.lock()
        active = false
        running = false
        lock.unlock()

        // shim 在 soultouch_mt_stop 里先清 g_callback，再 unregister 设备。
        soultouch_mt_stop()
    }

    @discardableResult
    public func restart() -> Bool {
        stop()
        return start()
    }

    deinit {
        stop()
    }

    // MARK: - C 回调

    fileprivate func receive(
        deviceID: Int32,
        fingers: UnsafePointer<SoulTouchFinger>,
        count: Int32,
        timestamp: Double,
        frame: Int32
    ) {
        lock.lock()
        let shouldDeliver = active
        let handler = onFrame
        lock.unlock()

        guard shouldDeliver, let handler else { return }

        var contacts: [TouchContact] = []
        contacts.reserveCapacity(Int(count))
        for index in 0..<Int(count) {
            let finger = fingers[index]
            contacts.append(
                TouchContact(
                    id: finger.identifier,
                    state: finger.state,
                    x: finger.x,
                    y: finger.y,
                    pressure: finger.pressure,
                    totalPressure: finger.total,
                    majorAxis: finger.major_axis,
                    minorAxis: finger.minor_axis,
                    angle: finger.angle
                )
            )
        }

        handler(
            TouchFrame(
                deviceID: deviceID,
                timestamp: timestamp,
                number: frame,
                contacts: contacts
            )
        )
    }

    private static func currentError() -> String {
        guard let pointer = soultouch_mt_last_error() else { return "unknown" }
        return String(cString: pointer)
    }
}

/// 顶层函数才能转成 C 函数指针；不能捕获任何上下文。
private func soulTouchMultitouchFrameCallback(
    _ context: UnsafeMutableRawPointer?,
    _ deviceID: Int32,
    _ fingers: UnsafePointer<SoulTouchFinger>?,
    _ count: Int32,
    _ timestamp: Double,
    _ frame: Int32
) {
    guard let context, let fingers, count > 0 else { return }
    let source = Unmanaged<MultitouchSource>
        .fromOpaque(context)
        .takeUnretainedValue()
    source.receive(
        deviceID: deviceID,
        fingers: fingers,
        count: count,
        timestamp: timestamp,
        frame: frame
    )
}