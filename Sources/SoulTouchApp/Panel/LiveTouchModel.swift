import SoulTouchCore
import AppKit
import QuartzCore
import SwiftUI

/// 实时触摸叠加层的数据源。
///
/// 只由实时 Canvas 观察，30/60/120 帧的发布不会带着整块面板重算。
/// 帧率由 display link 决定：按窗口所在屏幕的最大刷新率申请（本机 60，ProMotion 120），
/// 没有新帧且轨迹已经过期时让 link 自己暂停，空转不烧 CPU。
@MainActor
final class LiveTouchModel: ObservableObject {
    struct Frame: Equatable {
        var scene: TrackpadScene = .empty
        /// 由旧到新；每项是一帧的触点快照。
        var trail: [[TrackpadContactShape]] = []
        /// 仅在 `SOULTOUCH_PANEL_FPS=1` 时填值。
        var fps: Double?
    }

    static let trailDuration: Double = 0.18
    private static let idleTimeout: CFTimeInterval = 0.5

    @Published private(set) var frame = Frame()

    /// 最近一次投递、还没被 display link 取走的场景。
    private var pending: TrackpadScene?
    /// 只放非空帧；用主线程到达时间做过期，抬指空帧不再留一条永不过期的尾巴。
    private var trail: [(arrival: CFTimeInterval, contacts: [TrackpadContactShape])] = []
    private var lastSceneAt: CFTimeInterval = 0
    private var isPreview = false

    private let showsFPS = ProcessInfo.processInfo.environment["SOULTOUCH_PANEL_FPS"] == "1"
    private var publishTimes: [CFTimeInterval] = []
    private var fps: Double?

    /// 由 DisplayLinkHost 注入；有新帧时把暂停的 link 叫醒。
    fileprivate var requestFrame: (() -> Void)?

    // MARK: - 输入

    /// Coordinator 在主线程投递；只暂存，等 display link 按屏幕节奏取帧。
    func update(_ scene: TrackpadScene) {
        isPreview = false
        pending = scene
        lastSceneAt = CACurrentMediaTime()
        requestFrame?()
    }

    /// 离屏渲染/预览：直接放一帧，不走 display link，也不会被空闲清理掉。
    func showPreview(_ scene: TrackpadScene) {
        isPreview = true
        pending = nil
        trail = scene.contacts.isEmpty ? [] : [(CACurrentMediaTime(), scene.contacts)]
        frame = Frame(scene: scene, trail: trail.map(\.contacts), fps: nil)
        requestFrame?()
    }

    func reset() {
        isPreview = false
        pending = nil
        trail.removeAll()
        publishTimes.removeAll()
        fps = nil
        frame = Frame()
    }

    // MARK: - Display link 回调

    /// 返回 false 表示没有东西要画，宿主可以把 link 暂停。
    func tick() -> Bool {
        let now = CACurrentMediaTime()

        if let scene = pending {
            pending = nil
            if !scene.contacts.isEmpty {
                trail.append((now, scene.contacts))
            }
            trimTrail(now: now)
            publish(scene: scene)
            // 空帧只在还有轨迹要淡出时继续跑；否则立刻让 link 暂停。
            return !(scene.contacts.isEmpty && trail.isEmpty)
        }

        if isPreview {
            return false
        }

        if !frame.scene.isEmpty, now - lastSceneAt > Self.idleTimeout {
            // 抬指末帧丢了：清空触点，允许轨迹自然淡出。
            trail.removeAll()
            publish(scene: .empty)
            return false
        }

        guard !trail.isEmpty else {
            if !frame.trail.isEmpty {
                frame = Frame(scene: frame.scene, trail: [], fps: frame.fps)
            }
            return false
        }

        trimTrail(now: now)
        if trail.isEmpty {
            if !frame.scene.isEmpty || !frame.trail.isEmpty {
                frame = Frame(scene: frame.scene, trail: [], fps: frame.fps)
            }
            return !frame.scene.isEmpty
        }
        if frame.trail.count != trail.count {
            frame = Frame(scene: frame.scene, trail: trail.map(\.contacts), fps: frame.fps)
        }
        return true
    }

    // MARK: - 内部

    private func trimTrail(now: CFTimeInterval) {
        let cutoff = now - Self.trailDuration
        trail.removeAll { $0.arrival < cutoff }
    }

    private func publish(scene: TrackpadScene) {
        fps = showsFPS ? updateFPS() : nil
        frame = Frame(scene: scene, trail: trail.map(\.contacts), fps: fps)
    }

    private func updateFPS() -> Double? {
        let now = CACurrentMediaTime()
        publishTimes.append(now)
        publishTimes.removeAll { now - $0 > 1.0 }
        guard publishTimes.count >= 2,
              let first = publishTimes.first,
              now - first > 0.2
        else { return fps }
        return Double(publishTimes.count - 1) / (now - first)
    }
}

// MARK: - Display link 宿主

/// 一块 1×1 的透明视图，负责创建绑定到窗口屏幕的 CADisplayLink。
///
/// macOS 14+ 的 CADisplayLink 支持 `preferredFrameRateRange`；这里按窗口所在屏幕的
/// `maximumFramesPerSecond` 申请 30…max，60Hz 屏跑 60，ProMotion 屏跑 120，系统仍可自适应降帧。
struct DisplayLinkHost: NSViewRepresentable {
    let model: LiveTouchModel

    func makeNSView(context: Context) -> DisplayLinkHostView {
        let view = DisplayLinkHostView()
        view.model = model
        return view
    }

    func updateNSView(_ nsView: DisplayLinkHostView, context: Context) {
        nsView.model = model
    }

    static func dismantleNSView(_ nsView: DisplayLinkHostView, coordinator: ()) {
        nsView.stop()
    }
}

@MainActor
final class DisplayLinkHostView: NSView {
    weak var model: LiveTouchModel?
    private var link: CADisplayLink?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil, let model else { return }

        let link = displayLink(target: self, selector: #selector(tick))
        let maximum = Float(window?.screen?.maximumFramesPerSecond ?? 60)
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: min(30, maximum),
            maximum: maximum,
            preferred: maximum
        )
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        model.requestFrame = { [weak link] in
            link?.isPaused = false
        }
        self.link = link
    }

    @objc private func tick() {
        guard let model, let link else { return }
        if !model.tick() {
            link.isPaused = true
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        model?.requestFrame = nil
    }
}