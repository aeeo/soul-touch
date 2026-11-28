import Foundation

/// 一个触点的可视化形状。
///
/// 坐标已经换成配置区域使用的「原点左上、y 向下」；长短轴保持驱动给出的数值，
/// 单位按毫米使用（Apple 未文档化，换机型/做绝对面积标定前只作为近似）。
/// 这里只做展示换算，不参与手势识别，也不改变任何触摸状态。
public struct TrackpadContactShape: Identifiable, Equatable {
    public var id: Int32
    public var x: Double
    public var y: Double
    public var majorMillimeters: Double
    public var minorMillimeters: Double
    /// 长轴相对水平方向的旋转，弧度。
    public var angleRadians: Double
    public var pressure: Double
    public var totalPressure: Double
    /// 0 = 未达轻压，1 = 轻压，2 = 重压。
    public var pressureStage: Int
    public var areaSquareMillimeters: Double
    public var regionID: String?

    public init(
        id: Int32,
        x: Double,
        y: Double,
        majorMillimeters: Double = 0,
        minorMillimeters: Double = 0,
        angleRadians: Double = 0,
        pressure: Double = 0,
        totalPressure: Double = 0,
        pressureStage: Int = 0,
        areaSquareMillimeters: Double = 0,
        regionID: String? = nil
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.majorMillimeters = majorMillimeters
        self.minorMillimeters = minorMillimeters
        self.angleRadians = angleRadians
        self.pressure = pressure
        self.totalPressure = totalPressure
        self.pressureStage = pressureStage
        self.areaSquareMillimeters = areaSquareMillimeters
        self.regionID = regionID
    }

    /// Force Touch 或旧机型可能给 0；此时视图退回一个最小圆点。
    public var hasAxes: Bool {
        majorMillimeters > 0 && minorMillimeters > 0
    }
}

/// 一帧可供画布直接渲染的触摸板快照。
public struct TrackpadScene: Equatable {
    public var timestamp: Double
    public var deviceID: Int32
    public var contacts: [TrackpadContactShape]
    public var session: LiveSessionSnapshot?
    /// 质心命中的区域；会话开始后优先使用识别器锁定的区域。
    public var primaryRegionID: String?

    public init(
        timestamp: Double = 0,
        deviceID: Int32 = 0,
        contacts: [TrackpadContactShape] = [],
        session: LiveSessionSnapshot? = nil,
        primaryRegionID: String? = nil
    ) {
        self.timestamp = timestamp
        self.deviceID = deviceID
        self.contacts = contacts
        self.session = session
        self.primaryRegionID = primaryRegionID
    }

    public static let empty = TrackpadScene()

    public var isEmpty: Bool { contacts.isEmpty }
    public var fingerCount: Int { contacts.count }

    public var areaSquareMillimeters: Double {
        contacts.reduce(0) { $0 + $1.areaSquareMillimeters }
    }

    public var maxPressureStage: Int {
        contacts.map(\.pressureStage).max() ?? 0
    }

    public var peakPressure: Double {
        contacts.map(\.pressure).max() ?? 0
    }

    /// 原始帧 + 配置 → 渲染快照。`session` 来自识别器，页面只展示，不重算。
    public static func make(
        frame: TouchFrame,
        trackpad: TrackpadConfig,
        session: LiveSessionSnapshot? = nil
    ) -> TrackpadScene {
        let contacts = frame.contacts
            .filter(\.isTouching)
            .map { contact -> TrackpadContactShape in
                let x = clamp01(Double(contact.x))
                // MultitouchSupport 的 y 向上；配置区域与画布都是 y 向下。
                let y = clamp01(1 - Double(contact.y))
                let major = max(0, Double(contact.majorAxis))
                let minor = max(0, Double(contact.minorAxis))
                let area = major > 0 && minor > 0 ? .pi / 4 * major * minor : 0
                return TrackpadContactShape(
                    id: contact.id,
                    x: x,
                    y: y,
                    majorMillimeters: major,
                    minorMillimeters: minor,
                    // y 已翻转，朝向跟着取负；否则椭圆会沿对角线镜像。
                    angleRadians: -Double(contact.angle),
                    pressure: Double(contact.pressure),
                    totalPressure: Double(contact.totalPressure),
                    pressureStage: trackpad.thresholds.pressureStage(rawPressure: contact.pressure),
                    areaSquareMillimeters: area,
                    regionID: trackpad.region(atX: x, y: y)?.id
                )
            }

        var regionID = session?.region.trimmingCharacters(in: .whitespacesAndNewlines)
        if regionID?.isEmpty != false || regionID == "any" {
            regionID = centroidRegion(contacts, trackpad: trackpad)
        }

        return TrackpadScene(
            timestamp: frame.timestamp,
            deviceID: frame.deviceID,
            contacts: contacts,
            session: session,
            primaryRegionID: regionID
        )
    }

    /// 离屏演示/预览用的合成帧；不依赖硬件。
    public static func demo() -> TrackpadScene {
        let shapes = [
            TrackpadContactShape(
                id: 1, x: 0.37, y: 0.43,
                majorMillimeters: 9.4, minorMillimeters: 7.9, angleRadians: 0.35,
                pressure: 68, totalPressure: 0.58, pressureStage: 1,
                areaSquareMillimeters: area(major: 9.4, minor: 7.9), regionID: "center"
            ),
            TrackpadContactShape(
                id: 2, x: 0.50, y: 0.39,
                majorMillimeters: 10.2, minorMillimeters: 8.1, angleRadians: -0.18,
                pressure: 112, totalPressure: 0.71, pressureStage: 2,
                areaSquareMillimeters: area(major: 10.2, minor: 8.1), regionID: "center"
            ),
            TrackpadContactShape(
                id: 3, x: 0.62, y: 0.45,
                majorMillimeters: 9.0, minorMillimeters: 7.6, angleRadians: 0.52,
                pressure: 54, totalPressure: 0.49, pressureStage: 1,
                areaSquareMillimeters: area(major: 9.0, minor: 7.6), regionID: "center"
            ),
        ]
        return TrackpadScene(
            timestamp: 0,
            deviceID: 0,
            contacts: shapes,
            session: LiveSessionSnapshot(
                fingers: 3,
                region: "center",
                press: .light,
                elapsedMilliseconds: 640,
                consumed: false,
                candidates: ["window-switcher"],
                lastEvent: nil
            ),
            primaryRegionID: "center"
        )
    }

    private static func centroidRegion(
        _ contacts: [TrackpadContactShape],
        trackpad: TrackpadConfig
    ) -> String? {
        guard !contacts.isEmpty else { return nil }
        let x = contacts.reduce(0) { $0 + $1.x } / Double(contacts.count)
        let y = contacts.reduce(0) { $0 + $1.y } / Double(contacts.count)
        return trackpad.region(atX: x, y: y)?.id
    }

    private static func area(major: Double, minor: Double) -> Double {
        .pi / 4 * major * minor
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}

public extension TrackpadThresholds {
    /// 原始压力 → 档位；与手势识别共用同一套阈值，避免面板与引擎各算一份。
    func pressureStage(rawPressure: Float) -> Int {
        let max = Double(max(pressureRawMax, 1))
        let normalized = Double(rawPressure) / max
        if normalized >= pressureHard { return 2 }
        if normalized >= pressureLight { return 1 }
        return 0
    }
}
