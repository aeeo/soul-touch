import Foundation

/// 一根按住中的手指。`state` 直接来自 MultitouchSupport：
/// 3 = make touch、4 = touching；其余（1/2/5/6/7）都不参与手势。
public struct TouchContact: Equatable {
    public var id: Int32
    public var state: Int32
    /// 归一化到触控板表面，0..1。
    public var x: Float
    public var y: Float
    /// MultitouchSupport 的逐触点压力与总量。Force Touch 硬件才有意义；
    /// 不支持时通常是 0，调用方必须用实测值判断可用性，不能假定。
    public var pressure: Float
    public var totalPressure: Float
    /// 驱动拟合的接触椭圆，单位按毫米使用；0 表示该机型没有提供。
    public var majorAxis: Float
    public var minorAxis: Float
    /// 长轴相对水平方向的旋转，弧度。
    public var angle: Float

    public init(
        id: Int32,
        state: Int32,
        x: Float,
        y: Float,
        pressure: Float = 0,
        totalPressure: Float = 0,
        majorAxis: Float = 0,
        minorAxis: Float = 0,
        angle: Float = 0
    ) {
        self.id = id
        self.state = state
        self.x = x
        self.y = y
        self.pressure = pressure
        self.totalPressure = totalPressure
        self.majorAxis = majorAxis
        self.minorAxis = minorAxis
        self.angle = angle
    }

    public var isTouching: Bool {
        state == 3 || state == 4
    }
}

/// 一帧触控板原始数据。纯值类型，不依赖任何私有框架。
public struct TouchFrame: Equatable {
    public var deviceID: Int32
    /// MultitouchSupport 的时间戳，单位秒。
    public var timestamp: Double
    public var number: Int32
    public var contacts: [TouchContact]

    public init(deviceID: Int32, timestamp: Double, number: Int32, contacts: [TouchContact]) {
        self.deviceID = deviceID
        self.timestamp = timestamp
        self.number = number
        self.contacts = contacts
    }

    public var touchingContacts: [TouchContact] {
        contacts.filter(\.isTouching)
    }
}