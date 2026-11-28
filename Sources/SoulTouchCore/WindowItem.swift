import Foundation

/// 一个可切换的窗口。纯值类型，不依赖 AppKit / AX，方便在测试里构造。
public struct WindowItem: Equatable, Codable, Sendable {
    /// CGWindowID。
    public var id: UInt32
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    public var title: String
    public var isMinimized: Bool
    public var isOnScreen: Bool

    public init(
        id: UInt32,
        pid: Int32,
        appName: String,
        bundleID: String? = nil,
        title: String,
        isMinimized: Bool = false,
        isOnScreen: Bool = true
    ) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.isMinimized = isMinimized
        self.isOnScreen = isOnScreen
    }
}

/// 窗口顺序的纯逻辑。输入顺序即 CGWindowList 的前后顺序（front-to-back）。
public enum WindowOrdering {
    /// MRU 里保存的稳定 key。
    public static func key(_ window: WindowItem) -> String {
        "\(window.pid):\(window.id)"
    }

    /// 按 switcher scope 排序。
    ///
    /// - `appFirst`：当前 App 的窗口在前（focused 第一，然后 MRU，再按输入顺序），
    ///   其他 App 的窗口在后（按 MRU，再按输入顺序）。
    /// - `space`：focused 第一，然后 MRU，再按输入顺序。
    /// - `appOnly`：只保留当前 App 的窗口，顺序同 `appFirst` 的当前 App 分组。
    ///
    /// 按 `pid:windowID` 去重且不丢窗口；MRU 中不存在或重复的 key 被忽略。
    public static func order(
        _ windows: [WindowItem],
        frontmostPID: Int32,
        focusedWindowID: UInt32?,
        mruKeys: [String],
        scope: SwitcherScope
    ) -> [WindowItem] {
        var seen = Set<String>()
        var unique: [WindowItem] = []
        unique.reserveCapacity(windows.count)
        for window in windows where seen.insert(key(window)).inserted {
            unique.append(window)
        }

        var mruRank: [String: Int] = [:]
        for mruKey in mruKeys where mruRank[mruKey] == nil {
            mruRank[mruKey] = mruRank.count
        }

        func ordered(_ indexed: [(offset: Int, element: WindowItem)], focusedFirst: Bool) -> [WindowItem] {
            indexed
                .sorted { lhs, rhs in
                    let lhsFocused = focusedFirst && lhs.element.id == focusedWindowID
                    let rhsFocused = focusedFirst && rhs.element.id == focusedWindowID
                    if lhsFocused != rhsFocused {
                        return lhsFocused
                    }
                    let lhsRank = mruRank[key(lhs.element)] ?? Int.max
                    let rhsRank = mruRank[key(rhs.element)] ?? Int.max
                    if lhsRank != rhsRank {
                        return lhsRank < rhsRank
                    }
                    return lhs.offset < rhs.offset
                }
                .map(\.element)
        }

        let indexed = Array(unique.enumerated()).map { (offset: $0.offset, element: $0.element) }
        switch scope {
        case .appFirst:
            let front = indexed.filter { $0.element.pid == frontmostPID }
            let rest = indexed.filter { $0.element.pid != frontmostPID }
            return ordered(front, focusedFirst: true) + ordered(rest, focusedFirst: false)
        case .space:
            return ordered(indexed, focusedFirst: true)
        case .appOnly:
            return ordered(indexed.filter { $0.element.pid == frontmostPID }, focusedFirst: true)
        }
    }
}