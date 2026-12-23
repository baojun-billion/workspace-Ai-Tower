import Foundation

public enum HookInstallStatus: Equatable, Sendable {
    case installed(binaryPath: String)
    case notInstalled
    case binaryMissing(configuredPath: String)

    public var isHealthy: Bool {
        if case .installed = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .installed: return "符箓已敕"
        case .notInstalled: return "尚未挂载"
        case .binaryMissing: return "路径失联"
        }
    }
}

public enum HookInstallerError: Error, LocalizedError, Sendable {
    case invalidSettingsJSON(String)
    case writeFailed(String)
    case backupMissing(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSettingsJSON(let msg): return "无法解析 Claude settings.json: \(msg)"
        case .writeFailed(let msg): return "写入 Claude settings.json 失败: \(msg)"
        case .backupMissing(let path): return "未找到备份文件: \(path)"
        }
    }
}

/// Reversible, idempotent Claude Code hook manager with `.bak` backup and `_managed_by` tags.
public struct HookInstaller: Sendable {
    public static let managedByKey = "_managed_by"
    public static let managedByValue = "qitower"
    public static let managedEvents = ["PermissionRequest", "Notification", "Stop"]

    public let settingsPath: String
    public let backupPath: String

    public init(
        settingsPath: String = QiTowerPaths.claudeSettingsPath,
        backupPath: String = QiTowerPaths.claudeSettingsBackupPath
    ) {
        self.settingsPath = settingsPath
        self.backupPath = backupPath
    }

    /// Resolves the best installed location of `qitower-hook`.
    public static func resolveDefaultHookBinaryPath() -> String {
        let candidates = [
            "/Applications/QiTower.app/Contents/MacOS/qitower-hook",
            "/usr/local/bin/qitower-hook",
            (QiTowerPaths.homeDirectory as NSString).appendingPathComponent(".local/bin/qitower-hook"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/qitower-hook").path
        ]
        let fm = FileManager.default
        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return "/Applications/QiTower.app/Contents/MacOS/qitower-hook"
    }

    public func status() -> HookInstallStatus {
        guard let root = try? loadSettingsDictionary(),
              let hooks = root["hooks"] as? [String: Any] else {
            return .notInstalled
        }

        var foundCommand: String?
        var matchedEvents = 0

        for event in Self.managedEvents {
            guard let groups = hooks[event] as? [[String: Any]] else { continue }
            for group in groups {
                if isManagedGroup(group) {
                    matchedEvents += 1
                    if let innerHooks = group["hooks"] as? [[String: Any]],
                       let cmd = innerHooks.first?["command"] as? String {
                        foundCommand = cmd
                    }
                    break
                }
            }
        }

        guard matchedEvents == Self.managedEvents.count, let cmd = foundCommand else {
            return .notInstalled
        }

        let binaryPath = extractBinaryPath(from: cmd)
        if FileManager.default.isExecutableFile(atPath: binaryPath) {
            return .installed(binaryPath: binaryPath)
        } else {
            return .binaryMissing(configuredPath: binaryPath)
        }
    }

    /// Installs QiTower hooks into `~/.claude/settings.json`, creating a `.bak` backup of the original file
    /// if one does not already exist, and tagging every injected block with `"_managed_by": "qitower"`.
    public func install(hookBinaryPath: String? = nil) throws {
        let resolvedBinary = hookBinaryPath ?? Self.resolveDefaultHookBinaryPath()
        let fm = FileManager.default
        let parentDir = (settingsPath as NSString).deletingLastPathComponent
        if !fm.fileExists(atPath: parentDir) {
            try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
        }

        // Preserve original user settings into `.bak` before first mutation.
        if fm.fileExists(atPath: settingsPath) && !fm.fileExists(atPath: backupPath) {
            let originalData = try Data(contentsOf: URL(fileURLWithPath: settingsPath))
            try originalData.write(to: URL(fileURLWithPath: backupPath), options: .atomic)
        }

        var root = try loadSettingsDictionary()
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]

        let quotedBinary = shellQuoted(resolvedBinary)

        for event in Self.managedEvents {
            var existingGroups = (hooks[event] as? [[String: Any]]) ?? []
            // Strip any previous QiTower-managed entries first for strict idempotency.
            existingGroups.removeAll { isManagedGroup($0) }

            let timeoutSec: Int = (event == "PermissionRequest") ? 50 : 5
            let command = "\(quotedBinary) claude-event \(event)"

            let hookEntry: [String: Any] = [
                "type": "command",
                "command": command,
                "timeout": timeoutSec,
                Self.managedByKey: Self.managedByValue
            ]

            var matcherBlock: [String: Any] = [
                "hooks": [hookEntry],
                Self.managedByKey: Self.managedByValue
            ]
            if event == "PermissionRequest" {
                matcherBlock["matcher"] = "*"
            }

            existingGroups.append(matcherBlock)
            hooks[event] = existingGroups
        }

        root["hooks"] = hooks
        try writeSettingsDictionary(root)
    }

    /// Removes all QiTower-managed hooks cleanly. If `restoreBackup` is true and `.bak` exists,
    /// restores the original pre-install settings file verbatim.
    @discardableResult
    public func uninstall(restoreBackup: Bool = false) throws -> String {
        let fm = FileManager.default

        if restoreBackup {
            if fm.fileExists(atPath: backupPath) {
                let backupData = try Data(contentsOf: URL(fileURLWithPath: backupPath))
                try backupData.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
                try? fm.removeItem(atPath: backupPath)
                return "已从备份恢复原始 Claude settings.json"
            }
            // Fall through to clean tag-based removal if no backup existed (e.g. fresh file).
        }

        guard fm.fileExists(atPath: settingsPath) else {
            return "未检测到 Claude settings.json，无需清理"
        }

        var root = try loadSettingsDictionary()
        guard var hooks = root["hooks"] as? [String: Any] else {
            return "未发现 QiTower 挂载的 Hook"
        }

        var removedCount = 0
        for (eventName, rawValue) in hooks {
            guard var groups = rawValue as? [[String: Any]] else { continue }
            var cleanedGroups: [[String: Any]] = []
            for var group in groups {
                if isManagedGroup(group) {
                    removedCount += 1
                    continue
                }
                if var innerHooks = group["hooks"] as? [[String: Any]] {
                    let before = innerHooks.count
                    innerHooks.removeAll { isManagedEntry($0) }
                    removedCount += (before - innerHooks.count)
                    if innerHooks.isEmpty {
                        continue
                    }
                    group["hooks"] = innerHooks
                }
                cleanedGroups.append(group)
            }
            if cleanedGroups.isEmpty {
                hooks.removeValue(forKey: eventName)
            } else {
                hooks[eventName] = cleanedGroups
            }
        }

        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }

        try writeSettingsDictionary(root)
        return "已移除 \(removedCount) 条由 QiTower 托管的 Hook，保留其余用户配置"
    }

    // MARK: - Helpers

    private func loadSettingsDictionary() throws -> [String: Any] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: settingsPath) else {
            return [:]
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: settingsPath))
        if data.isEmpty {
            return [:]
        }
        let object = try JSONSerialization.jsonObject(with: data, options: [])
        guard let dict = object as? [String: Any] else {
            throw HookInstallerError.invalidSettingsJSON("根节点不是 JSON Object")
        }
        return dict
    }

    private func writeSettingsDictionary(_ dict: [String: Any]) throws {
        let data = try JSONSerialization.data(
            withJSONObject: dict,
            options: [.prettyPrinted, .sortedKeys]
        )
        do {
            try data.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
        } catch {
            throw HookInstallerError.writeFailed(error.localizedDescription)
        }
    }

    private func isManagedGroup(_ group: [String: Any]) -> Bool {
        if let marker = group[Self.managedByKey] as? String, marker == Self.managedByValue {
            return true
        }
        if let innerHooks = group["hooks"] as? [[String: Any]], !innerHooks.isEmpty {
            return innerHooks.allSatisfy { isManagedEntry($0) }
        }
        return false
    }

    private func isManagedEntry(_ entry: [String: Any]) -> Bool {
        if let marker = entry[Self.managedByKey] as? String, marker == Self.managedByValue {
            return true
        }
        if let cmd = entry["command"] as? String, cmd.contains("qitower-hook") {
            return true
        }
        return false
    }

    private func shellQuoted(_ path: String) -> String {
        if path.contains(" ") || path.contains("'") {
            let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
            return "'\(escaped)'"
        }
        return path
    }

    private func extractBinaryPath(from command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("'") {
            let afterFirst = trimmed.dropFirst()
            if let endQuote = afterFirst.firstIndex(of: "'") {
                return String(afterFirst[..<endQuote])
            }
        }
        if trimmed.hasPrefix("\"") {
            let afterFirst = trimmed.dropFirst()
            if let endQuote = afterFirst.firstIndex(of: "\"") {
                return String(afterFirst[..<endQuote])
            }
        }
        return trimmed.components(separatedBy: " ").first ?? trimmed
    }
}
