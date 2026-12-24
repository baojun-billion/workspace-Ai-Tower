import Foundation
import Darwin

/// Read-only observer for `agent-cast` (~/.config/agent-cast/{config.json,state.json})
/// plus ultra-light Git working-tree delta summarization for Away Chronicle and active agents.
///
/// Strictly read-only: never acquires `.cast.lock` or modifies `agent-cast` files.
/// `agent-cast` writes atomically via `os.replace()`, so plain reads always see consistent JSON.
public final class AgentCastWatcher: @unchecked Sendable {
    private let watchQueue = DispatchQueue(label: "com.qitower.agentcast.fswatch", qos: .utility)
    private let lock = NSLock()
    private var dirSource: DispatchSourceFileSystemObject?
    private var debounceItem: DispatchWorkItem?
    private var onChange: (@Sendable () -> Void)?

    private static let canonicalScenes: [(id: String, title: String)] = [
        ("work", "派活"),
        ("check", "审改动"),
        ("review", "看方案"),
        ("plan", "出方案"),
        ("ask", "随便问")
    ]

    public init() {}

    deinit {
        stopWatching()
    }

    // MARK: - Kernel Directory Watcher (0% Idle CPU)

    public func startWatching(
        directory: String = QiTowerPaths.agentCastDirectory,
        onChange: @escaping @Sendable () -> Void
    ) {
        lock.lock()
        defer { lock.unlock() }
        stopWatchingLocked()
        self.onChange = onChange

        let fd = open(directory, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: watchQueue
        )
        source.setEventHandler { [weak self] in
            self?.scheduleDebouncedNotify()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        dirSource = source
    }

    public func stopWatching() {
        lock.lock()
        defer { lock.unlock() }
        stopWatchingLocked()
    }

    private func stopWatchingLocked() {
        debounceItem?.cancel()
        debounceItem = nil
        dirSource?.cancel()
        dirSource = nil
    }

    private func scheduleDebouncedNotify() {
        lock.lock()
        debounceItem?.cancel()
        let callback = onChange
        let item = DispatchWorkItem { callback?() }
        debounceItem = item
        lock.unlock()
        watchQueue.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    // MARK: - Read-Only Config & Runtime State Loader

    public static func defaultCooldownSeconds() -> TimeInterval {
        if let raw = ProcessInfo.processInfo.environment["AGENT_CAST_RETRY_COOLDOWN"],
           let parsed = Double(raw), parsed >= 0 {
            return parsed
        }
        return 300.0
    }

    public func loadSnapshot(
        configPath: String = QiTowerPaths.agentCastConfigPath,
        statePath: String = QiTowerPaths.agentCastStatePath,
        cooldownSeconds: TimeInterval = AgentCastWatcher.defaultCooldownSeconds(),
        now: Date = Date()
    ) -> AgentCastSnapshot {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configPath),
              let configData = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let configRoot = try? JSONSerialization.jsonObject(with: configData) as? [String: Any] else {
            return AgentCastSnapshot(isConfigured: false, configPath: configPath, updatedAt: now)
        }

        let membersRaw = configRoot["members"] as? [String: Any] ?? [:]
        let testedRaw = configRoot["tested"] as? [String: Any] ?? [:]
        let scenesRaw = configRoot["scenes"] as? [String: Any] ?? [:]

        // Parse runtime state.json (rounds + failed cooldowns) if present.
        var roundsMap: [String: Int] = [:]
        var failedMap: [String: [String: Any]] = [:]
        if fm.fileExists(atPath: statePath),
           let stateData = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
           let stateRoot = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any] {
            if let rDict = stateRoot["rounds"] as? [String: Any] {
                for (k, v) in rDict {
                    if let num = v as? Int {
                        roundsMap[k] = num
                    } else if let dbl = v as? Double {
                        roundsMap[k] = Int(dbl)
                    }
                }
            }
            if let fDict = stateRoot["failed"] as? [String: Any] {
                for (k, v) in fDict {
                    if let entry = v as? [String: Any] {
                        failedMap[k] = entry
                    }
                }
            }
        }

        // Build member list with health + cooldown status.
        var members: [AgentCastMemberStatus] = []
        for (name, rawVal) in membersRaw {
            guard let mDict = rawVal as? [String: Any] else { continue }
            let kind = (mDict["kind"] as? String) ?? "acp"
            let shortName = ((mDict["short"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? name
            let label = ((mDict["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? shortName
            let model = (mDict["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let effort = (mDict["effort"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            let testEntry = testedRaw[name] as? [String: Any]
            let answersOK = testEntry?["answers"] as? Bool
            let writesOK = testEntry?["writes"] as? Bool
            let testWhy = (testEntry?["why"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            var failReason: String? = testWhy
            var failedAt: Date? = nil
            var inCooldown = false
            var remainingSec = 0

            if let failEntry = failedMap[name] {
                if let why = failEntry["why"] as? String, !why.isEmpty {
                    failReason = why
                }
                if let ts = failEntry["at"] as? Double {
                    let date = Date(timeIntervalSince1970: ts)
                    failedAt = date
                    let elapsed = now.timeIntervalSince(date)
                    if cooldownSeconds > 0 && elapsed >= 0 && elapsed < cooldownSeconds {
                        inCooldown = true
                        remainingSec = Int((cooldownSeconds - elapsed).rounded(.up))
                    }
                }
            }

            members.append(
                AgentCastMemberStatus(
                    name: name,
                    shortName: shortName,
                    label: label,
                    kind: kind,
                    model: model,
                    effort: effort,
                    answersOK: answersOK,
                    writesOK: writesOK,
                    lastFailureReason: failReason,
                    failedAt: failedAt,
                    isInCooldown: inCooldown,
                    cooldownRemainingSeconds: remainingSec
                )
            )
        }

        // Cooling/failed members float first so anomalies are immediately visible.
        members.sort { lhs, rhs in
            if lhs.isInCooldown != rhs.isInCooldown {
                return lhs.isInCooldown && !rhs.isInCooldown
            }
            return lhs.name.lowercased() < rhs.name.lowercased()
        }

        // Build scene routing overrides in canonical order.
        var sceneRoutes: [AgentCastSceneRoute] = []
        var seenScenes = Set<String>()
        for spec in Self.canonicalScenes {
            if let sDict = scenesRaw[spec.id] as? [String: Any],
               let order = sDict["order"] as? [String], !order.isEmpty {
                sceneRoutes.append(AgentCastSceneRoute(scene: spec.id, title: spec.title, memberOrder: order))
                seenScenes.insert(spec.id)
            }
        }
        for (sceneId, rawVal) in scenesRaw where !seenScenes.contains(sceneId) {
            if let sDict = rawVal as? [String: Any],
               let order = sDict["order"] as? [String], !order.isEmpty {
                sceneRoutes.append(AgentCastSceneRoute(scene: sceneId, title: sceneId, memberOrder: order))
            }
        }

        // Build active/recent round counters (highest rounds first).
        let rounds = roundsMap
            .filter { $0.value > 0 }
            .map { AgentCastRoundRecord(sessionKey: $0.key, roundNumber: $0.value) }
            .sorted { lhs, rhs in
                if lhs.roundNumber != rhs.roundNumber {
                    return lhs.roundNumber > rhs.roundNumber
                }
                return lhs.sessionKey < rhs.sessionKey
            }

        return AgentCastSnapshot(
            isConfigured: true,
            configPath: configPath,
            members: members,
            sceneRoutes: sceneRoutes,
            rounds: rounds,
            updatedAt: now
        )
    }
}

// MARK: - Lightweight Git Workspace Delta Summary (Inspired by agent-cast snapshot/touched)

/// Ultra-light, short-timeout, cached read-only `git diff --shortstat` helper so active agents
/// and Away Chronicle completions surface concrete code deltas (e.g. `3 文件 +84/-12`).
public final class GitWorkspaceStat: @unchecked Sendable {
    private struct CacheEntry {
        let summary: String?
        let sampledAt: Date
    }

    private let lock = NSLock()
    private var cache: [String: CacheEntry] = [:]
    private let ttlSeconds: TimeInterval = 10.0

    public init() {}

    public func shortSummary(forDirectory dir: String) -> String? {
        let trimmed = dir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "/" else { return nil }
        let std = (trimmed as NSString).standardizingPath

        lock.lock()
        if let entry = cache[std], Date().timeIntervalSince(entry.sampledAt) < ttlSeconds {
            lock.unlock()
            return entry.summary
        }
        lock.unlock()

        let computed = computeShortSummary(directory: std)

        lock.lock()
        if cache.count > 32 {
            cache.removeAll()
        }
        cache[std] = CacheEntry(summary: computed, sampledAt: Date())
        lock.unlock()

        return computed
    }

    private func computeShortSummary(directory: String) -> String? {
        guard FileManager.default.fileExists(atPath: directory) else { return nil }

        // Check quick diff against HEAD; fast no-op on non-git dirs.
        if let diffOut = runGit(args: ["-C", directory, "diff", "--shortstat", "HEAD"]),
           let formatted = Self.parseGitShortStat(diffOut) {
            return formatted
        }

        // Fallback: count untracked / staged entries via porcelain.
        if let statusOut = runGit(args: ["-C", directory, "status", "--porcelain"]) {
            let lines = statusOut.split(separator: "\n", omittingEmptySubsequences: true)
            if !lines.isEmpty {
                return "\(lines.count) 处未提交改动"
            }
        }
        return nil
    }

    /// Parses `git diff --shortstat` output like ` 3 files changed, 84 insertions(+), 12 deletions(-)`
    /// into compact Chinese badge `3 文件 +84/-12`.
    public static func parseGitShortStat(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let files = firstIntMatch(pattern: #"(\d+)\s+files?\s+changed"#, in: trimmed)
        let ins = firstIntMatch(pattern: #"(\d+)\s+insertions?\(\+\)"#, in: trimmed) ?? 0
        let del = firstIntMatch(pattern: #"(\d+)\s+deletions?\(-\)"#, in: trimmed) ?? 0

        guard let fileCount = files, fileCount > 0 else { return nil }
        return "\(fileCount) 文件 +\(ins)/-\(del)"
    }

    private static func firstIntMatch(pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[range])
    }

    private func runGit(args: [String]) -> String? {
        let gitBin = "/usr/bin/git"
        guard FileManager.default.isExecutableFile(atPath: gitBin) else { return nil }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: gitBin)
        proc.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return nil
        }

        // Strict 350ms ceiling so slow network mounts or huge repos never block UI telemetry.
        let deadline = Date().addingTimeInterval(0.35)
        while proc.isRunning && Date() < deadline {
            usleep(10_000)
        }
        if proc.isRunning {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }
}
