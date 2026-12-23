import SwiftUI
import QiTowerCore

@MainActor
private final class ApprovalInputState: ObservableObject {
    @Published var guidanceText: String = ""
    @Published var showGuidanceInput: Bool = false
}

/// 符印就地微审批 (Talisman In-Place Micro-Approval):
/// - Standard commands: one-click / ⌘↵ Allow + inline "驳并传音纠偏" (Deny with correction guidance).
/// - High-risk commands (rm -rf / --force / sudo / .env / ...): disables ⌘↵ and mandates a 0.8s
///   continuous press-and-hold "长按镇印" gesture to prevent accidental execution.
/// - Displays live 45s Fail-Open countdown bar so host terminal never deadlocks.
struct TalismanApprovalView: View {
    let request: ApprovalRequest
    @ObservedObject var viewModel: QiTowerViewModel

    @StateObject private var inputState = ApprovalInputState()

    private var palette: GuomanPalette { viewModel.palette }

    private var remainingSeconds: TimeInterval {
        max(0, request.expiresAt.timeIntervalSince(viewModel.clockTick))
    }

    private var remainingRatio: Double {
        guard request.timeoutSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, remainingSeconds / request.timeoutSeconds))
    }

    var body: some View {
        let borderAccent = request.risk.isHighRisk ? palette.vermilion : palette.goldenLight

        VStack(alignment: .leading, spacing: 9) {
            // Header with seal + agent + Fail-Open timer
            HStack(spacing: 7) {
                VermilionSealView(
                    character: request.risk.isHighRisk ? "禁" : "敕",
                    color: borderAccent,
                    size: 21,
                    filled: true
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(request.risk.isHighRisk ? "高危敕令 · 镇印防误触" : "符印微审批 · \(request.toolName)")
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(request.risk.isHighRisk ? palette.vermilion : palette.primaryText)
                    Text("\(request.agentName) · \(shortDirectory)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(String(format: "%.0fs", ceil(remainingSeconds)))
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(remainingSeconds < 10 ? palette.vermilion : borderAccent)
                    Text("逾时退回终端")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(palette.mutedText)
                }
            }

            // 45s Fail-Open countdown vector bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(palette.codeWell)
                    Rectangle()
                        .fill(borderAccent)
                        .frame(width: geo.size.width * remainingRatio)
                }
                .overlay(Rectangle().stroke(palette.inkBorder, lineWidth: 1.2))
            }
            .frame(height: 5)

            // High-risk matched rules chips
            if request.risk.isHighRisk {
                HStack(spacing: 5) {
                    Text("命中禁戒:")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(palette.vermilion)
                    ForEach(request.risk.matchedRules, id: \.self) { rule in
                        Text(rule)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(hex: 0xFBF7EC))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 2).fill(palette.vermilion))
                    }
                    Spacer()
                }
            }

            // Monospace command payload preview
            ScrollView(.vertical, showsIndicators: false) {
                Text(request.commandPreview)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 68)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(palette.codeWell)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(palette.inkBorder, lineWidth: 1.5)
                    )
            )

            // Inline voice-transmission guidance field (传音纠偏)
            if inputState.showGuidanceInput {
                HStack(spacing: 6) {
                    TextField("输入传音纠偏指令（将随驳回发回 Agent）...", text: $inputState.guidanceText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 3)
                                .fill(palette.elevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3)
                                        .strokeBorder(palette.yangThunder, lineWidth: 1.6)
                                )
                        )
                        .onSubmit {
                            submitDenyWithGuidance()
                        }

                    Button {
                        submitDenyWithGuidance()
                    } label: {
                        Text("发送纠偏")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(Color(hex: 0xFBF7EC))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(palette.vermilion)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 3)
                                            .strokeBorder(palette.inkBorder, lineWidth: 1.5)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Action row: High-risk requires 0.8s Hold-to-Seal; normal allows ⌘↵
            if request.risk.isHighRisk {
                VStack(spacing: 7) {
                    HoldToSealButton(
                        title: "长按镇印 0.8s · 破禁允行",
                        holdDuration: 0.8,
                        palette: palette
                    ) {
                        viewModel.resolveApproval(id: request.id, action: .allow)
                    }

                    HStack(spacing: 7) {
                        denyGuidanceToggleButton
                        passthroughButton
                    }
                }
            } else {
                HStack(spacing: 7) {
                    Button {
                        viewModel.resolveApproval(id: request.id, action: .allow)
                    } label: {
                        HStack(spacing: 5) {
                            Text("允行")
                                .font(.system(size: 11.5, weight: .black))
                            Text("⌘↵")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .opacity(0.85)
                        }
                        .foregroundStyle(Color(hex: 0x0D0F14))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 3)
                                .fill(palette.goldenLight)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3)
                                        .strokeBorder(palette.inkBorder, lineWidth: 1.8)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: .command)

                    denyGuidanceToggleButton
                    passthroughButton
                }
            }
        }
        .padding(11)
        .comicPanel(
            palette: palette,
            border: borderAccent,
            fill: palette.panel,
            shadowOffset: 3.5
        )
    }

    private var denyGuidanceToggleButton: some View {
        Button {
            if inputState.showGuidanceInput && !inputState.guidanceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                submitDenyWithGuidance()
            } else {
                withAnimation(.easeInOut(duration: 0.14)) {
                    inputState.showGuidanceInput.toggle()
                }
            }
        } label: {
            Text(inputState.showGuidanceInput ? "收起传音" : "驳并传音纠偏")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(palette.vermilion)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 3)
                        .fill(palette.vermilion.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(palette.vermilion, lineWidth: 1.6)
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var passthroughButton: some View {
        Button {
            viewModel.resolveApproval(id: request.id, action: .passthrough)
        } label: {
            Text("退回终端")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 3)
                        .fill(palette.elevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(palette.inkBorder, lineWidth: 1.4)
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var shortDirectory: String {
        if request.workingDirectory.isEmpty { return "~" }
        return URL(fileURLWithPath: request.workingDirectory).lastPathComponent
    }

    private func submitDenyWithGuidance() {
        let msg = inputState.guidanceText.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.resolveApproval(
            id: request.id,
            action: .deny,
            guidance: msg.isEmpty ? nil : msg
        )
    }
}
