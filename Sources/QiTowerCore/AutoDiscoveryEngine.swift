import Foundation
import Darwin

/// Fully automatic, zero-manual-config discovery engine:
/// 1) Kernel `DispatchSourceFileSystemObject` watchers on /Applications, PATH dirs, and LaunchAgents.
/// 2) Non-blocking POSIX TCP local port probes (Ollama, LM Studio, MLX, ComfyUI, n8n, OpenClaw).
/// 3) Cross-client duplicate MCP server memory audit across Claude Code/Desktop, Cursor, Windsurf, OpenCode.
public final class AutoDiscoveryEngine: @unchecked Sendable {
    private let watchQueue = DispatchQueue(label: "com.qitower.discovery.fswatch", qos: .utility)
    private let probeQueue = DispatchQueue(label: "com.qitower.discovery.probe", qos: .utility, attributes: .concurrent)

    private let lock = NSLock()
    private var dirSources: [DispatchSourceFileSystemObject] = []
    private var debounceWorkItem: DispatchWorkItem?
    private var onDirectoryChange: (@Sendable () -> Void)?

    private static let knownAppNames: Set<String> = [
        "Claude.app", "Cursor.app", "LM Studio.app", "Ollama.app",
        "Windsurf.app", "ComfyUI.app", "ChatGPT.app", "Codex.app",
        "OpenClaw.app", "Antigravity.app", "ZCode.app", "Ghostty.app"
    ]

    /// Aligned with agent-cast's 15+ macOS-verified AI CLI catalog plus local LLM runtimes.
    private static let knownCLINames: Set<String> = [
        "claude", "codex", "agy", "gemini", "grok", "opencode",
        "hermes", "openclaw", "pi-acp", "dsh", "zcode", "codebuddy",
        "cbc", "qwen", "kimi", "mcode", "aider", "ollama",
        "mlx_lm.server", "n8n", "goose", "uv", "uvx"
    ]

    private static let knownLaunchAgentKeywords: [String] = [
        "ollama", "lmstudio", "comfyui", "n8n", "openclaw", "mlx", "claude", "mcp", "qitower"
    ]

    public init() {}

    deinit {
        stopDirectoryWatchers()
    }

    // MARK: - Kernel Directory Watchers (O_EVTONLY, Zero Timers)

    public func startDirectoryWatchers(onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        stopDirectoryWatchersLocked()
        self.onDirectoryChange = onChange

        let pathsToWatch = candidateWatchedDirectories()
        for path in pathsToWatch {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend],
                queue: watchQueue
            )
            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedNotification()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            dirSources.append(source)
        }
    }

    public func stopDirectoryWatchers() {
        lock.lock()
        defer { lock.unlock() }
        stopDirectoryWatchersLocked()
    }

    private func stopDirectoryWatchersLocked() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        for source in dirSources {
            source.cancel()
        }
        dirSources.removeAll()
    }

    private func scheduleDebouncedNotification() {
        lock.lock()
        debounceWorkItem?.cancel()
        let callback = onDirectoryChange
        let item = DispatchWorkItem {
            callback?()
        }
        debounceWorkItem = item
        lock.unlock()

        watchQueue.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    private func candidateWatchedDirectories() -> [String] {
        let home = QiTowerPaths.homeDirectory
        var dirs: [String] = [
            "/Applications",
            (home as NSString).appendingPathComponent("Applications"),
            (home as NSString).appendingPathComponent("Library/LaunchAgents"),
            "/Library/LaunchAgents",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            (home as NSString).appendingPathComponent(".local/bin")
        ]

        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for segment in envPath.split(separator: ":") {
                let s = String(segment)
                if s.hasPrefix("/opt/") || s.hasPrefix("/usr/local/") || s.hasPrefix(home) {
                    dirs.append(s)
                }
            }
        }

        let fm = FileManager.default
        var seen = Set<String>()
        var existing: [String] = []
        for dir in dirs {
            let std = (dir as NSString).standardizingPath
            if seen.insert(std).inserted {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: std, isDirectory: &isDir), isDir.boolValue {
                    existing.append(std)
                }
            }
        }
        return existing
    }

    // MARK: - Full Snapshot Refresh

    public func runDiscovery(
        processes: [SessionWatcher.RawProcessRecord],
        ollamaModels: [OllamaModelInfo] = []
    ) -> DiscoverySnapshot {
        let services = probeLocalServices(ollamaModels: ollamaModels)
        let tools = scanInstalledTools()
        let mcpDuplicates = auditDuplicateMCPs(processes: processes)
        return DiscoverySnapshot(
            services: services,
            tools: tools,
            mcpDuplicates: mcpDuplicates,
            updatedAt: Date()
        )
    }

    // MARK: - Non-Blocking Local Port Probes

    public func probeLocalServices(ollamaModels: [OllamaModelInfo] = []) -> [LocalServiceStatus] {
        let kinds = LocalServiceKind.allCases
        let group = DispatchGroup()
        let resultLock = NSLock()
        var results = [LocalServiceStatus](repeating: LocalServiceStatus(kind: .ollama, port: 0, isRunning: false), count: kinds.count)

        for (index, kind) in kinds.enumerated() {
            group.enter()
            probeQueue.async {
                let (open, latencyMs) = Self.probeTCPPort(kind.defaultPort, timeoutMs: 140)
                var detail: String?
                if kind == .ollama && open {
                    if ollamaModels.isEmpty {
                        detail = "待命 · 0 权重驻留"
                    } else {
                        let totalBytes = ollamaModels.reduce(0) { $0 + $1.effectiveFootprintBytes }
                        detail = "\(ollamaModels.count) 模型 · \(ByteFormatting.gibibytes(totalBytes))"
                    }
                } else if open {
                    detail = "127.0.0.1:\(kind.defaultPort)"
                }

                let status = LocalServiceStatus(
                    kind: kind,
                    port: kind.defaultPort,
                    isRunning: open,
                    latencyMs: latencyMs,
                    detail: detail
                )
                resultLock.lock()
                results[index] = status
                resultLock.unlock()
                group.leave()
            }
        }

        group.wait()
        return results
    }

    /// Non-blocking POSIX TCP connect probe to 127.0.0.1:`port` with strict millisecond timeout.
    public static func probeTCPPort(_ port: UInt16, timeoutMs: Int32 = 140) -> (Bool, Double?) {
        let start = CFAbsoluteTimeGetCurrent()
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return (false, nil) }
        defer { close(fd) }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        if rc == 0 {
            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            return (true, ms)
        }

        if errno == EINPROGRESS {
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&pfd, 1, timeoutMs)
            guard ready > 0 else { return (false, nil) }
            var soErr: Int32 = 0
            var len = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
            if soErr == 0 {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                return (true, ms)
            }
        }

        return (false, nil)
    }

    // MARK: - Installed Tools & LaunchAgents Scan

    public func scanInstalledTools() -> [DiscoveredTool] {
        let fm = FileManager.default
        let home = QiTowerPaths.homeDirectory
        var found: [DiscoveredTool] = []
        var seen = Set<String>()

        // 1. /Applications & ~/Applications
        for appDir in ["/Applications", (home as NSString).appendingPathComponent("Applications")] {
            guard let items = try? fm.contentsOfDirectory(atPath: appDir) else { continue }
            for item in items where Self.knownAppNames.contains(item) {
                let full = (appDir as NSString).appendingPathComponent(item)
                let cleanName = item.replacingOccurrences(of: ".app", with: "")
                if seen.insert("app:\(cleanName)").inserted {
                    found.append(DiscoveredTool(name: cleanName, path: full, source: .applications))
                }
            }
        }

        // 2. PATH CLI binaries (including user npm/cargo/local bins + embedded app CLIs)
        let cliDirs = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            (home as NSString).appendingPathComponent(".local/bin"),
            (home as NSString).appendingPathComponent(".npm-global/bin"),
            (home as NSString).appendingPathComponent(".cargo/bin")
        ]
        for dir in cliDirs {
            for cli in Self.knownCLINames {
                let full = (dir as NSString).appendingPathComponent(cli)
                if fm.isExecutableFile(atPath: full), seen.insert("cli:\(cli)").inserted {
                    found.append(DiscoveredTool(name: cli, path: full, source: .cliPath))
                }
            }
        }

        // Embedded macOS App CLI paths from agent-cast's verified registry
        let embeddedCLIs: [(name: String, path: String)] = [
            ("codex", "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
            ("claude", (home as NSString).appendingPathComponent(".claude/local/claude")),
            ("zcode", "/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs")
        ]
        for item in embeddedCLIs {
            if fm.fileExists(atPath: item.path), seen.insert("cli:\(item.name)").inserted {
                found.append(DiscoveredTool(name: item.name, path: item.path, source: .cliPath))
            }
        }

        // 3. LaunchAgents
        let laDirs = [
            (home as NSString).appendingPathComponent("Library/LaunchAgents"),
            "/Library/LaunchAgents"
        ]
        for dir in laDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".plist") {
                let lower = item.lowercased()
                if Self.knownLaunchAgentKeywords.contains(where: { lower.contains($0) }) {
                    let full = (dir as NSString).appendingPathComponent(item)
                    if seen.insert("la:\(item)").inserted {
                        found.append(DiscoveredTool(name: item, path: full, source: .launchAgent))
                    }
                }
            }
        }

        return found.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    // MARK: - Cross-Client Duplicate MCP Memory Audit

    /// Inspects MCP client configurations across Claude Code, Claude Desktop, Cursor, Windsurf,
    /// OpenCode, and Gemini CLI, combined with live MCP server processes, to pinpoint duplicate RAM usage.
    public func auditDuplicateMCPs(
        processes: [SessionWatcher.RawProcessRecord],
        customClientConfigs: [(clientName: String, path: String)]? = nil
    ) -> [MCPDuplicateFinding] {
        let home = QiTowerPaths.homeDirectory
        let clientConfigs: [(clientName: String, path: String)] = customClientConfigs ?? [
            ("Claude Code", (home as NSString).appendingPathComponent(".claude.json")),
            ("Claude Settings", (home as NSString).appendingPathComponent(".claude/settings.json")),
            ("Claude Desktop", (home as NSString).appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")),
            ("Cursor", (home as NSString).appendingPathComponent(".cursor/mcp.json")),
            ("Windsurf", (home as NSString).appendingPathComponent(".codeium/windsurf/mcp_config.json")),
            ("OpenCode", (home as NSString).appendingPathComponent(".config/opencode/opencode.json")),
            ("Gemini CLI", (home as NSString).appendingPathComponent(".gemini/settings.json"))
        ]

        // Map normalized server key -> set of client names configuring it.
        var clientsByServer: [String: Set<String>] = [:]
        for entry in clientConfigs {
            let serverKeys = extractMCPServerKeys(atPath: entry.path)
            for key in serverKeys {
                clientsByServer[key, default: []].insert(entry.clientName)
            }
        }

        // Correlate running MCP processes from libproc scan.
        var procsByServer: [String: [SessionWatcher.RawProcessRecord]] = [:]
        for proc in processes {
            if let key = identifyRunningMCPServerKey(proc) {
                procsByServer[key, default: []].append(proc)
            }
        }

        let allKeys = Set(clientsByServer.keys).union(procsByServer.keys)
        var findings: [MCPDuplicateFinding] = []

        for key in allKeys {
            let clients = Array(clientsByServer[key] ?? []).sorted()
            let running = procsByServer[key] ?? []
            let totalRSS = running.reduce(UInt64(0)) { $0 + $1.rssBytes }

            let isMultiClientConfig = clients.count >= 2
            let isMultiRunningProc = running.count >= 2
            guard isMultiClientConfig || isMultiRunningProc else { continue }

            let reclaimable: UInt64
            if running.count >= 2 {
                // Keep 1 shared instance; excess (N-1)/N RSS is reclaimable.
                reclaimable = totalRSS - (totalRSS / UInt64(running.count))
            } else {
                // Static config duplication estimate (~95 MB per redundant Node/Python MCP sidecar).
                reclaimable = UInt64(max(1, clients.count - 1)) * 95 * 1024 * 1024
            }

            let recommendation: String
            if running.count >= 2 {
                recommendation = "当前有 \(running.count) 个同名 MCP 实例并行驻留，建议合并为单一 SSE/Streamable HTTP 守护或关闭空闲客户端"
            } else {
                recommendation = "在 \(clients.joined(separator: " / ")) 中重复配置，同时开启客户端时将各拉起一份常驻进程"
            }

            findings.append(
                MCPDuplicateFinding(
                    serverKey: key,
                    clients: clients.isEmpty ? ["多进程并发"] : clients,
                    runningProcessCount: running.count,
                    totalRSSBytes: totalRSS,
                    estimatedReclaimableBytes: reclaimable,
                    recommendation: recommendation
                )
            )
        }

        return findings.sorted { $0.estimatedReclaimableBytes > $1.estimatedReclaimableBytes }
    }

    private func extractMCPServerKeys(atPath path: String) -> [String] {
        guard FileManager.default.fileExists(atPath: path),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var keys: [String] = []
        if let mcpServers = root["mcpServers"] as? [String: Any] {
            keys.append(contentsOf: mcpServers.keys)
        }
        // OpenCode uses `mcp` dictionary
        if let openCodeMCP = root["mcp"] as? [String: Any] {
            keys.append(contentsOf: openCodeMCP.keys)
        }
        // ~/.claude.json may also nest project-scoped mcpServers under `projects`
        if let projects = root["projects"] as? [String: Any] {
            for (_, value) in projects {
                if let projectDict = value as? [String: Any],
                   let projMCP = projectDict["mcpServers"] as? [String: Any] {
                    keys.append(contentsOf: projMCP.keys)
                }
            }
        }

        return keys.map { normalizeMCPKey($0) }.filter { !$0.isEmpty }
    }

    private func identifyRunningMCPServerKey(_ proc: SessionWatcher.RawProcessRecord) -> String? {
        let args = proc.argsPreview.lowercased()
        guard args.contains("mcp") || args.contains("modelcontextprotocol") else { return nil }
        if args.contains("qitower") { return nil }

        // Extract meaningful token like @modelcontextprotocol/server-filesystem -> filesystem
        let tokens = args.split(whereSeparator: { $0 == " " || $0 == "/" || $0 == "@" })
        for token in tokens {
            let s = String(token)
            if s.hasPrefix("server-") {
                return normalizeMCPKey(String(s.dropFirst("server-".count)))
            }
            if s.hasPrefix("mcp-server-") {
                return normalizeMCPKey(String(s.dropFirst("mcp-server-".count)))
            }
            if s.hasSuffix("-mcp") && s.count > 4 {
                return normalizeMCPKey(String(s.dropLast(4)))
            }
            if s.hasPrefix("mcp-") && s.count > 4 {
                return normalizeMCPKey(String(s.dropFirst(4)))
            }
        }
        return normalizeMCPKey(proc.name)
    }

    private func normalizeMCPKey(_ raw: String) -> String {
        raw.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "mcp-server-", with: "")
            .replacingOccurrences(of: "server-", with: "")
    }
}
