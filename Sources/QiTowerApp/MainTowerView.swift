import SwiftUI
import AppKit
import QiTowerCore

@MainActor
private final class TowerDrawerState: ObservableObject {
    @Published var showUtilityDrawer: Bool = false
}

/// Full Guoman comic-panel command deck shared between `MenuBarExtra` popover and Pinned Floating Window.
struct MainTowerView: View {
    @ObservedObject var viewModel: QiTowerViewModel
    let isPinnedContext: Bool

    @StateObject private var drawerState = TowerDrawerState()

    private var palette: GuomanPalette { viewModel.palette }

    var body: some View {
        ZStack {
            HalftoneDotBackground(palette: palette)

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 12)
                    .padding(.top, 11)
                    .padding(.bottom, 8)

                // Cultivation Mode switcher (3 心法)
                cultivationModeStrip
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)

                if let banner = viewModel.statusBanner {
                    statusToast(banner)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 10) {
                        // Pending Talisman Micro-Approvals always take top priority
                        ForEach(viewModel.pendingApprovals) { req in
                            TalismanApprovalView(request: req, viewModel: viewModel)
                        }

                        // Card order adapts to selected Cultivation Mode (心法)
                        switch viewModel.cultivationMode {
                        case .multiAgent:
                            SoftFreezeCardView(viewModel: viewModel)
                            MemorySpiritPoolView(viewModel: viewModel)
                            DiscoveryAndMCPView(viewModel: viewModel)
                            AwayChronicleView(viewModel: viewModel)

                        case .localAlchemy:
                            MemorySpiritPoolView(viewModel: viewModel)
                            DiscoveryAndMCPView(viewModel: viewModel)
                            SoftFreezeCardView(viewModel: viewModel)
                            AwayChronicleView(viewModel: viewModel)

                        case .nightWatch:
                            AwayChronicleView(viewModel: viewModel)
                            MemorySpiritPoolView(viewModel: viewModel)
                            SoftFreezeCardView(viewModel: viewModel)
                            DiscoveryAndMCPView(viewModel: viewModel)
                        }

                        if drawerState.showUtilityDrawer {
                            utilityDrawer
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    .padding(.trailing, 3) // room for 3px hard comic shadows
                }

                footerBar
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(palette.panel.opacity(0.95))
                    .overlay(
                        Rectangle()
                            .fill(palette.inkBorder)
                            .frame(height: 2),
                        alignment: .top
                    )
            }
        }
        .frame(width: 424, height: isPinnedContext ? 632 : 596)
        .overlay(
            RoundedRectangle(cornerRadius: isPinnedContext ? 6 : 0)
                .strokeBorder(palette.inkBorder, lineWidth: isPinnedContext ? 2.5 : 0)
        )
        .clipShape(RoundedRectangle(cornerRadius: isPinnedContext ? 6 : 0))
        .preferredColorScheme(viewModel.theme == .xuanYe ? .dark : .light)
        .onAppear {
            if !isPinnedContext {
                viewModel.setPopoverVisible(true)
            }
        }
        .onDisappear {
            if !isPinnedContext {
                viewModel.setPopoverVisible(false)
            }
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        let modeAccent = palette.accent(for: viewModel.cultivationMode)

        return HStack(spacing: 8) {
            QiTowerLogoMark(
                strokeColor: palette.primaryText,
                accentColor: modeAccent,
                size: 24
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("炁塔")
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(palette.primaryText)
                    Text("QiTower")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(modeAccent)
                    VermilionSealView(character: "炁", color: palette.vermilion, size: 15, filled: true)
                }
                Text(viewModel.cultivationMode.subtitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            // One-click theme switch (玄夜墨金 / 宣纸昼间)
            Button {
                viewModel.toggleTheme()
            } label: {
                HStack(spacing: 4) {
                    VermilionSealView(
                        character: viewModel.theme.shortSeal,
                        color: palette.goldenLight,
                        size: 15,
                        filled: true
                    )
                    Text(viewModel.theme == .xuanYe ? "墨金" : "宣纸")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(palette.primaryText)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 3)
                        .fill(palette.panel)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(palette.inkBorder, lineWidth: 1.6)
                        )
                )
            }
            .buttonStyle(.plain)
            .help("一键切换「玄夜墨金 / 宣纸昼间」")

            // Pin / Close floating command deck toggle
            Button {
                if isPinnedContext {
                    viewModel.hidePinnedWindow()
                } else {
                    viewModel.togglePinnedWindow()
                }
            } label: {
                Text(isPinnedContext ? "收窗" : (viewModel.isPinnedWindowVisible ? "已钉" : "钉住"))
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(
                        viewModel.isPinnedWindowVisible && !isPinnedContext
                            ? Color(hex: 0x0D0F14)
                            : palette.primaryText
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 3)
                            .fill(
                                viewModel.isPinnedWindowVisible && !isPinnedContext
                                    ? palette.goldenLight
                                    : palette.panel
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(palette.inkBorder, lineWidth: 1.6)
                            )
                    )
            }
            .buttonStyle(.plain)
            .help("钉住或收起悬浮窗 (全局热键 ⌥Space)")
        }
    }

    // MARK: - 3 Cultivation Modes Strip (心法)

    private var cultivationModeStrip: some View {
        HStack(spacing: 7) {
            ForEach(CultivationMode.allCases) { mode in
                let isSelected = viewModel.cultivationMode == mode
                let accent = palette.accent(for: mode)

                Button {
                    viewModel.selectCultivationMode(mode)
                } label: {
                    HStack(spacing: 5) {
                        VermilionSealView(
                            character: mode.sealCharacter,
                            color: isSelected ? accent : palette.mutedText,
                            size: 16,
                            filled: isSelected
                        )
                        Text(mode.title)
                            .font(.system(size: 10.5, weight: isSelected ? .black : .bold))
                            .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                    .background(
                        ZStack {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(palette.hardShadow)
                                    .offset(x: 2, y: 2)
                            }
                            RoundedRectangle(cornerRadius: 3)
                                .fill(isSelected ? palette.panel : palette.elevated.opacity(0.65))
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(isSelected ? accent : palette.inkBorder, lineWidth: isSelected ? 2 : 1.3)
                        }
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Status Toast

    private func statusToast(_ message: String) -> some View {
        HStack(spacing: 6) {
            VermilionSealView(character: "令", color: palette.goldenLight, size: 15, filled: true)
            Text(message)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .comicPanel(palette: palette, border: palette.goldenLight, shadowOffset: 2)
    }

    // MARK: - Utility & Hook Configuration Drawer

    private var utilityDrawer: some View {
        VStack(alignment: .leading, spacing: 9) {
            GuomanSectionHeader(
                seal: "阵",
                title: "符箓挂载与演武",
                badge: viewModel.hookStatus.label,
                accentColor: palette.vermilion,
                palette: palette
            )

            // Claude Code Hook Install / Uninstall
            HStack(spacing: 6) {
                Button {
                    viewModel.installClaudeHooks()
                } label: {
                    actionChipLabel("挂载 Claude Hook", highlight: !viewModel.hookStatus.isHealthy, accent: palette.goldenLight)
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.uninstallClaudeHooks(restoreBackup: false)
                } label: {
                    actionChipLabel("卸载 Hook", highlight: false, accent: palette.inkBorder)
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.uninstallClaudeHooks(restoreBackup: true)
                } label: {
                    actionChipLabel("还原 .bak", highlight: false, accent: palette.vermilion)
                }
                .buttonStyle(.plain)
            }

            // Floating Capsule & Launch at Login toggles
            HStack(spacing: 6) {
                Button {
                    viewModel.toggleCapsuleEnabled()
                } label: {
                    actionChipLabel(
                        viewModel.isCapsuleEnabled ? "灵炁胶囊：开" : "灵炁胶囊：关",
                        highlight: viewModel.isCapsuleEnabled,
                        accent: palette.yangThunder
                    )
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.toggleLaunchAtLogin()
                } label: {
                    actionChipLabel(
                        viewModel.launchAtLoginEnabled ? "开机自启：开" : "开机自启：关",
                        highlight: viewModel.launchAtLoginEnabled,
                        accent: palette.mysticPurple
                    )
                }
                .buttonStyle(.plain)
            }

            // Dry-run demo approvals for verifying ⌘↵ & 0.8s Hold-to-Seal
            HStack(spacing: 6) {
                Button {
                    viewModel.triggerDemoApproval(highRisk: false)
                } label: {
                    actionChipLabel("试演常规符印 (⌘↵)", highlight: false, accent: palette.goldenLight)
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.triggerDemoApproval(highRisk: true)
                } label: {
                    actionChipLabel("试演高危镇印 (0.8s)", highlight: false, accent: palette.vermilion)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(11)
        .comicPanel(palette: palette)
    }

    private func actionChipLabel(_ text: String, highlight: Bool, accent: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(highlight ? Color(hex: 0x0D0F14) : palette.primaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(highlight ? accent : palette.elevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 2.5)
                            .strokeBorder(highlight ? palette.inkBorder : accent.opacity(0.8), lineWidth: 1.3)
                    )
            )
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text(viewModel.hotKeyRegistered ? "⌥Space 唤窗" : "热键未占")
                .font(.system(size: 9.8, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.secondaryText)

            Text("·")
                .foregroundStyle(palette.mutedText)

            Text("收起 0 定时器休眠")
                .font(.system(size: 9.8, weight: .bold))
                .foregroundStyle(palette.yangThunder)

            Spacer()

            Button {
                Task { await viewModel.refreshAll(includeDiscovery: true) }
            } label: {
                Text("巡检")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.primaryText)
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    drawerState.showUtilityDrawer.toggle()
                }
            } label: {
                Text(drawerState.showUtilityDrawer ? "收阵" : "阵法设置")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.goldenLight)
            }
            .buttonStyle(.plain)

            Button {
                NSApp.terminate(nil)
            } label: {
                Text("退出")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.vermilion)
            }
            .buttonStyle(.plain)
        }
    }
}
