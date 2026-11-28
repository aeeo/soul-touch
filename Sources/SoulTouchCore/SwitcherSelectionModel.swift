import Foundation

/// 连续滚动位置到卡片下标的映射。`progress` 是手势识别器给出的轴向毫米 / 步长，
/// 左滑为负、右滑为正；这里只保存小数位置，不依赖 AppKit，可单独测试。
public struct SwitcherSelectionModel {
    /// 非 wrap 时夹在 0...count-1；wrap 时允许越界，由 index 做正模。
    public private(set) var position: Double
    public private(set) var lastProgress: Double

    private var count: Int
    private var wrap: Bool

    public init(position: Double = 0, lastProgress: Double = 0) {
        self.position = position
        self.lastProgress = lastProgress
        self.count = 0
        self.wrap = false
    }

    /// 用累计进度更新位置，返回当前整数下标。
    /// 边界外继续同向滑动时每帧重锚 lastProgress，丢掉 overshoot；反向 0.2 格会立刻回移。
    @discardableResult
    public mutating func update(progress: Double, count: Int, wrap: Bool) -> Int {
        guard count > 0 else {
            self.count = 0
            self.wrap = wrap
            position = 0
            lastProgress = progress
            return 0
        }

        self.count = count
        self.wrap = wrap

        let delta = progress - lastProgress
        if wrap {
            // 不夹边界；position 可以越界，index 用正模映射。
            position -= delta
        } else {
            let target = position - delta
            if target < 0 {
                position = 0
            } else if target > Double(count - 1) {
                position = Double(count - 1)
            } else {
                position = target
            }
        }
        lastProgress = progress
        return index
    }

    /// 四舍五入后的卡片下标；wrap 时做正模。
    public var index: Int {
        guard count > 0 else { return 0 }
        let rounded = Int(position.rounded())
        guard wrap else {
            return min(max(rounded, 0), count - 1)
        }
        let value = rounded % count
        return value >= 0 ? value : value + count
    }
}