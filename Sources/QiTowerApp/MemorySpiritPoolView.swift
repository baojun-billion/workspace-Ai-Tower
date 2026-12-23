import SwiftUI
import QiTowerCore

/// Unified Memory Spirit Pool segmented vector ribbon (统一内存灵池色带)
/// + Ollama loaded weights inspector with one-click `keep_alive: 0` unload.
struct MemorySpiritPoolView: View {
    @ObservedObject var viewModel: QiTowerViewModel

    private var palette: GuomanPalette { viewModel.palette }
    private var mem: UnifiedMemorySnapshot { viewModel.memory }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GuomanSectionHeader(
                seal: mem.pressure.seal,
                title: "统一内存灵池",
                badge: "\(ByteFormatting.gibibytes(mem.usedBytes)) / \(ByteFormatting.gibibytes(mem.totalBytes))",
                accentColor: palette.pressureColor(mem.pressure),
                palette: palette
            )

            // Segmented pure-vector Qi ribbon with 2px ink borders
            GeometryReader { geo in
                let total = max(Double(mem.totalBytes), 1.0)
                let wiredW = geo.size.width * (Double(mem.wiredBytes) / total)
                let ollamaW = geo.size.width * (Double(mem.ollamaBytes) / total)
                let appW = geo.size.width * (Double(mem.nonOllamaAppBytes) / total)
                let compW = geo.size.width * (Double(mem.compressedBytes) / total)

                HStack(spacing: 1) {
                    if wiredW > 1 {
                        Rectangle().fill(palette.vermilion)
                            .frame(width: wiredW)
                    }
                    if ollamaW > 1 {
                        Rectangle().fill(palette.goldenLight)
                            .frame(width: ollamaW)
                    }
                    if appW > 1 {
                        Rectangle().fill(palette.yangThunder)
                            .frame(width: appW)
                    }
                    if compW > 1 {
                        Rectangle().fill(palette.mysticPurple)
                            .frame(width: compW)
                    }
                    Rectangle().fill(palette.codeWell)
                }
                .clipShape(RoundedRectangle(cornerRadius: 2.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5)
                        .strokeBorder(palette.inkBorder, lineWidth: 2)
                )
            }
            .frame(height: 16)

            // Tabular numeric legend
            HStack(spacing: 10) {
                legendChip(color: palette.vermilion, label: "联动", bytes: mem.wiredBytes)
                legendChip(color: palette.goldenLight, label: "权重", bytes: mem.ollamaBytes)
                legendChip(color: palette.yangThunder, label: "应用", bytes: mem.nonOllamaAppBytes)
                legendChip(color: palette.mysticPurple, label: "压缩", bytes: mem.compressedBytes)
                Spacer()
                Text(mem.pressure.label)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(palette.pressureColor(mem.pressure))
            }

            // Loaded Ollama weights with graceful `keep_alive: 0` unload controls
            if !viewModel.ollamaModels.isEmpty {
                Divider().overlay(palette.inkBorder.opacity(0.45))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Ollama 驻留丹炉")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(palette.secondaryText)
                        Spacer()
                        Button {
                            viewModel.unloadAllOllamaModels()
                        } label: {
                            Text(viewModel.isUnloadingOllama ? "散炁中..." : "全卸 keep_alive:0")
                                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .foregroundStyle(palette.goldenLight)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 2.5)
                                        .fill(palette.goldenLight.opacity(0.14))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 2.5)
                                                .strokeBorder(palette.goldenLight, lineWidth: 1.4)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isUnloadingOllama)
                    }

                    ForEach(viewModel.ollamaModels) { model in
                        HStack(spacing: 8) {
                            Text(model.name)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                            if !model.parameterSize.isEmpty {
                                Text(model.parameterSize)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(palette.mutedText)
                            }
                            Spacer()
                            Text(model.formattedSize)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.goldenLight)
                            Button {
                                viewModel.unloadOllamaModel(model.name)
                            } label: {
                                Text("散炁")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(palette.primaryText)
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
                            .disabled(viewModel.isUnloadingOllama)
                        }
                    }
                }
            }
        }
        .padding(11)
        .comicPanel(palette: palette)
    }

    private func legendChip(color: Color, label: String, bytes: UInt64) -> some View {
        HStack(spacing: 4) {
            Rectangle()
                .fill(color)
                .frame(width: 7, height: 7)
                .overlay(Rectangle().stroke(palette.inkBorder, lineWidth: 0.8))
            Text("\(label) \(ByteFormatting.compactMegabytes(bytes))")
                .font(.system(size: 9.8, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
        }
    }
}
