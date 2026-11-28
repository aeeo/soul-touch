import Foundation

/// 菜单栏 App 的 stderr 日志。runtime.json 只保留结构化状态与最近事件，
/// 原始诊断仍写终端，方便 `open` 后从 Console / 终端观察。
enum AppLog {
    private static let lock = NSLock()

    static func info(_ message: String) {
        write(level: "info", message)
    }

    static func warn(_ message: String) {
        write(level: "warn", message)
    }

    static func error(_ message: String) {
        write(level: "error", message)
    }

    private static func write(level: String, _ message: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = "[\(formatter.string(from: Date()))] \(level): \(message)\n"
        lock.lock()
        FileHandle.standardError.write(Data(line.utf8))
        lock.unlock()
    }
}