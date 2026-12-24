import Foundation
import Darwin

/// Read-only tail-scan summary of a recent Claude Code JSONL transcript under ~/.claude/projects.
public struct ClaudeSessionSummary: Equatable, Sendable {
    public let sessionId: String
    public let workingDirectory: String
    public let latestActivity: String
    public let modifiedAt: Date
    public let filePath: String
}

/// Zero-fork process scanner using Darwin `libproc` + read-only `~/.claude/projects` tail scanner
/// + PID-verified `SIGSTOP` / `SIGCONT` soft freeze ("定身术").
public final class SessionWatcher: @unchecked Sendable {
    /// Darwin BSD `SSTOP` process status constant (`<sys/proc.h>`).
    private static let darwinStatusStopped: UInt32 = 4

    private let gitStat = GitWorkspaceStat()

    /// Keywords identifying AI Agents (aligned with agent-cast's 15+ CLI ecosystem), local LLM runtimes, and orchestrators.
    private static let agentMatchers: [(token: String, title: String)] = [
        ("cast.py", "agent-cast 调度"),
        ("claude", "Claude Code"),
        ("codex", "Codex CLI"),
        ("dsh", "DeepSeek Harness"),
        ("gemini", "Gemini CLI"),
        ("grok", "Grok Build"),
        ("opencode", "OpenCode"),
        ("hermes", "Hermes Agent"),
        ("openclaw", "OpenClaw"),
        ("zcode", "ZCode"),
        ("codebuddy", "CodeBuddy"),
        ("qwen", "Qwen Code"),
        ("kimi", "Kimi Code"),
        ("mcode", "MiniMax Code"),
        ("pi-acp", "pi-acp"),
        ("aider", "Aider"),
        ("goose", "Goose"),
        ("ollama", "Ollama"),
        ("mlx_lm", "MLX Server"),
        ("comfyui", "ComfyUI"),
        ("n8n", "n8n")
    ]

    public init() {}

    // MARK: - Zero-Fork Process Scanning (libproc)

    /// Enumerates live user-owned processes via `proc_listpids` + `proc_pidinfo` (zero fork/exec).
    public func scanAgentProcesses(
        waitingSessionIds: Set<String> = [],
        includeGitStats: Bool = true
    ) -> [AgentProcessInfo] {
        let allProcs = listCurrentUserProcesses()
        let claudeSessions = tailScanClaudeProjects(maxFiles: 12)
        let sessionByCwd = Dictionary(
            claudeSessions.map { (normalizePath($0.workingDirectory), $0) },
            uniquingKeysWith: { first, second in
                first.modifiedAt >= second.modifiedAt ? first : second
            }
        )

        // Track active `agent-cast` (`cast.py`) dispatcher PIDs so child CLI processes get tagged clearly.
        let castParentPids: Set<Int32> = Set(
            allProcs.compactMap { raw -> Int32? in
                let combined = "\(raw.name) \(raw.argsPreview)".lowercased()
                return combined.contains("cast.py") ? raw.pid : nil
            }
        )

        let selfPid = getpid()
        var results: [AgentProcessInfo] = []

        for raw in allProcs {
            if raw.pid == selfPid { continue }
            guard let baseTitle = matchAgentTitle(raw: raw) else { continue }

            let isCastChild = castParentPids.contains(raw.ppid) && baseTitle != "agent-cast 调度"
            let displayTitle = isCastChild ? "cast -> \(baseTitle)" : baseTitle

            let normalizedCwd = normalizePath(raw.cwd)
            let matchedSession = sessionByCwd[normalizedCwd]

            let isStopped = (raw.status == Self.darwinStatusStopped)
            let state: AgentRunState
            if isStopped {
                state = .frozen
            } else if let sid = matchedSession?.sessionId, waitingSessionIds.contains(sid) {
                state = .waitingApproval
            } else {
                state = .active
            }

            let activityText: String?
            if baseTitle == "agent-cast 调度" {
                activityText = extractAgentCastSceneHint(from: raw.argsPreview) ?? "多模型派发调度中"
            } else if isCastChild {
                activityText = matchedSession?.latestActivity ?? "由 agent-cast 派发执行中"
            } else {
                activityText = matchedSession?.latestActivity
            }

            let gitSummary = includeGitStats ? gitStat.shortSummary(forDirectory: raw.cwd) : nil

            results.append(
                AgentProcessInfo(
                    pid: raw.pid,
                    ppid: raw.ppid,
                    name: raw.name,
                    displayTitle: displayTitle,
                    executablePath: raw.path,
                    workingDirectory: raw.cwd,
                    rssBytes: raw.rssBytes,
                    startTimeSec: raw.startTimeSec,
                    isFrozen: isStopped,
                    state: state,
                    latestActivity: activityText,
                    sessionId: matchedSession?.sessionId,
                    gitDiffSummary: gitSummary
                )
            )
        }

        // Sort: waitingApproval -> frozen -> active, then higher RSS first.
        return results.sorted { lhs, rhs in
            if lhs.state != rhs.state {
                return rank(lhs.state) < rank(rhs.state)
            }
            return lhs.rssBytes > rhs.rssBytes
        }
    }

    /// Scans all live user-owned processes (used by AutoDiscoveryEngine for MCP process audits).
    public func scanAllUserProcesses() -> [RawProcessRecord] {
        listCurrentUserProcesses()
    }

    // MARK: - Soft Freeze (SIGSTOP) & Thaw (SIGCONT)

    /// Freezes a target process with `SIGSTOP` after verifying UID and process start timestamp
    /// to guarantee we never signal a recycled PID.
    @discardableResult
    public func freezeProcess(pid: Int32, expectedStartTimeSec: UInt64) -> Bool {
        guard verifyProcessOwnership(pid: pid, expectedStartTimeSec: expectedStartTimeSec) else {
            return false
        }
        return kill(pid, SIGSTOP) == 0
    }

    /// Thaws a frozen process with `SIGCONT` after verifying UID and process start timestamp.
    @discardableResult
    public func thawProcess(pid: Int32, expectedStartTimeSec: UInt64) -> Bool {
        guard verifyProcessOwnership(pid: pid, expectedStartTimeSec: expectedStartTimeSec) else {
            return false
        }
        return kill(pid, SIGCONT) == 0
    }

    /// Safety helper called on app quit / uninstall: unfreezes all QiTower-frozen PIDs.
    @discardableResult
    public func thawAll(_ records: [FrozenProcessRecord]) -> Int {
        var thawed = 0
        for rec in records {
            if thawProcess(pid: rec.pid, expectedStartTimeSec: rec.startTimeSec) {
                thawed += 1
            }
        }
        return thawed
    }

    // MARK: - Read-Only Tail Scan of ~/.claude/projects

    /// Scans only the last `tailBytes` (default 32 KB) of recently modified `~/.claude/projects/**/*.jsonl` files.
    /// Strictly read-only — never mutates or locks Claude Code transcripts.
    public func tailScanClaudeProjects(
        projectsDirectory: String = QiTowerPaths.claudeProjectsDirectory,
        maxFiles: Int = 10,
        tailBytes: UInt64 = 32_768
    ) -> [ClaudeSessionSummary] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: projectsDirectory) else { return [] }

        let rootURL = URL(fileURLWithPath: projectsDirectory, isDirectory: true)
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let cutoff = Date().addingTimeInterval(-6 * 3600)
        var candidates: [(url: URL, modified: Date)] = []

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate,
                  modDate >= cutoff else {
                continue
            }
            candidates.append((fileURL, modDate))
        }

        candidates.sort { $0.modified > $1.modified }

        var summaries: [ClaudeSessionSummary] = []
        for candidate in candidates.prefix(maxFiles) {
            if let summary = parseClaudeTranscriptTail(
                url: candidate.url,
                modifiedAt: candidate.modified,
                tailBytes: tailBytes
            ) {
                summaries.append(summary)
            }
        }
        return summaries
    }

    private func parseClaudeTranscriptTail(
        url: URL,
        modifiedAt: Date,
        tailBytes: UInt64
    ) -> ClaudeSessionSummary? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
            let offset = fileSize > tailBytes ? (fileSize - tailBytes) : 0
            try handle.seek(toOffset: offset)
        } catch {
            return nil
        }

        guard let chunk = try? handle.readToEnd(),
              let text = String(data: chunk, encoding: .utf8) else {
            return nil
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var foundSessionId = url.deletingPathExtension().lastPathComponent
        var foundCwd = ""
        var foundActivity = ""

        for line in lines.reversed() {
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                continue
            }
            if foundCwd.isEmpty, let cwd = obj["cwd"] as? String, !cwd.isEmpty {
                foundCwd = cwd
            }
            if let sid = obj["sessionId"] as? String, !sid.isEmpty {
                foundSessionId = sid
            }
            if foundActivity.isEmpty {
                foundActivity = extractActivitySnippet(from: obj)
            }
            if !foundCwd.isEmpty && !foundActivity.isEmpty {
                break
            }
        }

        guard !foundCwd.isEmpty || !foundActivity.isEmpty else { return nil }

        return ClaudeSessionSummary(
            sessionId: foundSessionId,
            workingDirectory: foundCwd,
            latestActivity: foundActivity.isEmpty ? "会话活跃中" : foundActivity,
            modifiedAt: modifiedAt,
            filePath: url.path
        )
    }

    private func extractActivitySnippet(from obj: [String: Any]) -> String {
        if let message = obj["message"] as? [String: Any] {
            if let content = message["content"] as? [[String: Any]] {
                for block in content.reversed() {
                    if let type = block["type"] as? String, type == "tool_use",
                       let name = block["name"] as? String {
                        return "调用工具: \(name)"
                    }
                    if let type = block["type"] as? String, type == "text",
                       let text = block["text"] as? String {
                        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "\n", with: " ")
                        if !cleaned.isEmpty {
                            return String(cleaned.prefix(56))
                        }
                    }
                }
            } else if let text = message["content"] as? String {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                if !cleaned.isEmpty {
                    return String(cleaned.prefix(56))
                }
            }
        }
        if let type = obj["type"] as? String, !type.isEmpty {
            return "事件: \(type)"
        }
        return ""
    }

    // MARK: - Low-Level Darwin libproc + sysctl Helpers

    public struct RawProcessRecord: Sendable {
        public let pid: Int32
        public let ppid: Int32
        public let name: String
        public let path: String
        public let cwd: String
        public let argsPreview: String
        public let rssBytes: UInt64
        public let status: UInt32
        public let startTimeSec: UInt64
    }

    private func listCurrentUserProcesses() -> [RawProcessRecord] {
        let currentUID = getuid()

        let bytesNeeded = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bytesNeeded > 0 else { return [] }

        let capacity = Int(bytesNeeded) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesWritten = proc_listpids(
            UInt32(PROC_ALL_PIDS),
            0,
            &pids,
            Int32(capacity * MemoryLayout<pid_t>.stride)
        )
        guard bytesWritten > 0 else { return [] }

        let count = Int(bytesWritten) / MemoryLayout<pid_t>.stride
        var records: [RawProcessRecord] = []
        records.reserveCapacity(min(count, 128))

        for idx in 0..<count {
            let pid = pids[idx]
            guard pid > 0 else { continue }

            var taskInfo = proc_taskallinfo()
            let taskSize = Int32(MemoryLayout<proc_taskallinfo>.stride)
            let got = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskInfo, taskSize)
            guard got == taskSize else { continue }
            guard taskInfo.pbsd.pbi_uid == currentUID else { continue }

            let name = extractCString(from: taskInfo.pbsd.pbi_name)
                .ifEmpty(extractCString(from: taskInfo.pbsd.pbi_comm))
            let execPath = readProcessPath(pid: pid)
            let lowerName = name.lowercased()
            let lowerPath = execPath.lowercased()

            // Only fetch CWD and KERN_PROCARGS2 for plausible CLI/runtime/AI processes
            // to keep CPU usage negligible.
            let isInteresting = isPlausibleRuntimeOrAgent(name: lowerName, path: lowerPath)
            let cwd = isInteresting ? readProcessCWD(pid: pid) : ""
            let argsPreview = isInteresting ? readProcessArgs(pid: pid) : ""

            records.append(
                RawProcessRecord(
                    pid: pid,
                    ppid: Int32(taskInfo.pbsd.pbi_ppid),
                    name: name,
                    path: execPath,
                    cwd: cwd,
                    argsPreview: argsPreview,
                    rssBytes: taskInfo.ptinfo.pti_resident_size,
                    status: taskInfo.pbsd.pbi_status,
                    startTimeSec: taskInfo.pbsd.pbi_start_tvsec
                )
            )
        }
        return records
    }

    private func verifyProcessOwnership(pid: Int32, expectedStartTimeSec: UInt64) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        var taskInfo = proc_taskallinfo()
        let taskSize = Int32(MemoryLayout<proc_taskallinfo>.stride)
        let got = proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &taskInfo, taskSize)
        guard got == taskSize else { return false }
        return taskInfo.pbsd.pbi_uid == getuid() && taskInfo.pbsd.pbi_start_tvsec == expectedStartTimeSec
    }

    private func readProcessPath(pid: Int32) -> String {
        let maxLen = Int(MAXPATHLEN) * 4
        var buffer = [CChar](repeating: 0, count: maxLen)
        let rc = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard rc > 0 else { return "" }
        return String(cString: buffer)
    }

    private func readProcessCWD(pid: Int32) -> String {
        var vnodeInfo = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let got = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnodeInfo, size)
        guard got == size else { return "" }
        return extractCString(from: vnodeInfo.pvi_cdir.vip_path)
    }

    private func readProcessArgs(pid: Int32) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return ""
        }
        let cappedSize = min(size, 16_384)
        var buffer = [UInt8](repeating: 0, count: cappedSize)
        var actualSize = cappedSize
        guard sysctl(&mib, 3, &buffer, &actualSize, nil, 0) == 0,
              actualSize > MemoryLayout<Int32>.size else {
            return ""
        }

        let argc = buffer.withUnsafeBytes { ptr in
            ptr.load(as: Int32.self)
        }
        guard argc > 0, argc < 128 else { return "" }

        var offset = MemoryLayout<Int32>.size
        // Skip exec_path C-string
        while offset < actualSize && buffer[offset] != 0 { offset += 1 }
        // Skip null padding after exec_path
        while offset < actualSize && buffer[offset] == 0 { offset += 1 }

        var args: [String] = []
        args.reserveCapacity(Int(min(argc, 8)))
        var parsed: Int32 = 0
        while offset < actualSize && parsed < min(argc, 8) {
            let start = offset
            while offset < actualSize && buffer[offset] != 0 { offset += 1 }
            if offset > start {
                let slice = buffer[start..<offset]
                if let str = String(bytes: slice, encoding: .utf8) {
                    args.append(str)
                }
            }
            offset += 1
            parsed += 1
        }
        return args.joined(separator: " ")
    }

    private func isPlausibleRuntimeOrAgent(name: String, path: String) -> Bool {
        let hints = [
            "claude", "codex", "aider", "opencode", "openclaw", "goose",
            "ollama", "node", "bun", "deno", "python", "uv", "npx", "mlx", "n8n", "comfy",
            "gemini", "grok", "hermes", "zcode", "codebuddy", "qwen", "kimi", "mcode", "pi-acp", "dsh"
        ]
        for hint in hints {
            if name.contains(hint) || path.contains(hint) {
                return true
            }
        }
        return false
    }

    private func matchAgentTitle(raw: RawProcessRecord) -> String? {
        let combined = "\(raw.name) \(raw.path) \(raw.argsPreview)".lowercased()
        // Exclude QiTower itself and short-lived hook binary.
        if combined.contains("qitower") { return nil }

        let baseName = raw.name.lowercased()
        let execBase = URL(fileURLWithPath: raw.path).lastPathComponent.lowercased()
        let argTokens = Set(
            raw.argsPreview.lowercased()
                .split(whereSeparator: { $0 == " " || $0 == "/" || $0 == "\t" })
                .map(String.init)
        )

        let strictBoundaryTokens: Set<String> = ["dsh", "grok", "qwen", "kimi", "mcode", "zcode"]

        for matcher in Self.agentMatchers {
            let matched: Bool
            if strictBoundaryTokens.contains(matcher.token) {
                matched = (baseName == matcher.token || execBase == matcher.token || argTokens.contains(matcher.token))
            } else {
                matched = combined.contains(matcher.token)
            }
            if matched {
                // Avoid matching generic Desktop app renderer helpers when CLI is preferred,
                // while still surfacing dedicated runtimes.
                if matcher.token == "claude" && combined.contains("claude.app/contents/frameworks") {
                    continue
                }
                return matcher.title
            }
        }
        return nil
    }

    private func extractAgentCastSceneHint(from argsPreview: String) -> String? {
        let tokens = argsPreview.lowercased().split(separator: " ").map(String.init)
        let sceneLabels: [String: String] = [
            "plan": "出方案",
            "review": "看方案",
            "work": "派活执行",
            "check": "审改动",
            "ask": "跨模型咨询"
        ]
        for token in tokens {
            if let label = sceneLabels[token] {
                return "agent-cast · \(label)"
            }
        }
        return nil
    }

    private func extractCString<T>(from tuple: T) -> String {
        let maxBytes = MemoryLayout<T>.size
        return withUnsafePointer(to: tuple) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxBytes) { cStr in
                let length = strnlen(cStr, maxBytes)
                let rawBytes = UnsafeBufferPointer(
                    start: UnsafeRawPointer(cStr).assumingMemoryBound(to: UInt8.self),
                    count: length
                )
                return String(decoding: rawBytes, as: UTF8.self)
            }
        }
    }

    private func normalizePath(_ path: String) -> String {
        if path.isEmpty { return "" }
        return (path as NSString).standardizingPath
    }

    private func rank(_ state: AgentRunState) -> Int {
        switch state {
        case .waitingApproval: return 0
        case .frozen: return 1
        case .active: return 2
        case .idle: return 3
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: @autoclosure () -> String) -> String {
        isEmpty ? fallback() : self
    }
}
