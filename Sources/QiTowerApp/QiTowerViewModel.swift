import Foundation
import SwiftUI
import AppKit
import QiTowerCore

@MainActor
final class QiTowerViewModel: ObservableObject {
    // MARK: - Published State

    @Published var theme: QiThemeMode
    @Published var cultivationMode: CultivationMode
    @Published var memory: UnifiedMemorySnapshot = .placeholder
    @Published var ollamaModels: [OllamaModelInfo] = []
    @Published var agents: [AgentProcessInfo] = []
    @Published var discovery: DiscoverySnapshot = DiscoverySnapshot()
    @Published var agentCast: AgentCastSnapshot = AgentCastSnapshot()
    @Published var awayEvents: [AwayEvent] = []
    @Published var pendingApprovals: [ApprovalRequest] = []
    @Published var hookStatus: HookInstallStatus = .notInstalled
    @Published var launchAtLoginEnabled: Bool = false
    @Published var hotKeyRegistered: Bool = false
    @Published var isPinnedWindowVisible: Bool = false
    @Published var isCapsuleEnabled: Bool = true
    @Published var isPopoverVisible: Bool = false
    @Published var statusBanner: String? = nil
    @Published var lastAwayDurationSeconds: TimeInterval? = nil
    @Published var isUnloadingOllama: Bool = false
    @Published var clockTick: Date = Date()

    // MARK: - Core Engines

    private let stateStore: StateStore
    private let sessionWatcher = SessionWatcher()
    private let discoveryEngine = AutoDiscoveryEngine()
    private let agentCastWatcher = AgentCastWatcher()
    private let gitStat = GitWorkspaceStat()
    private let pressureMonitor = MemoryPressureMonitor()
    private let ollamaClient = OllamaClient()
    private let hookInstaller = HookInstaller()
    private let capsuleController = SpiritCapsuleController()
    private let pinnedController = PinnedWindowController()

    private var ipcServer: IPCServer?
    private var hotKeyManager: GlobalHotKeyManager?
    private var approvalResponders: [String: @Sendable (ApprovalDecision) -> Void] = [:]

    // MARK: - Zero-Timer Sleep Management

    private var refreshTimer: Timer?
    private var approvalCountdownTimer: Timer?
    private let startedAt = Date()
    private var isRefreshing = false
    private var lastObservedIdleSeconds: TimeInterval = 0

    var palette: GuomanPalette {
        GuomanPalette(mode: theme)
    }

    var unreadAwayCount: Int {
        awayEvents.filter(\.unread).count
    }

    var frozenAgentCount: Int {
        agents.filter(\.isFrozen).count
    }

    var isZeroTimerSleeping: Bool {
        refreshTimer == nil && approvalCountdownTimer == nil
    }

    var menuBarLabelText: String {
        if !pendingApprovals.isEmpty {
            return "待批 \(pendingApprovals.count)"
        }
        let pct = Int((memory.usedRatio * 100.0).rounded())
        return "\(pct)%"
    }

    // MARK: - Lifecycle

    init(stateStore: StateStore = StateStore()) {
        self.stateStore = stateStore
        let persisted = stateStore.load()
        self.theme = persisted.theme
        self.cultivationMode = persisted.cultivationMode
        self.awayEvents = persisted.awayEvents
        self.isCapsuleEnabled = persisted.capsuleEnabled
        self.launchAtLoginEnabled = LaunchAtLoginManager.isEnabled
        self.hookStatus = hookInstaller.status()
    }

    func bootstrap() {
        startPassiveKernelSources()
        registerGlobalHotKey()

        // One-shot initial telemetry fetch (zero persistent timer while collapsed).
        Task {
            await refreshAll(includeDiscovery: true)
            syncCapsuleVisibility()
        }

        let persisted = stateStore.load()
        if persisted.pinnedWindowVisible {
            showPinnedWindow()
        }
    }

    func shutdown() {
        invalidateAllTimers()
        hotKeyManager?.unregister()
        ipcServer?.stop()
        discoveryEngine.stopDirectoryWatchers()
        agentCastWatcher.stopWatching()
        pressureMonitor.stop()
        capsuleController.hide()
        pinnedController.hide()

        // Safety: thaw every QiTower-frozen process on exit so nothing remains SIGSTOP'd.
        let frozen = stateStore.load().frozenProcesses
        if !frozen.isEmpty {
            _ = sessionWatcher.thawAll(frozen)
            _ = stateStore.update { $0.frozenProcesses.removeAll() }
        }
    }

    // MARK: - Passive Kernel Event Sources (Zero Polling / Zero Timers)

    private func startPassiveKernelSources() {
        // 1) DispatchSourceMemoryPressure
        pressureMonitor.start { [weak self] level in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snap = UnifiedMemoryReader.sample(
                    ollamaBytes: self.memory.ollamaBytes,
                    pressure: level
                )
                self.memory = snap
                if level == .warning || level == .critical {
                    self.recordAwayEvent(
                        category: .memoryAlert,
                        agentName: "系统灵池",
                        title: "统一内存\(level.label)",
                        detail: "已用 \(ByteFormatting.gibibytes(snap.usedBytes)) / \(ByteFormatting.gibibytes(snap.totalBytes))"
                    )
                    self.syncCapsuleVisibility()
                }
            }
        }

        // 2) Kernel Directory Watchers (/Applications, PATH, LaunchAgents, ~/.config/agent-cast)
        discoveryEngine.startDirectoryWatchers { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isPopoverVisible || self.isPinnedWindowVisible {
                    await self.refreshDiscoveryOnly()
                }
            }
        }

        agentCastWatcher.startWatching { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let watcher = self.agentCastWatcher
                let snap = await Task.detached(priority: .utility) {
                    watcher.loadSnapshot()
                }.value
                self.agentCast = snap
            }
        }

        // 3) 0600 Local Unix Domain Socket Server
        let launchedAt = self.startedAt
        let store = self.stateStore
        let server = IPCServer(
            handlers: IPCServer.Handlers(
                onPing: {
                    let uptime = Date().timeIntervalSince(launchedAt)
                    return IPCPongPayload(
                        version: IPCConstants.protocolVersion,
                        pid: getpid(),
                        mode: store.load().cultivationMode.rawValue,
                        uptimeSeconds: uptime,
                        pendingApprovals: 0
                    )
                },
                onApprovalRequest: { [weak self] request, respond in
                    Task { @MainActor [weak self] in
                        self?.enqueueApproval(request, respond: respond)
                    }
                },
                onApprovalExpired: { [weak self] requestId in
                    Task { @MainActor [weak self] in
                        self?.handleApprovalTimeout(requestId: requestId)
                    }
                },
                onClaudeEvent: { [weak self] payload in
                    Task { @MainActor [weak self] in
                        self?.handleClaudeEvent(payload)
                    }
                },
                onAgentReport: { [weak self] payload in
                    Task { @MainActor [weak self] in
                        self?.handleAgentReport(payload)
                    }
                }
            )
        )
        do {
            try server.start()
            self.ipcServer = server
        } catch {
            self.statusBanner = "本地通信套接字初始化失败: \(error.localizedDescription)"
        }
    }

    private func registerGlobalHotKey() {
        let hk = GlobalHotKeyManager { [weak self] in
            Task { @MainActor [weak self] in
                self?.togglePinnedWindow()
            }
        }
        self.hotKeyManager = hk
        self.hotKeyRegistered = hk.registerOptionSpace()
    }

    // MARK: - Panel Visibility & Strict 0-Timer Sleep Policy

    func setPopoverVisible(_ visible: Bool) {
        guard isPopoverVisible != visible else { return }
        isPopoverVisible = visible
        evaluateRefreshLoopPolicy()
        if visible {
            checkAwayReturnTransition()
            Task { await refreshAll(includeDiscovery: true) }
        }
    }

    func togglePinnedWindow() {
        if isPinnedWindowVisible {
            hidePinnedWindow()
        } else {
            showPinnedWindow()
        }
    }

    func showPinnedWindow() {
        let persisted = stateStore.load()
        let savedOrigin: NSPoint?
        if let x = persisted.pinnedWindowOriginX, let y = persisted.pinnedWindowOriginY {
            savedOrigin = NSPoint(x: x, y: y)
        } else {
            savedOrigin = nil
        }

        let content = MainTowerView(viewModel: self, isPinnedContext: true)
        pinnedController.show(
            rootView: content,
            savedOrigin: savedOrigin,
            onClose: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handlePinnedWindowClosed()
                }
            },
            onMove: { [weak self] origin in
                Task { @MainActor [weak self] in
                    self?.stateStore.update {
                        $0.pinnedWindowOriginX = Double(origin.x)
                        $0.pinnedWindowOriginY = Double(origin.y)
                    }
                }
            }
        )

        isPinnedWindowVisible = true
        stateStore.update { $0.pinnedWindowVisible = true }
        evaluateRefreshLoopPolicy()
        checkAwayReturnTransition()
        Task { await refreshAll(includeDiscovery: true) }
    }

    func hidePinnedWindow() {
        pinnedController.hide()
        handlePinnedWindowClosed()
    }

    private func handlePinnedWindowClosed() {
        isPinnedWindowVisible = false
        stateStore.update { $0.pinnedWindowVisible = false }
        evaluateRefreshLoopPolicy()
    }

    /// Core zero-timer sleep policy: when both MenuBar popover and Pinned Window are closed,
    /// invalidate all telemetry polling timers immediately (0 timers idle).
    private func evaluateRefreshLoopPolicy() {
        let shouldPoll = isPopoverVisible || isPinnedWindowVisible
        if shouldPoll {
            if refreshTimer == nil {
                let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        await self?.refreshAll(includeDiscovery: false)
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                refreshTimer = timer
            }
        } else {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
        syncCapsuleVisibility()
    }

    private func evaluateApprovalCountdownTimer() {
        if pendingApprovals.isEmpty {
            approvalCountdownTimer?.invalidate()
            approvalCountdownTimer = nil
        } else if approvalCountdownTimer == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.clockTick = Date()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            approvalCountdownTimer = timer
        }
    }

    private func invalidateAllTimers() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        approvalCountdownTimer?.invalidate()
        approvalCountdownTimer = nil
    }

    // MARK: - Spirit Capsule (浮动无焦点灵炁胶囊)

    func toggleCapsuleEnabled() {
        isCapsuleEnabled.toggle()
        stateStore.update { $0.capsuleEnabled = isCapsuleEnabled }
        syncCapsuleVisibility()
    }

    func syncCapsuleVisibility() {
        let hasPending = !pendingApprovals.isEmpty
        if !hasPending && !isCapsuleEnabled {
            capsuleController.hide()
            return
        }

        let capsuleView = SpiritCapsuleView(viewModel: self)
        // Allow text focus only when expanded for micro-approval ("传音纠偏"),
        // otherwise strictly non-activating so it never steals focus from terminal/IDE.
        if capsuleController.isVisible {
            capsuleController.update(
                rootView: capsuleView,
                expanded: hasPending,
                allowsTextFocus: hasPending
            )
        } else if hasPending || isCapsuleEnabled {
            capsuleController.show(
                rootView: capsuleView,
                expanded: hasPending,
                allowsTextFocus: hasPending
            )
        }
    }

    // MARK: - Telemetry Refresh

    func refreshAll(includeDiscovery: Bool) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let pressure = pressureMonitor.currentLevel
        let waitingSessions = Set(pendingApprovals.map(\.sessionId).filter { !$0.isEmpty })

        // Query Ollama /api/ps concurrently with libproc scan.
        let models = await ollamaClient.fetchRunningModels()
        let ollamaBytes = models.reduce(UInt64(0)) { $0 + $1.effectiveFootprintBytes }

        let memSnap = UnifiedMemoryReader.sample(ollamaBytes: ollamaBytes, pressure: pressure)

        let watcher = self.sessionWatcher
        let discEngine = self.discoveryEngine
        let castWatcher = self.agentCastWatcher

        let (scannedAgents, scannedDiscovery, scannedCast) = await Task.detached(priority: .utility) {
            let agents = watcher.scanAgentProcesses(waitingSessionIds: waitingSessions)
            let castSnap = castWatcher.loadSnapshot()
            if includeDiscovery {
                let rawProcs = watcher.scanAllUserProcesses()
                let disc = discEngine.runDiscovery(processes: rawProcs, ollamaModels: models)
                return (agents, Optional(disc), castSnap)
            }
            return (agents, Optional<DiscoverySnapshot>.none, castSnap)
        }.value

        self.ollamaModels = models
        self.memory = memSnap
        self.agents = scannedAgents
        self.agentCast = scannedCast
        if let scannedDiscovery {
            self.discovery = scannedDiscovery
        }
        self.hookStatus = hookInstaller.status()
        self.launchAtLoginEnabled = LaunchAtLoginManager.isEnabled

        // Track HID idle time while panel is open or events arrive.
        if let idle = HIDIdleDetector.idleSeconds() {
            lastObservedIdleSeconds = max(lastObservedIdleSeconds, idle)
        }

        syncCapsuleVisibility()
    }

    func refreshDiscoveryOnly() async {
        let models = self.ollamaModels
        let watcher = self.sessionWatcher
        let discEngine = self.discoveryEngine
        let castWatcher = self.agentCastWatcher
        let (disc, castSnap) = await Task.detached(priority: .utility) {
            let rawProcs = watcher.scanAllUserProcesses()
            return (discEngine.runDiscovery(processes: rawProcs, ollamaModels: models), castWatcher.loadSnapshot())
        }.value
        self.discovery = disc
        self.agentCast = castSnap
    }

    // MARK: - User Actions: Theme & Cultivation Mode

    func toggleTheme() {
        theme = theme.toggled
        stateStore.update { $0.theme = theme }
        syncCapsuleVisibility()
    }

    func selectCultivationMode(_ mode: CultivationMode) {
        cultivationMode = mode
        stateStore.update { $0.cultivationMode = mode }
        showTemporaryBanner("已切换模式：\(mode.title)")
        syncCapsuleVisibility()
    }

    // MARK: - User Actions: Ollama Unload (keep_alive: 0)

    func unloadOllamaModel(_ name: String) {
        guard !isUnloadingOllama else { return }
        isUnloadingOllama = true
        Task {
            let ok = await ollamaClient.unloadModel(name: name)
            self.isUnloadingOllama = false
            self.showTemporaryBanner(ok ? "已卸载模型 \(name)，内存已释放" : "卸载 \(name) 未响应")
            await self.refreshAll(includeDiscovery: true)
        }
    }

    func unloadAllOllamaModels() {
        guard !isUnloadingOllama else { return }
        isUnloadingOllama = true
        Task {
            let count = await ollamaClient.unloadAllModels()
            self.isUnloadingOllama = false
            self.showTemporaryBanner(count > 0 ? "已卸载 \(count) 个本地模型，内存已释放" : "当前没有驻留的本地模型")
            await self.refreshAll(includeDiscovery: true)
        }
    }

    // MARK: - User Actions: Soft Freeze (SIGSTOP / SIGCONT)

    func toggleFreeze(agent: AgentProcessInfo) {
        if agent.isFrozen {
            let ok = sessionWatcher.thawProcess(pid: agent.pid, expectedStartTimeSec: agent.startTimeSec)
            if ok {
                stateStore.update { state in
                    state.frozenProcesses.removeAll { $0.pid == agent.pid }
                }
                showTemporaryBanner("已恢复运行：\(agent.displayTitle) (PID \(agent.pid))")
            } else {
                showTemporaryBanner("恢复失败：进程状态已变更")
            }
        } else {
            let ok = sessionWatcher.freezeProcess(pid: agent.pid, expectedStartTimeSec: agent.startTimeSec)
            if ok {
                let rec = FrozenProcessRecord(
                    pid: agent.pid,
                    startTimeSec: agent.startTimeSec,
                    name: agent.displayTitle
                )
                stateStore.update { state in
                    state.frozenProcesses.removeAll { $0.pid == agent.pid }
                    state.frozenProcesses.append(rec)
                }
                showTemporaryBanner("已暂停：\(agent.displayTitle) (PID \(agent.pid))")
            } else {
                showTemporaryBanner("暂停失败：仅允许暂停当前用户进程")
            }
        }
        Task { await refreshAll(includeDiscovery: false) }
    }

    // MARK: - Talisman Micro-Approval (就地微审批)

    private func enqueueApproval(
        _ request: ApprovalRequest,
        respond: @escaping @Sendable (ApprovalDecision) -> Void
    ) {
        approvalResponders[request.id] = respond
        pendingApprovals.append(request)
        evaluateApprovalCountdownTimer()
        syncCapsuleVisibility()
    }

    func resolveApproval(id: String, action: ApprovalAction, guidance: String? = nil) {
        let decision = ApprovalDecision(
            requestId: id,
            action: action,
            guidanceMessage: guidance
        )

        if let responder = approvalResponders.removeValue(forKey: id) {
            responder(decision)
        }
        let removed = pendingApprovals.first(where: { $0.id == id })
        pendingApprovals.removeAll { $0.id == id }
        evaluateApprovalCountdownTimer()

        if let req = removed {
            let verb: String
            switch action {
            case .allow: verb = "已允许"
            case .deny: verb = (guidance?.isEmpty == false) ? "已拒绝并附说明" : "已拒绝"
            case .passthrough: verb = "已退回终端"
            }
            showTemporaryBanner("\(verb)：\(req.toolName)")
        }

        syncCapsuleVisibility()
    }

    private func handleApprovalTimeout(requestId: String) {
        approvalResponders.removeValue(forKey: requestId)
        guard let req = pendingApprovals.first(where: { $0.id == requestId }) else { return }
        pendingApprovals.removeAll { $0.id == requestId }
        evaluateApprovalCountdownTimer()

        recordAwayEvent(
            category: .approvalTimeout,
            agentName: req.agentName,
            title: "等待确认超时 45s · 已自动退回终端",
            detail: "\(req.toolName): \(String(req.commandPreview.prefix(72)))"
        )
        syncCapsuleVisibility()
    }

    /// Triggers a local dry-run approval request so operators can verify both normal `⌘↵`
    /// and high-risk 0.8s Hold-to-Seal gestures immediately.
    func triggerDemoApproval(highRisk: Bool) {
        let demo = ApprovalRequest(
            sessionId: "demo-session",
            agentName: "Claude Code (演练)",
            toolName: "Bash",
            commandPreview: highRisk
                ? "rm -rf ./dist && git push origin main --force"
                : "swift test --filter QiTowerCoreTests",
            workingDirectory: QiTowerPaths.homeDirectory,
            timeoutSeconds: 45.0
        )
        enqueueApproval(demo) { _ in }
    }

    // MARK: - Incoming Claude Events & Away Log (离开期间记录)

    private func handleClaudeEvent(_ payload: IPCClaudeEventPayload) {
        let idle = HIDIdleDetector.idleSeconds() ?? 0
        if idle >= cultivationMode.awayIdleThresholdSeconds {
            lastAwayDurationSeconds = max(lastAwayDurationSeconds ?? 0, idle)
        }

        let category: AwayEventCategory = (payload.eventName == "Stop") ? .completion : .notification
        let baseDetail = payload.detail.isEmpty ? payload.workingDirectory : payload.detail
        let gitSuffix = (payload.eventName == "Stop")
            ? gitStat.shortSummary(forDirectory: payload.workingDirectory)
            : nil
        let finalDetail = gitSuffix.map { "\(baseDetail) · \($0)" } ?? baseDetail

        recordAwayEvent(
            category: category,
            agentName: payload.agentName,
            title: payload.summary,
            detail: finalDetail
        )
        syncCapsuleVisibility()
    }

    private func handleAgentReport(_ payload: IPCAgentReportPayload) {
        let gitSuffix = gitStat.shortSummary(forDirectory: payload.workingDirectory)
        let finalDetail = gitSuffix.map { "\(payload.status) · \($0)" } ?? payload.status
        recordAwayEvent(
            category: .agentReport,
            agentName: payload.agentName,
            title: payload.summary,
            detail: finalDetail
        )
        syncCapsuleVisibility()
    }

    private func recordAwayEvent(
        category: AwayEventCategory,
        agentName: String,
        title: String,
        detail: String
    ) {
        let event = AwayEvent(
            category: category,
            agentName: agentName,
            title: title,
            detail: detail,
            unread: true
        )
        let updated = stateStore.update { state in
            state.awayEvents.insert(event, at: 0)
        }
        awayEvents = updated.awayEvents
    }

    private func checkAwayReturnTransition() {
        let currentIdle = HIDIdleDetector.idleSeconds() ?? 0
        if lastObservedIdleSeconds >= cultivationMode.awayIdleThresholdSeconds && currentIdle < 15 {
            lastAwayDurationSeconds = lastObservedIdleSeconds
        }
        lastObservedIdleSeconds = currentIdle
    }

    func markAllAwayEventsRead() {
        let updated = stateStore.update { state in
            for idx in state.awayEvents.indices {
                state.awayEvents[idx].unread = false
            }
        }
        awayEvents = updated.awayEvents
        lastAwayDurationSeconds = nil
    }

    func clearAwayEvents() {
        let updated = stateStore.update { state in
            state.awayEvents.removeAll()
        }
        awayEvents = updated.awayEvents
        lastAwayDurationSeconds = nil
    }

    // MARK: - Hook Installation & Launch at Login

    func installClaudeHooks() {
        do {
            try hookInstaller.install()
            hookStatus = hookInstaller.status()
            showTemporaryBanner("已开启 Claude Code 审批连接 (.bak 备份已留存)")
        } catch {
            showTemporaryBanner("连接失败: \(error.localizedDescription)")
        }
    }

    func uninstallClaudeHooks(restoreBackup: Bool = false) {
        do {
            let msg = try hookInstaller.uninstall(restoreBackup: restoreBackup)
            hookStatus = hookInstaller.status()
            showTemporaryBanner(msg)
        } catch {
            showTemporaryBanner("卸载失败: \(error.localizedDescription)")
        }
    }

    func toggleLaunchAtLogin() {
        let target = !launchAtLoginEnabled
        switch LaunchAtLoginManager.setEnabled(target) {
        case .success(let nowEnabled):
            launchAtLoginEnabled = nowEnabled
            showTemporaryBanner(nowEnabled ? "已注册开机自启 (SMAppService)" : "已关闭开机自启")
        case .failure(let error):
            launchAtLoginEnabled = LaunchAtLoginManager.isEnabled
            showTemporaryBanner("自启设置需从 /Applications/QiTower.app 运行 (\(error.localizedDescription))")
        }
    }

    private func showTemporaryBanner(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if self.statusBanner == text {
                self.statusBanner = nil
            }
        }
    }
}
