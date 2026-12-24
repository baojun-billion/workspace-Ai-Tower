import Foundation
import Darwin
import QiTowerCore

/// Ultra-lightweight standalone CLI for QiTower:
/// - `qitower-hook claude-event [PermissionRequest|Notification|Stop]`
/// - `qitower-hook report [--agent NAME] [--status STATE] [--cwd DIR] [--pid PID] <summary>`
/// - `qitower-hook ping`
/// - `qitower-hook install [--binary PATH]`
/// - `qitower-hook uninstall [--restore]`
///
/// Strictly Fail-Open for Claude Code hooks: if QiTower is closed or 45s elapses,
/// exits 0 with empty stdout so the host terminal prompts the user without deadlocking.
enum HookCLI {
    static func run(args: [String]) -> Int32 {
        guard args.count >= 2 else {
            printUsage()
            return 0
        }

        let command = args[1]
        let rest = Array(args.dropFirst(2))

        switch command {
        case "claude-event":
            return handleClaudeEvent(args: rest)
        case "report":
            return handleReport(args: rest)
        case "ping":
            return handlePing()
        case "install":
            return handleInstall(args: rest)
        case "uninstall":
            return handleUninstall(args: rest)
        case "self-test":
            return handleSelfTest()
        case "--help", "-h", "help":
            printUsage()
            return 0
        case "--version", "-v":
            print("qitower-hook \(IPCConstants.protocolVersion)")
            return 0
        default:
            fputs("qitower-hook: 未知子命令 '\(command)'\n", stderr)
            printUsage()
            return 2
        }
    }

    // MARK: - claude-event (PermissionRequest / Notification / Stop)

    private static func handleClaudeEvent(args: [String]) -> Int32 {
        let explicitEvent = args.first
        let stdinData = readAllStdin()
        let jsonObject = (try? JSONSerialization.jsonObject(with: stdinData)) as? [String: Any] ?? [:]

        let eventName = explicitEvent
            ?? (jsonObject["hook_event_name"] as? String)
            ?? "Notification"
        let sessionId = (jsonObject["session_id"] as? String) ?? ""
        let cwd = (jsonObject["cwd"] as? String) ?? FileManager.default.currentDirectoryPath

        let client = IPCClient()

        switch eventName {
        case "PermissionRequest":
            let toolName = (jsonObject["tool_name"] as? String) ?? "Tool"
            let commandPreview = buildCommandPreview(toolName: toolName, jsonObject: jsonObject)
            let payload = IPCApprovalPayload(
                sessionId: sessionId,
                agentName: "Claude Code",
                toolName: toolName,
                commandPreview: commandPreview,
                workingDirectory: cwd,
                timeoutSeconds: IPCConstants.defaultFailOpenTimeoutSeconds
            )

            // Wait up to 45s; on any failure or timeout, Fail-Open (exit 0, no stdout).
            guard let response = try? client.send(
                .approvalRequest(payload),
                connectTimeout: 1.5,
                readTimeout: IPCConstants.defaultFailOpenTimeoutSeconds + 1.0
            ) else {
                return 0
            }

            if case .approvalDecision(let decision) = response {
                emitClaudePermissionDecision(decision)
            }
            return 0

        case "Notification":
            let message = (jsonObject["message"] as? String)
                ?? (jsonObject["title"] as? String)
                ?? "Claude Code 发送了一条通知"
            let notifType = (jsonObject["notification_type"] as? String) ?? "notification"
            let payload = IPCClaudeEventPayload(
                eventName: "Notification",
                sessionId: sessionId,
                agentName: "Claude Code",
                workingDirectory: cwd,
                summary: String(message.prefix(120)),
                detail: notifType
            )
            _ = try? client.send(.claudeEvent(payload), connectTimeout: 0.8, readTimeout: 1.5)
            return 0

        case "Stop":
            let projectName = URL(fileURLWithPath: cwd).lastPathComponent
            let summary = "回合结束 · \(projectName.isEmpty ? "Claude Code" : projectName)"
            let reason = (jsonObject["stop_reason"] as? String)
                ?? ((jsonObject["stop_hook_active"] as? Bool) == true ? "stop_hook_active" : "completed")
            let payload = IPCClaudeEventPayload(
                eventName: "Stop",
                sessionId: sessionId,
                agentName: "Claude Code",
                workingDirectory: cwd,
                summary: summary,
                detail: reason
            )
            _ = try? client.send(.claudeEvent(payload), connectTimeout: 0.8, readTimeout: 1.5)
            return 0

        default:
            let payload = IPCClaudeEventPayload(
                eventName: eventName,
                sessionId: sessionId,
                agentName: "Claude Code",
                workingDirectory: cwd,
                summary: "Claude 事件: \(eventName)",
                detail: ""
            )
            _ = try? client.send(.claudeEvent(payload), connectTimeout: 0.8, readTimeout: 1.5)
            return 0
        }
    }

    private static func emitClaudePermissionDecision(_ decision: ApprovalDecision) {
        switch decision.action {
        case .passthrough:
            // Strict Fail-Open: produce no stdout so Claude Code falls back to terminal prompt.
            return

        case .allow:
            let output: [String: Any] = [
                "hookSpecificOutput": [
                    "hookEventName": "PermissionRequest",
                    "decision": [
                        "behavior": "allow"
                    ]
                ]
            ]
            writeJSONStdout(output)

        case .deny:
            let rawMsg = decision.guidanceMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let finalMsg = rawMsg.isEmpty
                ? "操作已被操作员在 QiTower 符印面板驳回，请停下并说明下一步计划。"
                : rawMsg
            let output: [String: Any] = [
                "hookSpecificOutput": [
                    "hookEventName": "PermissionRequest",
                    "decision": [
                        "behavior": "deny",
                        "message": finalMsg
                    ]
                ]
            ]
            writeJSONStdout(output)
        }
    }

    private static func buildCommandPreview(toolName: String, jsonObject: [String: Any]) -> String {
        guard let toolInput = jsonObject["tool_input"] as? [String: Any] else {
            if let message = jsonObject["message"] as? String, !message.isEmpty {
                return message
            }
            return toolName
        }

        if let cmd = toolInput["command"] as? String, !cmd.isEmpty {
            return cmd
        }
        if let filePath = toolInput["file_path"] as? String, !filePath.isEmpty {
            return "\(toolName) \(filePath)"
        }
        if let path = toolInput["path"] as? String, !path.isEmpty {
            return "\(toolName) \(path)"
        }
        if let url = toolInput["url"] as? String, !url.isEmpty {
            return "\(toolName) \(url)"
        }
        if let data = try? JSONSerialization.data(withJSONObject: toolInput, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return String(str.prefix(320))
        }
        return toolName
    }

    // MARK: - report (One-line universal agent/script reporter)

    private static func handleReport(args: [String]) -> Int32 {
        var agentName = "Agent"
        var status = "info"
        var scene: String? = nil
        var roundNo: String? = nil
        var cwd = FileManager.default.currentDirectoryPath
        var pid: Int32? = nil
        var explicitSummary: String? = nil
        var positional: [String] = []

        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            switch arg {
            case "--agent", "-a":
                if idx + 1 < args.count { agentName = args[idx + 1]; idx += 2; continue }
            case "--status", "-s":
                if idx + 1 < args.count { status = args[idx + 1]; idx += 2; continue }
            case "--scene":
                if idx + 1 < args.count { scene = args[idx + 1]; idx += 2; continue }
            case "--round":
                if idx + 1 < args.count { roundNo = args[idx + 1]; idx += 2; continue }
            case "--cwd", "-d":
                if idx + 1 < args.count { cwd = args[idx + 1]; idx += 2; continue }
            case "--pid", "-p":
                if idx + 1 < args.count { pid = Int32(args[idx + 1]); idx += 2; continue }
            case "--summary", "-m":
                if idx + 1 < args.count { explicitSummary = args[idx + 1]; idx += 2; continue }
            default:
                positional.append(arg)
            }
            idx += 1
        }

        let rawSummary = explicitSummary ?? positional.joined(separator: " ")
        guard !rawSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fputs("用法: qitower-hook report [--agent NAME] [--status STATE] [--scene SCENE] [--round N] <单行摘要>\n", stderr)
            return 2
        }

        var prefixTags: [String] = []
        if let scene, !scene.isEmpty { prefixTags.append(scene) }
        if let roundNo, !roundNo.isEmpty { prefixTags.append("第\(roundNo)轮") }
        let finalSummary = prefixTags.isEmpty ? rawSummary : "[\(prefixTags.joined(separator: " · "))] \(rawSummary)"

        let payload = IPCAgentReportPayload(
            agentName: agentName,
            status: status,
            summary: String(finalSummary.prefix(240)),
            workingDirectory: cwd,
            pid: pid
        )

        let client = IPCClient()
        do {
            let response = try client.send(.agentReport(payload), connectTimeout: 1.0, readTimeout: 2.0)
            if case .ack = response {
                print("ok")
                return 0
            }
            return 1
        } catch {
            // Non-blocking: exit 1 when directly invoked via report so scripts can tell if daemon is off.
            fputs("qitower-hook report: 未连接到 QiTower (\(error.localizedDescription))\n", stderr)
            return 1
        }
    }

    // MARK: - ping

    private static func handlePing() -> Int32 {
        let client = IPCClient()
        do {
            let response = try client.send(.ping, connectTimeout: 1.0, readTimeout: 2.0)
            if case .pong(let info) = response {
                let output: [String: Any] = [
                    "status": "ok",
                    "version": info.version,
                    "pid": info.pid,
                    "mode": info.mode,
                    "uptime_seconds": Int(info.uptimeSeconds),
                    "pending_approvals": info.pendingApprovals
                ]
                writeJSONStdout(output)
                return 0
            }
            fputs("qitower-hook ping: 异常响应\n", stderr)
            return 1
        } catch {
            fputs("qitower-hook ping: 离线 (\(error.localizedDescription))\n", stderr)
            return 1
        }
    }

    // MARK: - install / uninstall --restore

    private static func handleInstall(args: [String]) -> Int32 {
        var binaryPath: String? = nil
        if let idx = args.firstIndex(of: "--binary"), idx + 1 < args.count {
            binaryPath = args[idx + 1]
        } else {
            let currentExec = CommandLine.arguments.first ?? ""
            if currentExec.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: currentExec) {
                binaryPath = currentExec
            }
        }

        do {
            let installer = HookInstaller()
            try installer.install(hookBinaryPath: binaryPath)
            print("QiTower Claude Code Hooks 已挂载 (备份: \(installer.backupPath))")
            return 0
        } catch {
            fputs("qitower-hook install 失败: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func handleUninstall(args: [String]) -> Int32 {
        let restore = args.contains("--restore")
        // Ensure no previously SIGSTOP'd processes remain frozen on uninstall.
        let store = StateStore()
        let frozen = store.load().frozenProcesses
        if !frozen.isEmpty {
            let watcher = SessionWatcher()
            let thawed = watcher.thawAll(frozen)
            _ = store.update { $0.frozenProcesses.removeAll() }
            if thawed > 0 {
                print("已解封 \(thawed) 个曾定身的进程")
            }
        }

        do {
            let installer = HookInstaller()
            let message = try installer.uninstall(restoreBackup: restore)
            print(message)
            return 0
        } catch {
            fputs("qitower-hook uninstall 失败: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    // MARK: - Self-Test (Zero XCTest Dependency for Command Line Tools)

    private static func handleSelfTest() -> Int32 {
        var failures: [String] = []

        func check(_ condition: Bool, _ label: String) {
            if condition {
                print("[PASS] \(label)")
            } else {
                fputs("[FAIL] \(label)\n", stderr)
                failures.append(label)
            }
        }

        // 1. RiskEvaluator
        let highRisk = RiskEvaluator.evaluate(toolName: "Bash", command: "rm -rf ./dist && git push --force")
        let safeCmd = RiskEvaluator.evaluate(toolName: "Bash", command: "git status")
        check(highRisk.isHighRisk && !safeCmd.isHighRisk, "RiskEvaluator 高危命令拦截与常规放行")

        // 2. HookInstaller reversible install / uninstall / --restore
        do {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("qitower-selftest-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let settingsPath = tmpDir.appendingPathComponent("settings.json").path
            let backupPath = tmpDir.appendingPathComponent("settings.json.qitower.bak").path
            let original = "{\"theme\":\"dark\"}\n"
            try original.data(using: .utf8)!.write(to: URL(fileURLWithPath: settingsPath))

            let installer = HookInstaller(settingsPath: settingsPath, backupPath: backupPath)
            try installer.install(hookBinaryPath: "/usr/bin/true")
            let installedOk = (installer.status() == .installed(binaryPath: "/usr/bin/true"))
                && FileManager.default.fileExists(atPath: backupPath)
            _ = try installer.uninstall(restoreBackup: true)
            let restored = try String(contentsOfFile: settingsPath, encoding: .utf8)
            check(installedOk && restored == original, "HookInstaller 备份挂载与 --restore 原样回滚")
        } catch {
            check(false, "HookInstaller 异常: \(error.localizedDescription)")
        }

        // 3. StateStore atomic round-trip
        do {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("qitower-state-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmpDir) }
            let statePath = tmpDir.appendingPathComponent("state.json").path
            let store = StateStore(filePath: statePath)
            store.update {
                $0.theme = .xuanZhi
                $0.cultivationMode = .localAlchemy
            }
            let reloaded = StateStore(filePath: statePath).load()
            check(reloaded.theme == .xuanZhi && reloaded.cultivationMode == .localAlchemy, "StateStore 原子持久化")
        }

        // 4. Live 0600 Unix Socket IPC ping + approval
        do {
            let sockPath = "/tmp/qt-st-\(UUID().uuidString.prefix(8)).sock"
            defer { unlink(sockPath) }
            let server = IPCServer(
                socketPath: sockPath,
                handlers: .init(
                    onPing: {
                        IPCPongPayload(
                            version: IPCConstants.protocolVersion,
                            pid: getpid(),
                            mode: CultivationMode.multiAgent.rawValue,
                            uptimeSeconds: 1,
                            pendingApprovals: 0
                        )
                    },
                    onApprovalRequest: { req, respond in
                        respond(ApprovalDecision(requestId: req.id, action: .allow))
                    },
                    onClaudeEvent: { _ in },
                    onAgentReport: { _ in }
                )
            )
            try server.start()
            defer { server.stop() }

            let client = IPCClient(socketPath: sockPath)
            let pingResp = try client.send(.ping, connectTimeout: 1.0, readTimeout: 2.0)
            let appResp = try client.send(
                .approvalRequest(IPCApprovalPayload(toolName: "Bash", commandPreview: "ls -la")),
                connectTimeout: 1.0,
                readTimeout: 2.0
            )
            var ok = false
            if case .pong = pingResp, case .approvalDecision(let dec) = appResp, dec.action == .allow {
                ok = true
            }
            check(ok, "IPCProtocol 0600 本地 Socket 双工通信与 UID 核验")
        } catch {
            check(false, "IPCProtocol 异常: \(error.localizedDescription)")
        }

        // 5. Cross-client duplicate MCP memory audit
        do {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("qitower-mcp-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let c1 = tmpDir.appendingPathComponent("claude.json").path
            let c2 = tmpDir.appendingPathComponent("cursor.json").path
            let body = "{\"mcpServers\":{\"playwright\":{\"command\":\"npx\"}}}"
            try body.data(using: .utf8)!.write(to: URL(fileURLWithPath: c1))
            try body.data(using: .utf8)!.write(to: URL(fileURLWithPath: c2))

            let findings = AutoDiscoveryEngine().auditDuplicateMCPs(
                processes: [],
                customClientConfigs: [("Claude Code", c1), ("Cursor", c2)]
            )
            check(findings.count == 1 && findings[0].clients.count == 2, "AutoDiscoveryEngine 跨客户端重复 MCP 体检")
        } catch {
            check(false, "AutoDiscoveryEngine 异常: \(error.localizedDescription)")
        }

        // 6. AgentCastWatcher config.json + state.json + cooldown parsing
        do {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("qitower-cast-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let cfgPath = tmpDir.appendingPathComponent("config.json").path
            let stPath = tmpDir.appendingPathComponent("state.json").path
            let now = Date(timeIntervalSince1970: 1_766_500_000)
            let failAt = now.timeIntervalSince1970 - 45

            let cfg = "{\"members\":{\"codex\":{\"kind\":\"codex\",\"cmd\":[\"codex\"],\"short\":\"GPT\",\"model\":\"gpt-6.3-astra\"},\"dsh\":{\"kind\":\"acp\",\"cmd\":[\"dsh\"],\"short\":\"DeepSeek\"}},\"tested\":{},\"scenes\":{\"work\":{\"order\":[\"dsh\"]}}}"
            let st = "{\"rounds\":{\"review:main\":3},\"failed\":{\"codex\":{\"at\":\(failAt),\"why\":\"cooldown\"}}}"
            try cfg.data(using: .utf8)!.write(to: URL(fileURLWithPath: cfgPath))
            try st.data(using: .utf8)!.write(to: URL(fileURLWithPath: stPath))

            let snap = AgentCastWatcher().loadSnapshot(configPath: cfgPath, statePath: stPath, cooldownSeconds: 300, now: now)
            let ok = snap.isConfigured
                && snap.members.count == 2
                && snap.maxRoundNumber == 3
                && snap.coolingMembers.count == 1
                && snap.sceneRoutes.first?.memberOrder.first == "dsh"
            check(ok, "AgentCastWatcher 配置/轮次/冷却状态解析")
        } catch {
            check(false, "AgentCastWatcher 异常: \(error.localizedDescription)")
        }

        // 7. GitWorkspaceStat shortstat parser
        let parsedDiff = GitWorkspaceStat.parseGitShortStat(" 4 files changed, 128 insertions(+), 31 deletions(-)")
        check(parsedDiff == "4 文件 +128/-31", "GitWorkspaceStat 战果变更解析")

        if failures.isEmpty {
            print("QiTowerCore 自检全部通过 (7/7)")
            return 0
        } else {
            fputs("QiTowerCore 自检存在 \(failures.count) 项失败\n", stderr)
            return 1
        }
    }

    // MARK: - IO Helpers

    private static func readAllStdin() -> Data {
        if isatty(STDIN_FILENO) != 0 {
            return Data()
        }
        return FileHandle.standardInput.readDataToEndOfFile()
    }

    private static func writeJSONStdout(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return
        }
        print(str)
        fflush(stdout)
    }

    private static func printUsage() {
        let usage = """
        qitower-hook — 炁塔 QiTower 轻量级本地 Hook CLI (零三方依赖 · Fail-Open)

        用法:
          qitower-hook claude-event [PermissionRequest|Notification|Stop]
          qitower-hook report [--agent NAME] [--status STATE] [--scene SCENE] [--round N] [--cwd DIR] <单行摘要>
          qitower-hook ping
          qitower-hook install [--binary PATH]
          qitower-hook uninstall [--restore]
          qitower-hook self-test
        """
        print(usage)
    }
}

exit(HookCLI.run(args: CommandLine.arguments))
