import SwiftUI
import QiTowerCore

/// Local non-blocking port probe matrix + cross-client duplicate MCP memory audit card.
struct DiscoveryAndMCPView: View {
    @ObservedObject var viewModel: QiTowerViewModel

    private var palette: GuomanPalette { viewModel.palette }
    private var disc: DiscoverySnapshot { viewModel.discovery }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GuomanSectionHeader(
                seal: "查",
                title: "本机 AI 服务 · 自动扫描",
                badge: "\(disc.onlineServiceCount)/\(max(disc.services.count, 6)) 在线",
                accentColor: palette.goldenLight,
                palette: palette
            )

            // 6 Local Service Port Cards (Ollama, LM Studio, MLX, ComfyUI, n8n, OpenClaw)
            LazyVGrid(columns: gridColumns, spacing: 6) {
                ForEach(disc.services) { svc in
                    serviceCell(svc)
                }
            }

            // agent-cast Multi-Agent Orchestration Awareness (auto-shown when ~/.config/agent-cast/config.json exists)
            if viewModel.agentCast.isConfigured {
                Divider().overlay(palette.inkBorder.opacity(0.45))
                agentCastSection(viewModel.agentCast)
            }

            // Cross-client duplicate MCP memory audit
            if !disc.mcpDuplicates.isEmpty {
                Divider().overlay(palette.inkBorder.opacity(0.45))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VermilionSealView(character: "重", color: palette.vermilion, size: 16, filled: true)
                        Text("重复插件查重 · 省内存提醒")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(palette.vermilion)
                        Spacer()
                        Text("可省 ~\(ByteFormatting.compactMegabytes(disc.totalReclaimableMCPBytes))")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(palette.vermilion)
                    }

                    ForEach(disc.mcpDuplicates.prefix(3)) { finding in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(finding.serverKey)
                                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                Text(finding.clients.joined(separator: " + "))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(1)
                            }
                            Text(finding.recommendation)
                                .font(.system(size: 9.5, weight: .regular))
                                .foregroundStyle(palette.mutedText)
                                .lineLimit(2)
                        }
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(palette.vermilion.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .strokeBorder(palette.vermilion.opacity(0.45), lineWidth: 1.2)
                                )
                        )
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Text("插件查重：未发现重复占内存的 MCP 插件")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Text("已装工具 \(disc.tools.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.mutedText)
                }
            }
        }
        .padding(11)
        .comicPanel(palette: palette)
    }

    private func agentCastSection(_ cast: AgentCastSnapshot) -> some View {
        let coolingCount = cast.coolingMembers.count
        let headerAccent = coolingCount > 0 ? palette.vermilion : palette.yangThunder
        let badgeText: String = {
            var parts = ["\(cast.members.count) 个成员"]
            if cast.maxRoundNumber > 0 {
                parts.append("已聊 \(cast.maxRoundNumber) 轮")
            }
            if coolingCount > 0 {
                parts.append("\(coolingCount) 个冷却")
            }
            return parts.joined(separator: " · ")
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                VermilionSealView(character: "协", color: headerAccent, size: 16, filled: true)
                Text("多 AI 分工 · agent-cast")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Text(badgeText)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(headerAccent)
            }

            // Scene default routing pills (e.g. 派活 -> dsh, 审改动 -> codex)
            if !cast.sceneRoutes.isEmpty {
                HStack(spacing: 5) {
                    ForEach(cast.sceneRoutes.prefix(3)) { route in
                        HStack(spacing: 3) {
                            Text(route.title)
                                .font(.system(size: 9.2, weight: .heavy))
                                .foregroundStyle(palette.secondaryText)
                            Text("->")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.mutedText)
                            Text(route.memberOrder.first ?? "-")
                                .font(.system(size: 9.5, weight: .black, design: .monospaced))
                                .foregroundStyle(palette.goldenLight)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(palette.codeWell)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .strokeBorder(palette.inkBorder.opacity(0.6), lineWidth: 1)
                                )
                        )
                    }
                    Spacer(minLength: 0)
                }
            }

            // Member health & failure cooldown list
            VStack(spacing: 4) {
                ForEach(cast.members.prefix(5)) { member in
                    HStack(spacing: 6) {
                        Rectangle()
                            .fill(member.isInCooldown ? palette.vermilion : palette.yangThunder)
                            .frame(width: 5, height: 5)

                        Text(member.shortName)
                            .font(.system(size: 10.5, weight: .heavy))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)

                        Text(member.displayBadge)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)

                        Spacer()

                        if member.isInCooldown {
                            Text("冷却 \(member.cooldownRemainingSeconds)s")
                                .font(.system(size: 9.2, weight: .black, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.vermilion)
                        } else if let why = member.lastFailureReason, !why.isEmpty {
                            Text(why)
                                .font(.system(size: 9.2, weight: .semibold))
                                .foregroundStyle(palette.goldenLight)
                                .lineLimit(1)
                                .frame(maxWidth: 120, alignment: .trailing)
                        } else {
                            Text(member.writesOK == true ? "可改代码" : "就绪")
                                .font(.system(size: 9.2, weight: .bold))
                                .foregroundStyle(palette.yangThunder)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(member.isInCooldown ? palette.vermilion.opacity(0.09) : palette.elevated.opacity(0.5))
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.5)
                                    .strokeBorder(
                                        member.isInCooldown ? palette.vermilion.opacity(0.55) : palette.inkBorder.opacity(0.45),
                                        lineWidth: 1
                                    )
                            )
                    )
                }
            }
        }
    }

    private func serviceCell(_ svc: LocalServiceStatus) -> some View {
        let dotColor = svc.isRunning ? palette.goldenLight : palette.mutedText.opacity(0.4)

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Rectangle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(svc.kind.displayName)
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundStyle(svc.isRunning ? palette.primaryText : palette.mutedText)
                    .lineLimit(1)
            }

            HStack {
                Text(":\(svc.port)")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(svc.isRunning ? palette.goldenLight : palette.mutedText)
                Spacer()
                Text(svc.isRunning ? "运行" : "未开")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(svc.isRunning ? palette.yangThunder : palette.mutedText)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 3)
                .fill(svc.isRunning ? palette.elevated : palette.codeWell.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(
                            svc.isRunning ? palette.goldenLight.opacity(0.75) : palette.inkBorder.opacity(0.55),
                            lineWidth: svc.isRunning ? 1.6 : 1.1
                        )
                )
        )
    }
}
