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
                seal: "察",
                title: "自动巡检 · 本地炁口",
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

            // Cross-client duplicate MCP memory audit
            if !disc.mcpDuplicates.isEmpty {
                Divider().overlay(palette.inkBorder.opacity(0.45))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VermilionSealView(character: "冗", color: palette.vermilion, size: 16, filled: true)
                        Text("跨客户端重复 MCP 体检")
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
                    Text("MCP 内存体检：未发现跨客户端重复常驻冗余")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Text("工具 \(disc.tools.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.mutedText)
                }
            }
        }
        .padding(11)
        .comicPanel(palette: palette)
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
                Text(svc.isRunning ? "通" : "寂")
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
