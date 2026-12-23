import SwiftUI
import QiTowerCore

/// 浮动无焦点灵炁胶囊 (Floating Focus-Free Spirit Capsule):
/// - Idle: compact draggable pill showing vector pagoda sigil, unified memory %, live agent count, and mode seal.
/// - Active Approval: seamlessly expands in place to render `TalismanApprovalView` without switching desktops.
struct SpiritCapsuleView: View {
    @ObservedObject var viewModel: QiTowerViewModel

    private var palette: GuomanPalette { viewModel.palette }

    var body: some View {
        Group {
            if let topApproval = viewModel.pendingApprovals.first {
                VStack(alignment: .leading, spacing: 6) {
                    TalismanApprovalView(request: topApproval, viewModel: viewModel)
                    if viewModel.pendingApprovals.count > 1 {
                        Text("队列中尚有 \(viewModel.pendingApprovals.count - 1) 道待批符印")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.goldenLight)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .comicPanel(palette: palette, shadowOffset: 2)
                    }
                }
                .padding(6)
            } else {
                compactPill
                    .padding(4)
            }
        }
        .preferredColorScheme(viewModel.theme == .xuanYe ? .dark : .light)
    }

    private var compactPill: some View {
        let modeAccent = palette.accent(for: viewModel.cultivationMode)
        let memPct = Int((viewModel.memory.usedRatio * 100.0).rounded())

        return HStack(spacing: 8) {
            QiTowerLogoMark(
                strokeColor: palette.primaryText,
                accentColor: modeAccent,
                size: 16
            )

            Text("炁塔")
                .font(.system(size: 11, weight: .black))
                .foregroundStyle(palette.primaryText)

            Rectangle()
                .fill(palette.inkBorder)
                .frame(width: 1.5, height: 14)

            // Memory ratio
            HStack(spacing: 3) {
                Text("池")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundStyle(palette.mutedText)
                Text("\(memPct)%")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.pressureColor(viewModel.memory.pressure))
            }

            // Active agents
            HStack(spacing: 3) {
                Text("阵")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundStyle(palette.mutedText)
                Text("\(viewModel.agents.count)")
                    .font(.system(size: 11, weight: .black, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(palette.yangThunder)
            }

            if viewModel.unreadAwayCount > 0 {
                VermilionSealView(
                    character: "\(min(viewModel.unreadAwayCount, 9))",
                    color: palette.vermilion,
                    size: 16,
                    filled: true
                )
            }

            Spacer(minLength: 2)

            Button {
                viewModel.togglePinnedWindow()
            } label: {
                VermilionSealView(
                    character: viewModel.cultivationMode.sealCharacter,
                    color: modeAccent,
                    size: 18,
                    filled: true
                )
            }
            .buttonStyle(.plain)
            .help("展开或收起钉住悬浮窗 (⌥Space)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 256, height: 32)
        .comicPanel(
            palette: palette,
            border: viewModel.memory.pressure == .critical ? palette.vermilion : palette.inkBorder,
            shadowOffset: 2.5,
            cornerRadius: 4
        )
    }
}
