import SwiftUI
import QiTowerCore

/// 离席记事 (Away Chronicle):
/// Powered by IOKit `HIDIdleTime` idle detection + incoming Stop / Notification / Memory / Report events.
struct AwayChronicleView: View {
    @ObservedObject var viewModel: QiTowerViewModel

    private var palette: GuomanPalette { viewModel.palette }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                GuomanSectionHeader(
                    seal: "记",
                    title: "离开期间记录",
                    badge: viewModel.unreadAwayCount > 0 ? "\(viewModel.unreadAwayCount) 条未读" : "无新动态",
                    accentColor: palette.mysticPurple,
                    palette: palette
                )

                if !viewModel.awayEvents.isEmpty {
                    Button {
                        if viewModel.unreadAwayCount > 0 {
                            viewModel.markAllAwayEventsRead()
                        } else {
                            viewModel.clearAwayEvents()
                        }
                    } label: {
                        Text(viewModel.unreadAwayCount > 0 ? "全部已读" : "清空")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(palette.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(palette.elevated)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 2)
                                            .strokeBorder(palette.inkBorder, lineWidth: 1.2)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            if let awaySec = viewModel.lastAwayDurationSeconds {
                HStack(spacing: 6) {
                    VermilionSealView(character: "归", color: palette.goldenLight, size: 16, filled: false)
                    Text("你离开了 \(ByteFormatting.durationCompact(awaySec))，期间动态已自动记下")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.goldenLight)
                    Spacer()
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(palette.goldenLight.opacity(0.10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2.5)
                                .strokeBorder(palette.goldenLight.opacity(0.55), lineWidth: 1.2)
                        )
                )
            }

            if viewModel.awayEvents.isEmpty {
                Text("暂无新记录。开启 Claude 审批连接或使用 qitower-hook report 后将自动记录。")
                    .font(.system(size: 10.8, weight: .medium))
                    .foregroundStyle(palette.mutedText)
                    .padding(.vertical, 4)
            } else {
                let limit = viewModel.cultivationMode == .nightWatch ? 6 : 3
                VStack(spacing: 5) {
                    ForEach(viewModel.awayEvents.prefix(limit)) { event in
                        eventRow(event)
                    }
                }
            }
        }
        .padding(11)
        .comicPanel(palette: palette)
    }

    private func eventRow(_ event: AwayEvent) -> some View {
        let color: Color = {
            switch event.category {
            case .completion: return palette.yangThunder
            case .notification: return palette.goldenLight
            case .approvalTimeout, .memoryAlert: return palette.vermilion
            case .agentReport: return palette.mysticPurple
            }
        }()

        return HStack(alignment: .top, spacing: 7) {
            VermilionSealView(
                character: event.category.sealText,
                color: color,
                size: 17,
                filled: event.unread
            )
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(event.title)
                        .font(.system(size: 11, weight: event.unread ? .heavy : .semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                    Text(Self.timeFormatter.string(from: event.timestamp))
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.mutedText)
                }

                Text("\(event.agentName) · \(event.detail)")
                    .font(.system(size: 9.8, weight: .regular, design: .monospaced))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 2.5)
                .fill(event.unread ? palette.elevated : palette.elevated.opacity(0.42))
        )
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
