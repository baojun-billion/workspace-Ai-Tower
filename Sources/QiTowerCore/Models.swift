import Foundation

// MARK: - Visual Theme & Cultivation Modes

/// Dual theme mode inspired by modern urban Taoist Guoman aesthetics.
public enum QiThemeMode: String, Codable, CaseIterable, Sendable {
    /// 玄夜墨金 — Dark ink, obsidian paper, golden light accents.
    case xuanYe = "xuan_ye"
    /// 宣纸昼间 — Warm Xuan rice paper, sumi ink borders, cinnabar seals.
    case xuanZhi = "xuan_zhi"

    public var displayName: String {
        switch self {
        case .xuanYe: return "玄夜墨金"
        case .xuanZhi: return "宣纸昼间"
        }
    }

    public var shortSeal: String {
        switch self {
        case .xuanYe: return "夜"
        case .xuanZhi: return "昼"
        }
    }

    public var toggled: QiThemeMode {
        self == .xuanYe ? .xuanZhi : .xuanYe
    }
}

/// Three operating philosophies (心法) tuned for Apple Silicon unified memory workflows.
public enum CultivationMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 多 Agent 协同 — Balanced concurrency, duplicate MCP audit, quick soft-freeze.
    case multiAgent = "multi_agent"
    /// 本地炼丹 — Prioritizes unified memory headroom for Ollama / MLX / ComfyUI weights.
    case localAlchemy = "local_alchemy"
    /// 夜间守夜 — Unattended runs, expanded Away Log, strict risk gating, quiet capsule.
    case nightWatch = "night_watch"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .multiAgent: return "多 Agent 协同"
        case .localAlchemy: return "本地炼丹"
        case .nightWatch: return "夜间守夜"
        }
    }

    public var shortTitle: String {
        switch self {
        case .multiAgent: return "多阵"
        case .localAlchemy: return "炼丹"
        case .nightWatch: return "守夜"
        }
    }

    public var sealCharacter: String {
        switch self {
        case .multiAgent: return "雷"
        case .localAlchemy: return "金"
        case .nightWatch: return "玄"
        }
    }

    public var subtitle: String {
        switch self {
        case .multiAgent: return "阳五雷并发调度 · MCP 冗余体检 · 随时定身"
        case .localAlchemy: return "金光灵池保底 · 权重速卸 · 统一内存护航"
        case .nightWatch: return "玄紫静默巡夜 · 离席全录 · 高危严封"
        }
    }

    /// Memory usage ratio threshold above which the mode surfaces an alert.
    public var warningMemoryRatio: Double {
        switch self {
        case .multiAgent: return 0.78
        case .localAlchemy: return 0.85
        case .nightWatch: return 0.75
        }
    }

    /// Idle seconds threshold to consider the operator "away" (离席).
    public var awayIdleThresholdSeconds: TimeInterval {
        switch self {
        case .multiAgent: return 180
        case .localAlchemy: return 300
        case .nightWatch: return 120
        }
    }
}

// MARK: - Unified Memory & Ollama

public enum MemoryPressureLevel: String, Codable, Sendable {
    case normal
    case warning
    case critical

    public var label: String {
        switch self {
        case .normal: return "灵池澄明"
        case .warning: return "炁流偏紧"
        case .critical: return "灵压告急"
        }
    }

    public var seal: String {
        switch self {
        case .normal: return "澄"
        case .warning: return "紧"
        case .critical: return "危"
        }
    }
}

public struct OllamaModelInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let model: String
    public let sizeBytes: UInt64
    public let sizeVRAMBytes: UInt64
    public let parameterSize: String
    public let quantizationLevel: String
    public let expiresAt: String?

    public init(
        name: String,
        model: String,
        sizeBytes: UInt64,
        sizeVRAMBytes: UInt64,
        parameterSize: String = "",
        quantizationLevel: String = "",
        expiresAt: String? = nil
    ) {
        self.name = name
        self.model = model
        self.sizeBytes = sizeBytes
        self.sizeVRAMBytes = sizeVRAMBytes
        self.parameterSize = parameterSize
        self.quantizationLevel = quantizationLevel
        self.expiresAt = expiresAt
    }

    public var effectiveFootprintBytes: UInt64 {
        max(sizeBytes, sizeVRAMBytes)
    }

    public var formattedSize: String {
        ByteFormatting.gibibytes(effectiveFootprintBytes)
    }
}

public struct UnifiedMemorySnapshot: Codable, Equatable, Sendable {
    public let totalBytes: UInt64
    public let appBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedFilesBytes: UInt64
    public let freeBytes: UInt64
    public let ollamaBytes: UInt64
    public let pressure: MemoryPressureLevel
    public let timestamp: Date

    public init(
        totalBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedFilesBytes: UInt64,
        freeBytes: UInt64,
        ollamaBytes: UInt64 = 0,
        pressure: MemoryPressureLevel = .normal,
        timestamp: Date = Date()
    ) {
        self.totalBytes = totalBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedFilesBytes = cachedFilesBytes
        self.freeBytes = freeBytes
        self.ollamaBytes = ollamaBytes
        self.pressure = pressure
        self.timestamp = timestamp
    }

    public var usedBytes: UInt64 {
        min(totalBytes, appBytes + wiredBytes + compressedBytes)
    }

    public var availableBytes: UInt64 {
        totalBytes > usedBytes ? (totalBytes - usedBytes) : 0
    }

    public var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(usedBytes) / Double(totalBytes))
    }

    /// Non-Ollama app memory segment so segments don't double-count Ollama weights.
    public var nonOllamaAppBytes: UInt64 {
        appBytes > ollamaBytes ? (appBytes - ollamaBytes) : 0
    }

    public static let placeholder = UnifiedMemorySnapshot(
        totalBytes: 24 * 1024 * 1024 * 1024,
        appBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        cachedFilesBytes: 0,
        freeBytes: 24 * 1024 * 1024 * 1024,
        ollamaBytes: 0,
        pressure: .normal,
        timestamp: Date()
    )
}

// MARK: - Auto Discovery & Duplicate MCP Audit

public enum LocalServiceKind: String, Codable, CaseIterable, Sendable {
    case ollama
    case lmStudio
    case mlx
    case comfyUI
    case n8n
    case openClaw

    public var displayName: String {
        switch self {
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .mlx: return "MLX Server"
        case .comfyUI: return "ComfyUI"
        case .n8n: return "n8n"
        case .openClaw: return "OpenClaw"
        }
    }

    public var defaultPort: UInt16 {
        switch self {
        case .ollama: return 11434
        case .lmStudio: return 1234
        case .mlx: return 8000
        case .comfyUI: return 8188
        case .n8n: return 5678
        case .openClaw: return 18789
        }
    }

    public var tag: String {
        switch self {
        case .ollama, .lmStudio, .mlx: return "推理"
        case .comfyUI: return "炼图"
        case .n8n, .openClaw: return "编排"
        }
    }
}

public struct LocalServiceStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(kind.rawValue):\(port)" }
    public let kind: LocalServiceKind
    public let port: UInt16
    public let isRunning: Bool
    public let latencyMs: Double?
    public let detail: String?

    public init(
        kind: LocalServiceKind,
        port: UInt16,
        isRunning: Bool,
        latencyMs: Double? = nil,
        detail: String? = nil
    ) {
        self.kind = kind
        self.port = port
        self.isRunning = isRunning
        self.latencyMs = latencyMs
        self.detail = detail
    }
}

public enum DiscoverySource: String, Codable, Sendable {
    case applications
    case cliPath
    case launchAgent
}

public struct DiscoveredTool: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(source.rawValue):\(path)" }
    public let name: String
    public let path: String
    public let source: DiscoverySource

    public init(name: String, path: String, source: DiscoverySource) {
        self.name = name
        self.path = path
        self.source = source
    }
}

public struct MCPDuplicateFinding: Codable, Equatable, Identifiable, Sendable {
    public var id: String { serverKey }
    public let serverKey: String
    public let clients: [String]
    public let runningProcessCount: Int
    public let totalRSSBytes: UInt64
    public let estimatedReclaimableBytes: UInt64
    public let recommendation: String

    public init(
        serverKey: String,
        clients: [String],
        runningProcessCount: Int,
        totalRSSBytes: UInt64,
        estimatedReclaimableBytes: UInt64,
        recommendation: String
    ) {
        self.serverKey = serverKey
        self.clients = clients
        self.runningProcessCount = runningProcessCount
        self.totalRSSBytes = totalRSSBytes
        self.estimatedReclaimableBytes = estimatedReclaimableBytes
        self.recommendation = recommendation
    }
}

public struct DiscoverySnapshot: Codable, Equatable, Sendable {
    public let services: [LocalServiceStatus]
    public let tools: [DiscoveredTool]
    public let mcpDuplicates: [MCPDuplicateFinding]
    public let updatedAt: Date

    public init(
        services: [LocalServiceStatus] = [],
        tools: [DiscoveredTool] = [],
        mcpDuplicates: [MCPDuplicateFinding] = [],
        updatedAt: Date = Date()
    ) {
        self.services = services
        self.tools = tools
        self.mcpDuplicates = mcpDuplicates
        self.updatedAt = updatedAt
    }

    public var onlineServiceCount: Int {
        services.filter(\.isRunning).count
    }

    public var totalReclaimableMCPBytes: UInt64 {
        mcpDuplicates.reduce(0) { $0 + $1.estimatedReclaimableBytes }
    }
}

// MARK: - Agent Sessions & Soft Freeze

public enum AgentRunState: String, Codable, Sendable {
    case active
    case waitingApproval
    case frozen
    case idle

    public var label: String {
        switch self {
        case .active: return "行炁"
        case .waitingApproval: return "候敕"
        case .frozen: return "定身"
        case .idle: return "入静"
        }
    }
}

public struct AgentProcessInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(pid)-\(startTimeSec)" }
    public let pid: Int32
    public let ppid: Int32
    public let name: String
    public let displayTitle: String
    public let executablePath: String
    public let workingDirectory: String
    public let rssBytes: UInt64
    public let startTimeSec: UInt64
    public let isFrozen: Bool
    public let state: AgentRunState
    public let latestActivity: String?
    public let sessionId: String?
    public let gitDiffSummary: String?

    public init(
        pid: Int32,
        ppid: Int32,
        name: String,
        displayTitle: String,
        executablePath: String,
        workingDirectory: String,
        rssBytes: UInt64,
        startTimeSec: UInt64,
        isFrozen: Bool,
        state: AgentRunState,
        latestActivity: String? = nil,
        sessionId: String? = nil,
        gitDiffSummary: String? = nil
    ) {
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.displayTitle = displayTitle
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.rssBytes = rssBytes
        self.startTimeSec = startTimeSec
        self.isFrozen = isFrozen
        self.state = state
        self.latestActivity = latestActivity
        self.sessionId = sessionId
        self.gitDiffSummary = gitDiffSummary
    }

    public var projectLabel: String {
        if workingDirectory.isEmpty || workingDirectory == "/" {
            return displayTitle
        }
        return URL(fileURLWithPath: workingDirectory).lastPathComponent
    }
}

// MARK: - agent-cast Multi-Agent Orchestration Awareness

public struct AgentCastMemberStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public let name: String
    public let shortName: String
    public let label: String
    public let kind: String
    public let model: String?
    public let effort: String?
    public let answersOK: Bool?
    public let writesOK: Bool?
    public let lastFailureReason: String?
    public let failedAt: Date?
    public let isInCooldown: Bool
    public let cooldownRemainingSeconds: Int

    public init(
        name: String,
        shortName: String,
        label: String,
        kind: String,
        model: String? = nil,
        effort: String? = nil,
        answersOK: Bool? = nil,
        writesOK: Bool? = nil,
        lastFailureReason: String? = nil,
        failedAt: Date? = nil,
        isInCooldown: Bool = false,
        cooldownRemainingSeconds: Int = 0
    ) {
        self.name = name
        self.shortName = shortName
        self.label = label
        self.kind = kind
        self.model = model
        self.effort = effort
        self.answersOK = answersOK
        self.writesOK = writesOK
        self.lastFailureReason = lastFailureReason
        self.failedAt = failedAt
        self.isInCooldown = isInCooldown
        self.cooldownRemainingSeconds = cooldownRemainingSeconds
    }

    public var displayBadge: String {
        if let m = model, !m.isEmpty {
            if let e = effort, !e.isEmpty {
                return "\(m) · \(e)"
            }
            return m
        }
        return kind
    }
}

public struct AgentCastSceneRoute: Codable, Equatable, Identifiable, Sendable {
    public var id: String { scene }
    public let scene: String
    public let title: String
    public let memberOrder: [String]

    public init(scene: String, title: String, memberOrder: [String]) {
        self.scene = scene
        self.title = title
        self.memberOrder = memberOrder
    }
}

public struct AgentCastRoundRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { sessionKey }
    public let sessionKey: String
    public let roundNumber: Int

    public init(sessionKey: String, roundNumber: Int) {
        self.sessionKey = sessionKey
        self.roundNumber = roundNumber
    }
}

public struct AgentCastSnapshot: Codable, Equatable, Sendable {
    public let isConfigured: Bool
    public let configPath: String
    public let members: [AgentCastMemberStatus]
    public let sceneRoutes: [AgentCastSceneRoute]
    public let rounds: [AgentCastRoundRecord]
    public let updatedAt: Date

    public init(
        isConfigured: Bool = false,
        configPath: String = "",
        members: [AgentCastMemberStatus] = [],
        sceneRoutes: [AgentCastSceneRoute] = [],
        rounds: [AgentCastRoundRecord] = [],
        updatedAt: Date = Date()
    ) {
        self.isConfigured = isConfigured
        self.configPath = configPath
        self.members = members
        self.sceneRoutes = sceneRoutes
        self.rounds = rounds
        self.updatedAt = updatedAt
    }

    public var coolingMembers: [AgentCastMemberStatus] {
        members.filter(\.isInCooldown)
    }

    public var maxRoundNumber: Int {
        rounds.map(\.roundNumber).max() ?? 0
    }
}

public struct FrozenProcessRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(pid)-\(startTimeSec)" }
    public let pid: Int32
    public let startTimeSec: UInt64
    public let name: String
    public let frozenAt: Date

    public init(pid: Int32, startTimeSec: UInt64, name: String, frozenAt: Date = Date()) {
        self.pid = pid
        self.startTimeSec = startTimeSec
        self.name = name
        self.frozenAt = frozenAt
    }
}

// MARK: - Away Log (离席记事)

public enum AwayEventCategory: String, Codable, Sendable {
    case completion
    case notification
    case approvalTimeout
    case memoryAlert
    case agentReport

    public var sealText: String {
        switch self {
        case .completion: return "毕"
        case .notification: return "讯"
        case .approvalTimeout: return "逾"
        case .memoryAlert: return "压"
        case .agentReport: return "报"
        }
    }
}

public struct AwayEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let timestamp: Date
    public let category: AwayEventCategory
    public let agentName: String
    public let title: String
    public let detail: String
    public var unread: Bool

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        category: AwayEventCategory,
        agentName: String,
        title: String,
        detail: String,
        unread: Bool = true
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.agentName = agentName
        self.title = title
        self.detail = detail
        self.unread = unread
    }
}

// MARK: - Talisman Approval & Risk Gate

public struct RiskAssessment: Codable, Equatable, Sendable {
    public let isHighRisk: Bool
    public let matchedRules: [String]
    public let label: String

    public init(isHighRisk: Bool, matchedRules: [String], label: String) {
        self.isHighRisk = isHighRisk
        self.matchedRules = matchedRules
        self.label = label
    }

    public static let standard = RiskAssessment(isHighRisk: false, matchedRules: [], label: "常规符印")
}

/// Evaluates whether a tool invocation carries destructive / privileged / secret-exposure risk
/// requiring a mandatory 0.8s continuous press-and-hold seal (长按镇印).
public enum RiskEvaluator {
    private struct Rule {
        let name: String
        let pattern: String
    }

    private static let rules: [Rule] = [
        Rule(name: "rm -rf", pattern: #"(?i)\brm\s+(-[a-z]*r[a-z]*f|-[a-z]*f[a-z]*r|--recursive\s+--force|--force\s+--recursive)\b"#),
        Rule(name: "--force", pattern: #"(?i)(--force\b|\bgit\s+push\b[^\n]*\s-f\b|\bgit\s+reset\s+--hard\b|\bgit\s+clean\s+-[a-z]*f)"#),
        Rule(name: "sudo", pattern: #"(?i)(^|[;&|\s])sudo(\s|$)"#),
        Rule(name: ".env", pattern: #"(?i)(^|[/\s"'`])\.env(\.[a-z0-9_-]+)?([/\s"'`]|$)"#),
        Rule(name: "chmod 777", pattern: #"(?i)\bchmod\s+(-R\s+)?0?777\b"#),
        Rule(name: "disk/raw write", pattern: #"(?i)(\bdd\s+if=|\bmkfs\b|\bdiskutil\s+erase|>\s*/dev/)"#),
        Rule(name: "pipe-to-shell", pattern: #"(?i)\b(curl|wget)\b[^\n|]*\|\s*(ba|z|da)?sh\b"#),
        Rule(name: "destructive SQL", pattern: #"(?i)\b(DROP\s+(TABLE|DATABASE|SCHEMA)|TRUNCATE\s+TABLE)\b"#),
        Rule(name: "killall/pkill -9", pattern: #"(?i)\b(killall|pkill|kill)\s+-9\b"#)
    ]

    public static func evaluate(toolName: String, command: String, payloadSummary: String = "") -> RiskAssessment {
        let corpus = [toolName, command, payloadSummary].joined(separator: "\n")
        var matched: [String] = []
        for rule in rules {
            if corpus.range(of: rule.pattern, options: .regularExpression) != nil {
                matched.append(rule.name)
            }
        }
        if matched.isEmpty {
            return .standard
        }
        return RiskAssessment(
            isHighRisk: true,
            matchedRules: matched,
            label: "高危敕令 · 须长按镇印 0.8s"
        )
    }
}

public struct ApprovalRequest: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let sessionId: String
    public let agentName: String
    public let toolName: String
    public let commandPreview: String
    public let workingDirectory: String
    public let createdAt: Date
    public let timeoutSeconds: TimeInterval
    public let risk: RiskAssessment

    public init(
        id: String = UUID().uuidString,
        sessionId: String = "",
        agentName: String = "Claude Code",
        toolName: String,
        commandPreview: String,
        workingDirectory: String = "",
        createdAt: Date = Date(),
        timeoutSeconds: TimeInterval = 45.0,
        risk: RiskAssessment? = nil
    ) {
        self.id = id
        self.sessionId = sessionId
        self.agentName = agentName
        self.toolName = toolName
        self.commandPreview = commandPreview
        self.workingDirectory = workingDirectory
        self.createdAt = createdAt
        self.timeoutSeconds = timeoutSeconds
        self.risk = risk ?? RiskEvaluator.evaluate(toolName: toolName, command: commandPreview)
    }

    public var expiresAt: Date {
        createdAt.addingTimeInterval(timeoutSeconds)
    }
}

public enum ApprovalAction: String, Codable, Sendable {
    case allow
    case deny
    case passthrough
}

public struct ApprovalDecision: Codable, Equatable, Sendable {
    public let requestId: String
    public let action: ApprovalAction
    public let guidanceMessage: String?

    public init(requestId: String, action: ApprovalAction, guidanceMessage: String? = nil) {
        self.requestId = requestId
        self.action = action
        self.guidanceMessage = guidanceMessage
    }
}

// MARK: - Byte & Time Formatting Helpers

public enum ByteFormatting {
    public static func gibibytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 10.0 {
            return String(format: "%.1f GB", gb)
        } else if gb >= 1.0 {
            return String(format: "%.2f GB", gb)
        } else {
            let mb = Double(bytes) / 1_048_576.0
            return String(format: "%.0f MB", mb)
        }
    }

    public static func compactMegabytes(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1024.0 {
            return String(format: "%.1fG", mb / 1024.0)
        }
        return String(format: "%.0fM", mb)
    }

    public static func durationCompact(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%dh %02dm", h, m)
        } else if m > 0 {
            return String(format: "%dm %02ds", m, s)
        } else {
            return String(format: "%ds", s)
        }
    }
}
