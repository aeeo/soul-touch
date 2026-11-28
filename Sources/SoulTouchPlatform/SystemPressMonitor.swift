import AppKit
import CoreGraphics

/// 系统事件的只读观察器；不以原始接触压力推算 Force Click 阶段。
@MainActor
public final class SystemPressMonitor {
    public struct Sample {
        public let stage: Int?
        public let timestamp: Double
        public let scope: String
        public let kind: String
    }
    public var onSample: ((Sample) -> Void)?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var global: Any?
    private var local: Any?
    private let observeAllSources: Bool
    public init(observeAllSources: Bool = false) { self.observeAllSources = observeAllSources }
    deinit {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
    }
    public var canObserveGlobally: Bool { tap != nil }

    @discardableResult
    public func start() -> Bool {
        stop()
        let mask: NSEvent.EventTypeMask = [.pressure, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.consume(event, scope: "global")
        }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.consume(event, scope: "local")
            return event
        }
        // 诊断补充：Quartz 对手势事件的转发与 AppKit 全局监视器不同，单独记录来源。
        // 位值取自公开 NSEvent 类型，仅用于探针，不据此声称全局 pressure 一定可用。
        let kinds: [NSEvent.EventType] = [.gesture, .swipe, .smartMagnify, .quickLook, .pressure]
        let gestureMask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                               eventsOfInterest: gestureMask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<SystemPressMonitor>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                Task { @MainActor in if let tap = monitor.tap { CGEvent.tapEnable(tap: tap, enable: true) } }
            } else if let native = NSEvent(cgEvent: event), native.type == .pressure {
                Task { @MainActor in monitor.consume(native, scope: "quartz(\(type.rawValue))") }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        if let tap {
            tapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            if let tapSource { CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes) }
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return global != nil && local != nil
    }
    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil; tapSource = nil
        if let global { NSEvent.removeMonitor(global) }; global = nil
        if let local { NSEvent.removeMonitor(local) }; local = nil
    }
    private func consume(_ event: NSEvent, scope: String) {
        if event.type == .pressure, tap != nil, !observeAllSources, !scope.hasPrefix("quartz") { return }
        onSample?(Sample(stage: event.type == .pressure ? event.stage : nil,
                         timestamp: event.timestamp, scope: scope, kind: String(describing: event.type)))
    }
}
