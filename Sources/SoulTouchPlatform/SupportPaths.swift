import Darwin
import Foundation

/// 所有支持文件的路径与原子写入。路径规则必须和 `lib/paths.mjs` 保持一致：
/// 默认在 `~/Library/Application Support/soul-touch/`，环境变量按文件覆盖。
enum PlatformPaths {
    static let supportSubdirectory = "Library/Application Support/soul-touch"
    static let configFileName = "config.json"
    static let runtimeFileName = "runtime.json"
    static let stateFileName = "state.json"
    static let lockFileName = "app.lock"

    static func homeDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let home = environment["HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func supportDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        homeDirectory(environment: environment)
            .appendingPathComponent(supportSubdirectory, isDirectory: true)
    }

    /// 支持 `~` 展开；空值视为未覆盖。
    static func expand(_ path: String) -> String {
        NSString(string: path).expandingTildeInPath
    }

    static func fileURL(
        environmentKey: String,
        defaultFileName: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = environment[environmentKey], !override.isEmpty {
            return URL(fileURLWithPath: expand(override))
        }
        return supportDirectory(environment: environment)
            .appendingPathComponent(defaultFileName)
    }

    static func ensureDirectory(
        _ url: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    /// 同目录临时文件 + fsync + rename。调用方负责把目录建好；
    /// 失败时删除临时文件，不留下半截 JSON。
    static func writeAtomically(_ data: Data, to url: URL) throws {
        let fileManager = FileManager.default
        let directory = url.deletingLastPathComponent()
        try ensureDirectory(directory)

        let temporaryURL = directory.appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString).tmp"
        )

        do {
            try data.write(to: temporaryURL, options: [])
            _ = chmod(temporaryURL.path, 0o600)

            let fd = open(temporaryURL.path, O_RDONLY)
            if fd >= 0 {
                fsync(fd)
                close(fd)
            }

            guard rename(temporaryURL.path, url.path) == 0 else {
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(errno),
                    userInfo: [NSFilePathErrorKey: url.path]
                )
            }
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw error
        }
    }
}