import SoulTouchCore
import Foundation

// MARK: - 快照模型（字段名与 `soul-touch/mcp/tools.mjs` 的读取逻辑对齐）

public struct RuntimePermissions: Codable, Equatable {
    public var accessibility: Bool
    public var screenRecording: Bool

    public init(accessibility: Bool, screenRecording: Bool) {
        self.accessibility = accessibility
        self.screenRecording = screenRecording
    }
}

public struct RuntimeConfigState: Codable, Equatable {
    public var path: String
    public var valid: Bool
    public var error: String?

    public init(path: String, valid: Bool, error: String? = nil) {
        self.path = path
        self.valid = valid
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case valid
        case error
    }

    /// 显式编码 null，保证 `config{path,valid,error}` 三个字段始终存在。
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(valid, forKey: .valid)
        try container.encode(error, forKey: .error)
    }
}

public struct RuntimeSwitcherState: Codable, Equatable {
    public var visible: Bool

    public init(visible: Bool) {
        self.visible = visible
    }
}

public struct RuntimeGesturesState: Codable, Equatable {
    public var enabled: Bool

    public init(enabled: Bool) {
        self.enabled = enabled
    }
}

public struct RuntimeEventLevel: RawRepresentable, Codable, Equatable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let info = RuntimeEventLevel(rawValue: "info")
    public static let warning = RuntimeEventLevel(rawValue: "warning")
    public static let error = RuntimeEventLevel(rawValue: "error")
    public static let unsupported = RuntimeEventLevel(rawValue: "unsupported")
}

public struct RuntimeEvent: Codable, Equatable {
    public var at: String
    public var level: String
    public var message: String

    public init(at: String, level: RuntimeEventLevel, message: String) {
        self.at = at
        self.level = level.rawValue
        self.message = message
    }
}

public struct RuntimeActivation: Codable, Equatable {
    public var windowID: UInt32
    public var pid: Int32
    public var appName: String
    public var title: String
    public var success: Bool
    public var attempts: Int
    public var message: String
    public var at: String

    public init(
        windowID: UInt32,
        pid: Int32,
        appName: String,
        title: String,
        success: Bool,
        attempts: Int,
        message: String,
        at: String
    ) {
        self.windowID = windowID
        self.pid = pid
        self.appName = appName
        self.title = title
        self.success = success
        self.attempts = attempts
        self.message = message
        self.at = at
    }
}

/// 滚动抑制的三种状态：用户是否打开、tap 是否装上、当前是否真的在吞。
public struct RuntimeScrollGuardState: Codable, Equatable {
    public var configured: Bool
    public var installed: Bool
    public var active: Bool

    public init(configured: Bool, installed: Bool, active: Bool) {
        self.configured = configured
        self.installed = installed
        self.active = active
    }
}

/// App 实际采用的系统手势快照与评估（runtimeEffective）。
/// MCP 自己再算一份是独立诊断，两者不能互相冒充。
public struct RuntimeSystemConflicts: Codable, Equatable {
    public var report: SystemConflictReport
    public var scrollGuard: RuntimeScrollGuardState
    public var appRunning: Bool

    public init(report: SystemConflictReport, scrollGuard: RuntimeScrollGuardState, appRunning: Bool = true) {
        self.report = report
        self.scrollGuard = scrollGuard
        self.appRunning = appRunning
    }
}

public struct RuntimeSnapshot: Codable, Equatable {
    public var schema: Int
    public var pid: Int32
    public var version: String
    public var startedAt: String
    public var updatedAt: String
    public var permissions: RuntimePermissions
    public var devices: Int32
    public var config: RuntimeConfigState
    public var switcher: RuntimeSwitcherState
    public var gestures: RuntimeGesturesState
    public var lastError: String?
    public var lastUnsupported: String?
    public var lastActivation: RuntimeActivation?
    public var events: [RuntimeEvent]
    public var systemConflicts: RuntimeSystemConflicts?

    public init(
        schema: Int = 1,
        pid: Int32,
        version: String,
        startedAt: String,
        updatedAt: String,
        permissions: RuntimePermissions,
        devices: Int32,
        config: RuntimeConfigState,
        switcher: RuntimeSwitcherState,
        gestures: RuntimeGesturesState,
        lastError: String? = nil,
        lastUnsupported: String? = nil,
        lastActivation: RuntimeActivation? = nil,
        events: [RuntimeEvent] = [],
        systemConflicts: RuntimeSystemConflicts? = nil
    ) {
        self.schema = schema
        self.pid = pid
        self.version = version
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.permissions = permissions
        self.devices = devices
        self.config = config
        self.switcher = switcher
        self.gestures = gestures
        self.lastError = lastError
        self.lastUnsupported = lastUnsupported
        self.lastActivation = lastActivation
        self.events = events
        self.systemConflicts = systemConflicts
    }

    private enum CodingKeys: String, CodingKey {
        case schema
        case pid
        case version
        case startedAt
        case updatedAt
        case permissions
        case devices
        case config
        case switcher
        case gestures
        case lastError
        case lastUnsupported
        case lastActivation
        case events
        case systemConflicts
    }

    /// 必填字段即使为空也写 null/[]，MCP 读到的键集合稳定。
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schema, forKey: .schema)
        try container.encode(pid, forKey: .pid)
        try container.encode(version, forKey: .version)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(permissions, forKey: .permissions)
        try container.encode(devices, forKey: .devices)
        try container.encode(config, forKey: .config)
        try container.encode(switcher, forKey: .switcher)
        try container.encode(gestures, forKey: .gestures)
        try container.encode(lastError, forKey: .lastError)
        try container.encode(lastUnsupported, forKey: .lastUnsupported)
        try container.encode(lastActivation, forKey: .lastActivation)
        try container.encode(events, forKey: .events)
        try container.encode(systemConflicts, forKey: .systemConflicts)
    }
}

// MARK: - 写入器

/// `runtime.json` 的唯一写入方。每次启动 / 权限变化 / 配置变化 / 切换器
/// 显示或关闭 / 错误都整体重写（同目录临时文件 + rename），MCP 永远读到完整 JSON。
public final class RuntimeStatus {
    public static let maxEvents = 20

    public let fileURL: URL

    private let lock = NSLock()
    private let writeLock = NSLock()
    private var state: RuntimeSnapshot

    public init(
        fileURL: URL = RuntimeStatus.defaultFileURL(),
        pid: Int32 = getpid(),
        version: String = SoulTouchCore.version,
        startedAt: Date = Date()
    ) {
        self.fileURL = fileURL
        let now = Self.timestamp(startedAt)
        self.state = RuntimeSnapshot(
            pid: pid,
            version: version,
            startedAt: now,
            updatedAt: now,
            permissions: RuntimePermissions(accessibility: false, screenRecording: false),
            devices: 0,
            config: RuntimeConfigState(path: "", valid: false),
            switcher: RuntimeSwitcherState(visible: false),
            gestures: RuntimeGesturesState(enabled: true)
        )
    }

    public static func defaultFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        PlatformPaths.fileURL(
            environmentKey: "SOULTOUCH_RUNTIME",
            defaultFileName: PlatformPaths.runtimeFileName,
            environment: environment
        )
    }

    public var snapshot: RuntimeSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    public var lastError: String? {
        snapshot.lastError
    }

    // MARK: - 生命周期与状态更新

    public func writeStartup(
        configPath: String,
        configValid: Bool,
        configError: String?,
        permissions: PermissionStatus,
        devices: Int32,
        gesturesEnabled: Bool
    ) {
        mutate { state in
            state.config = RuntimeConfigState(
                path: configPath,
                valid: configValid,
                error: configError
            )
            state.permissions = RuntimePermissions(
                accessibility: permissions.accessibility,
                screenRecording: permissions.screenRecording
            )
            state.devices = devices
            state.gestures.enabled = gesturesEnabled
            state.switcher.visible = false
            if let configError {
                state.lastError = configError
            }
            Self.appendEvent(
                &state,
                level: .info,
                message: "SoulTouch 启动（pid \(state.pid)）"
            )
        }
        write()
    }

    public func updatePermissions(_ permissions: PermissionStatus) {
        mutate { state in
            state.permissions = RuntimePermissions(
                accessibility: permissions.accessibility,
                screenRecording: permissions.screenRecording
            )
            if permissions.accessibility,
               state.lastError?.hasPrefix("辅助功能") == true {
                state.lastError = nil
            }
        }
        write()
    }

    public func updateDevices(_ count: Int32) {
        mutate { state in
            state.devices = count
        }
        write()
    }

    public func updateConfig(path: String, valid: Bool, error: String?) {
        mutate { state in
            state.config = RuntimeConfigState(path: path, valid: valid, error: error)
            if !valid, let error {
                state.lastError = error
            } else if state.lastError?.hasPrefix("配置") == true {
                state.lastError = nil
            }
        }
        write()
    }

    public func setSwitcherVisible(_ visible: Bool) {
        mutate { state in
            state.switcher.visible = visible
        }
        write()
    }

    /// App 侧实际生效的冲突评估；MCP 从 runtime.json 读取它，与自己的独立诊断分开显示。
    public func updateSystemConflicts(_ report: SystemConflictReport, scrollGuard: RuntimeScrollGuardState) {
        mutate { state in
            state.systemConflicts = RuntimeSystemConflicts(report: report, scrollGuard: scrollGuard)
        }
        write()
    }

    public func setGesturesEnabled(_ enabled: Bool) {
        mutate { state in
            state.gestures.enabled = enabled
        }
        write()
    }

    public func recordEvent(_ message: String, level: RuntimeEventLevel = .info) {
        mutate { state in
            Self.appendEvent(&state, level: level, message: message)
        }
        write()
    }

    public func recordError(_ message: String?) {
        mutate { state in
            state.lastError = message
            if let message {
                Self.appendEvent(&state, level: .error, message: message)
            }
        }
        write()
    }

    public func recordUnsupported(_ message: String) {
        mutate { state in
            state.lastUnsupported = message
            Self.appendEvent(&state, level: .unsupported, message: message)
        }
        write()
    }

    public func recordActivation(window: WindowItem, result: ActivationResult) {
        let at = Self.timestamp()
        mutate { state in
            state.lastActivation = RuntimeActivation(
                windowID: window.id,
                pid: window.pid,
                appName: window.appName,
                title: window.title,
                success: result.success,
                attempts: result.attempts,
                message: result.message,
                at: at
            )
            if result.success {
                if state.lastError?.hasPrefix("激活窗口") == true {
                    state.lastError = nil
                }
                Self.appendEvent(
                    &state,
                    level: .info,
                    message: "已激活窗口 \(window.id)（\(window.appName)）"
                )
            } else {
                let message = "激活窗口 \(window.id) 失败：\(result.message)"
                state.lastError = message
                Self.appendEvent(&state, level: .error, message: message)
            }
        }
        write()
    }

    // MARK: - 写入

    public func write() {
        writeLock.lock()
        defer { writeLock.unlock() }

        lock.lock()
        state.updatedAt = Self.timestamp()
        let data: Data?
        do {
            data = try Self.encoder().encode(state)
        } catch {
            data = nil
            Self.report("runtime.json 编码失败：\(error.localizedDescription)")
        }
        lock.unlock()

        guard let data else { return }
        do {
            try PlatformPaths.writeAtomically(data, to: fileURL)
        } catch {
            Self.report("runtime.json 写入失败（\(fileURL.path)）：\(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    private func mutate(_ body: (inout RuntimeSnapshot) -> Void) {
        lock.lock()
        body(&state)
        lock.unlock()
    }

    private static func appendEvent(
        _ state: inout RuntimeSnapshot,
        level: RuntimeEventLevel,
        message: String
    ) {
        state.events.append(
            RuntimeEvent(at: timestamp(), level: level, message: message)
        )
        if state.events.count > maxEvents {
            state.events.removeFirst(state.events.count - maxEvents)
        }
    }

    private static func timestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private static func report(_ message: String) {
        FileHandle.standardError.write(Data(("runtime: " + message + "\n").utf8))
    }
}