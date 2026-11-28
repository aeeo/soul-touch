import Foundation

/// 最近使用窗口的持久化列表。只存 `pid:windowID`，不存标题等隐私内容。
///
/// 文件默认在 `~/Library/Application Support/soul-touch/state.json`，
/// 可用环境变量 `SOULTOUCH_STATE` 覆盖。写失败不崩溃，内存中的顺序仍然有效。
public final class MRUStore {
    public static let maxEntries = 500

    public let fileURL: URL
    private var entries: [String]

    public init(fileURL: URL = MRUStore.defaultFileURL()) {
        self.fileURL = fileURL
        self.entries = Self.read(fileURL).mru
    }

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = environment["SOULTOUCH_STATE"], !override.isEmpty {
            return URL(fileURLWithPath: NSString(string: override).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/soul-touch/state.json")
    }

    /// 当前顺序，最近的在前。
    public var keys: [String] {
        entries
    }

    /// 从磁盘重新载入；文件损坏时视为空列表。
    @discardableResult
    public func load() -> [String] {
        entries = Self.read(fileURL).mru
        return entries
    }

    /// 标记一个窗口为最近使用：移到队首、去重、裁剪到上限并落盘。
    public func note(pid: Int32, windowID: UInt32) {
        let key = "\(pid):\(windowID)"
        entries.removeAll { $0 == key }
        entries.insert(key, at: 0)
        trim()
        persist()
    }

    /// 丢弃不在 `validKeys` 里的条目（重复 key 只留最靠前的一条）。
    public func prune(validKeys: Set<String>) {
        var seen = Set<String>()
        entries = entries.filter { validKeys.contains($0) && seen.insert($0).inserted }
        trim()
        persist()
    }

    private func trim() {
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
    }

    // MARK: - JSON

    private struct State: Codable {
        var schema: Int
        var mru: [String]

        init(schema: Int = 1, mru: [String] = []) {
            self.schema = schema
            self.mru = mru
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            schema = try container.decodeIfPresent(Int.self, forKey: .schema) ?? 1
            mru = try container.decodeIfPresent([String].self, forKey: .mru) ?? []
        }
    }

    private static func read(_ url: URL) -> State {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(State.self, from: data) else {
            return State()
        }
        var seen = Set<String>()
        var mru: [String] = []
        for key in state.mru where seen.insert(key).inserted {
            mru.append(key)
        }
        return State(schema: 1, mru: Array(mru.prefix(maxEntries)))
    }

    private func persist() {
        let state = State(schema: 1, mru: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(state) else { return }

        let fileManager = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        let temporaryURL = directory.appendingPathComponent(".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp")

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: temporaryURL, options: .atomic)
            if fileManager.fileExists(atPath: fileURL.path) {
                _ = try fileManager.replaceItemAt(fileURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: fileURL)
            }
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
        }
    }
}