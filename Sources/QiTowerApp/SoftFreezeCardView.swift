import SwiftUI
import QiTowerCore

/// 定身软冻结卡 (Soft-Freeze Card):
/// Zero-fork `libproc` + `~/.claude/projects` tail-scanned agent rows with one-click SIGSTOP / SIGCONT.
struct SoftFreezeCardView: View {
    @ObservedObject var viewModel: QiTowerViewModel

    private var palette: GuomanPalette { viewModel.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GuomanSectionHeader(
                seal: "定",
                title: "定身软冻结 · 活阵进程",
                badge: "\(viewModel.agents.count) 活 · \(viewModel.frozenAgentCount) 定",
                accentColor: palette.yangThunder,
                palette: palette
            )

            if viewModel.agents.isEmpty {
                HStack(spacing: 8) {
                    Text("未扫到运行中的 AI Agent 或本地推理进程")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.mutedText)
                    Spacer()
                    Text("libproc 零 fork")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.mutedText)
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(viewModel.agents.prefix(6)) { agent in
                        agentRow(agent)
                    }
                }
            }
        }
        .padding(11)
        .comicPanel(palette: palette)
    }

    private func agentRow(_ agent: AgentProcessInfo) -> some View {
        let stateColor: Color = {
            switch agent.state {
            case .waitingApproval: return palette.vermilion
            case .frozen: return palette.mysticPurple
            case .active: return palette.yangThunder
            case .idle: return palette.mutedText
            }
        }()

        return HStack(spacing: 8) {
            // Vertical Qi bar indicator
            RoundedRectangle(cornerRadius: 1)
                .fill(stateColor)
                .frame(width: 3, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agent.displayTitle)
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)

                    Text(agent.state.label)
                        .font(.system(size: 9.2, weight: .black))
                        .foregroundStyle(stateColor)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 2)
                                .fill(stateColor.opacity(0.14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2)
                                        .strokeBorder(stateColor.opacity(0.65), lineWidth: 1)
                                )
                        )

                    Spacer()

                    Text("PID \(agent.pid)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.mutedText)

                    Text(ByteFormatting.compactMegabytes(agent.rssBytes))
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.primaryText)
                }

                HStack(spacing: 6) {
                    Text(agent.projectLabel)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)

                    if let diff = agent.gitDiffSummary, !diff.isEmpty {
                        Text(diff)
                            .font(.system(size: 9.2, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(palette.yangThunder)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background(
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(palette.yangThunder.opacity(0.12))
                            )
                            .lineLimit(1)
                    }

                    if let activity = agent.latestActivity, !activity.isEmpty {
                        Text("· \(activity)")
                            .font(.system(size: 9.8, weight: .regular))
                            .foregroundStyle(palette.mutedText)
                            .lineLimit(1)
                    }
                    Spacer()
                }
            }

            Button {
                viewModel.toggleFreeze(agent: agent)
            } label: {
                Text(agent.isFrozen ? "解封" : "定身")
                    .font(.system(size: 10.5, weight: .black))
                    .foregroundStyle(agent.isFrozen ? Color(hex: 0xFBF7EC) : palette.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(agent.isFrozen ? palette.mysticPurple : palette.elevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.5)
                                    .strokeBorder(agent.isFrozen ? palette.mysticPurple : palette.inkBorder, lineWidth: 1.5)
                            )
                    )
            }
            .buttonStyle(.plain)
            .help(agent.isFrozen ? "发送 SIGCONT 恢复进程执行" : "发送 SIGSTOP 软冻结进程释放算力")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 3)
                .fill(palette.elevated.opacity(agent.isFrozen ? 0.85 : 0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(palette.inkBorder.opacity(0.6), lineWidth: 1.2)
                )
        )
    }
}
