import Foundation
import Darwin

/// Canonical filesystem layout for QiTower runtime state and IPC socket.
public enum QiTowerPaths {
    public static var homeDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    /// Runtime root directory: ~/.qitower (permissions 0700).
    /// Kept short so the Unix domain socket path stays well below macOS's 104-byte sun_path limit.
    public static var runtimeDirectory: String {
        (homeDirectory as NSString).appendingPathComponent(".qitower")
    }

    public static var socketPath: String {
        (runtimeDirectory as NSString).appendingPathComponent("qitower.sock")
    }

    public static var stateFilePath: String {
        (runtimeDirectory as NSString).appendingPathComponent("state.json")
    }

    public static var claudeDirectory: String {
        (homeDirectory as NSString).appendingPathComponent(".claude")
    }

    public static var claudeSettingsPath: String {
        (claudeDirectory as NSString).appendingPathComponent("settings.json")
    }

    public static var claudeSettingsBackupPath: String {
        (claudeDirectory as NSString).appendingPathComponent("settings.json.qitower.bak")
    }

    public static var claudeProjectsDirectory: String {
        (claudeDirectory as NSString).appendingPathComponent("projects")
    }

    public static var agentCastConfigPath: String {
        if let custom = ProcessInfo.processInfo.environment["AGENT_CAST_CONFIG"],
           !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (custom as NSString).expandingTildeInPath
        }
        return (homeDirectory as NSString).appendingPathComponent(".config/agent-cast/config.json")
    }

    public static var agentCastDirectory: String {
        (agentCastConfigPath as NSString).deletingLastPathComponent
    }

    public static var agentCastStatePath: String {
        (agentCastDirectory as NSString).appendingPathComponent("state.json")
    }

    public static func ensureRuntimeDirectory() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: runtimeDirectory) {
            try fm.createDirectory(
                atPath: runtimeDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
            )
        }
        chmod(runtimeDirectory, 0o700)
    }
}

/// Persisted lightweight state snapshot stored atomically on disk.
public struct QiTowerPersistedState: Codable, Equatable, Sendable {
    public var theme: QiThemeMode
    public var cultivationMode: CultivationMode
    public var awayEvents: [AwayEvent]
    public var frozenProcesses: [FrozenProcessRecord]
    public var pinnedWindowVisible: Bool
    public var pinnedWindowOriginX: Double?
    public var pinnedWindowOriginY: Double?
    public var capsuleEnabled: Bool
    public var updatedAt: Date

    public init(
        theme: QiThemeMode = .xuanYe,
        cultivationMode: CultivationMode = .multiAgent,
        awayEvents: [AwayEvent] = [],
        frozenProcesses: [FrozenProcessRecord] = [],
        pinnedWindowVisible: Bool = false,
        pinnedWindowOriginX: Double? = nil,
        pinnedWindowOriginY: Double? = nil,
        capsuleEnabled: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.theme = theme
        self.cultivationMode = cultivationMode
        self.awayEvents = awayEvents
        self.frozenProcesses = frozenProcesses
        self.pinnedWindowVisible = pinnedWindowVisible
        self.pinnedWindowOriginX = pinnedWindowOriginX
        self.pinnedWindowOriginY = pinnedWindowOriginY
        self.capsuleEnabled = capsuleEnabled
        self.updatedAt = updatedAt
    }
}

/// Thread-safe, atomic JSON persistence for QiTower configuration and runtime state.
public final class StateStore: @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var cachedState: QiTowerPersistedState

    public static let maxAwayEvents = 80

    public init(filePath: String = QiTowerPaths.stateFilePath) {
        self.fileURL = URL(fileURLWithPath: filePath)

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        if let data = try? Data(contentsOf: self.fileURL),
           let loaded = try? dec.decode(QiTowerPersistedState.self, from: data) {
            self.cachedState = loaded
        } else {
            self.cachedState = QiTowerPersistedState()
        }
    }

    public func load() -> QiTowerPersistedState {
        lock.lock()
        defer { lock.unlock() }
        return cachedState
    }

    @discardableResult
    public func update(_ transform: (inout QiTowerPersistedState) -> Void) -> QiTowerPersistedState {
        lock.lock()
        defer { lock.unlock() }

        transform(&cachedState)
        if cachedState.awayEvents.count > Self.maxAwayEvents {
            cachedState.awayEvents = Array(cachedState.awayEvents.prefix(Self.maxAwayEvents))
        }
        cachedState.updatedAt = Date()
        persistLocked()
        return cachedState
    }

    public func save(_ state: QiTowerPersistedState) {
        lock.lock()
        defer { lock.unlock() }
        cachedState = state
        cachedState.updatedAt = Date()
        persistLocked()
    }

    private func persistLocked() {
        let parentDir = fileURL.deletingLastPathComponent().path
        let fm = FileManager.default
        if !fm.fileExists(atPath: parentDir) {
            try? fm.createDirectory(
                atPath: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: Int16(0o700))]
            )
        }
        guard let data = try? encoder.encode(cachedState) else { return }
        try? data.write(to: fileURL, options: .atomic)
        chmod(fileURL.path, 0o600)
    }
}
