import Darwin
import Foundation

/// 菜单栏 App 的单实例锁：`flock(LOCK_EX | LOCK_NB)` 锁住支持目录里的
/// `app.lock`。进程退出（包括崩溃）时内核自动释放，不需要清理陈旧锁。
public final class ApplicationLock {
    public let fileURL: URL
    private var fileDescriptor: Int32

    private init(fileURL: URL, fileDescriptor: Int32) {
        self.fileURL = fileURL
        self.fileDescriptor = fileDescriptor
    }

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        PlatformPaths.fileURL(
            environmentKey: "SOULTOUCH_LOCK",
            defaultFileName: PlatformPaths.lockFileName,
            environment: environment
        )
    }

    /// 拿不到锁（已有实例在运行）时返回 nil。
    public static func acquire(
        at url: URL = ApplicationLock.defaultFileURL()
    ) -> ApplicationLock? {
        try? PlatformPaths.ensureDirectory(url.deletingLastPathComponent())

        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return nil }

        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }

        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        _ = ftruncate(fd, 0)
        let pidText = "\(getpid())\n"
        _ = pidText.withCString { pointer in
            write(fd, pointer, strlen(pointer))
        }

        return ApplicationLock(fileURL: url, fileDescriptor: fd)
    }

    public func release() {
        guard fileDescriptor >= 0 else { return }
        _ = flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
        fileDescriptor = -1
    }

    deinit {
        release()
    }
}