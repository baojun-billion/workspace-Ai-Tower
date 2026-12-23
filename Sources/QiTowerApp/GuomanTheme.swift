import SwiftUI
import QiTowerCore

// MARK: - Guoman Color Palette (玄夜墨金 / 宣纸昼间)

struct GuomanPalette {
    let mode: QiThemeMode

    // Surfaces
    var canvas: Color {
        mode == .xuanYe ? Color(hex: 0x0D0F14) : Color(hex: 0xF3ECDC)
    }

    var panel: Color {
        mode == .xuanYe ? Color(hex: 0x151821) : Color(hex: 0xFBF7EC)
    }

    var elevated: Color {
        mode == .xuanYe ? Color(hex: 0x1C202C) : Color(hex: 0xEFE6D1)
    }

    var codeWell: Color {
        mode == .xuanYe ? Color(hex: 0x0A0C10) : Color(hex: 0xE7DEC7)
    }

    // Ink & Comic Linework
    var inkBorder: Color {
        mode == .xuanYe ? Color(hex: 0x3A3F52) : Color(hex: 0x1B1714)
    }

    var strongInk: Color {
        mode == .xuanYe ? Color(hex: 0xF5B731) : Color(hex: 0x1B1714)
    }

    var hardShadow: Color {
        mode == .xuanYe ? Color(hex: 0x030407) : Color(hex: 0x1B1714).opacity(0.88)
    }

    var halftoneDot: Color {
        mode == .xuanYe ? Color(hex: 0xF5B731).opacity(0.045) : Color(hex: 0x1B1714).opacity(0.055)
    }

    // Typography
    var primaryText: Color {
        mode == .xuanYe ? Color(hex: 0xF3EEE1) : Color(hex: 0x1B1714)
    }

    var secondaryText: Color {
        mode == .xuanYe ? Color(hex: 0xA2A8BA) : Color(hex: 0x574E42)
    }

    var mutedText: Color {
        mode == .xuanYe ? Color(hex: 0x6F768A) : Color(hex: 0x827766)
    }

    // Four Canonical Qi Accents (金光 / 阳五雷 / 朱砂 / 玄紫)
    /// 金光咒 — Golden Light
    var goldenLight: Color {
        mode == .xuanYe ? Color(hex: 0xF5B731) : Color(hex: 0xB87700)
    }

    /// 阳五雷 — Yang Five-Thunder Cyan
    var yangThunder: Color {
        mode == .xuanYe ? Color(hex: 0x38BDF8) : Color(hex: 0x0369A1)
    }

    /// 朱砂印 — Cinnabar Vermilion
    var vermilion: Color {
        mode == .xuanYe ? Color(hex: 0xE63946) : Color(hex: 0xC6202E)
    }

    /// 玄紫炁 — Mystic Purple
    var mysticPurple: Color {
        mode == .xuanYe ? Color(hex: 0xA855F7) : Color(hex: 0x6D28D9)
    }

    func accent(for cultivation: CultivationMode) -> Color {
        switch cultivation {
        case .multiAgent: return yangThunder
        case .localAlchemy: return goldenLight
        case .nightWatch: return mysticPurple
        }
    }

    func pressureColor(_ level: MemoryPressureLevel) -> Color {
        switch level {
        case .normal: return yangThunder
        case .warning: return goldenLight
        case .critical: return vermilion
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - Subtle Halftone Manga Screentone Pattern (Pure Vector Canvas)

struct HalftoneDotBackground: View {
    let palette: GuomanPalette
    var spacing: CGFloat = 9
    var dotRadius: CGFloat = 0.85

    var body: some View {
        ZStack {
            palette.canvas
            Canvas { context, size in
                let dotColor = palette.halftoneDot
                let step = spacing
                var y: CGFloat = step * 0.5
                var row = 0
                while y < size.height {
                    var x: CGFloat = (row % 2 == 0) ? (step * 0.5) : step
                    while x < size.width {
                        let rect = CGRect(
                            x: x - dotRadius,
                            y: y - dotRadius,
                            width: dotRadius * 2,
                            height: dotRadius * 2
                        )
                        context.fill(Path(ellipseIn: rect), with: .color(dotColor))
                        x += step
                    }
                    y += step
                    row += 1
                }
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - 2px Ink Comic Frame + Hard Offset Shadow

struct ComicPanelModifier: ViewModifier {
    let palette: GuomanPalette
    var borderColor: Color? = nil
    var fillColor: Color? = nil
    var shadowOffset: CGFloat = 3
    var cornerRadius: CGFloat = 4

    func body(content: Content) -> some View {
        let stroke = borderColor ?? palette.inkBorder
        let fill = fillColor ?? palette.panel

        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(palette.hardShadow)
                        .offset(x: shadowOffset, y: shadowOffset)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fill)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(stroke, lineWidth: 2)
                }
            )
    }
}

extension View {
    func comicPanel(
        palette: GuomanPalette,
        border: Color? = nil,
        fill: Color? = nil,
        shadowOffset: CGFloat = 3,
        cornerRadius: CGFloat = 4
    ) -> some View {
        modifier(
            ComicPanelModifier(
                palette: palette,
                borderColor: border,
                fillColor: fill,
                shadowOffset: shadowOffset,
                cornerRadius: cornerRadius
            )
        )
    }
}

// MARK: - Vermilion Square Seal Stamp (朱砂方印 · Pure Vector)

struct VermilionSealView: View {
    let character: String
    var color: Color
    var size: CGFloat = 22
    var filled: Bool = true

    var body: some View {
        ZStack {
            if filled {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(color)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                    .padding(1.5)
            } else {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .strokeBorder(color, lineWidth: 1.8)
            }

            Text(character)
                .font(.system(size: size * 0.56, weight: .black, design: .serif))
                .foregroundStyle(filled ? Color(hex: 0xFBF7EC) : color)
                .offset(y: -0.5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Pure Vector Pagoda & Qi Sigil Logo Mark

struct QiTowerLogoMark: View {
    let strokeColor: Color
    let accentColor: Color
    var size: CGFloat = 20

    var body: some View {
        Canvas { context, sz in
            let w = sz.width
            let h = sz.height
            let cx = w * 0.5

            // Outer octagonal talisman frame
            var frame = Path()
            let inset: CGFloat = 1.4
            let cut: CGFloat = w * 0.22
            frame.move(to: CGPoint(x: inset + cut, y: inset))
            frame.addLine(to: CGPoint(x: w - inset - cut, y: inset))
            frame.addLine(to: CGPoint(x: w - inset, y: inset + cut))
            frame.addLine(to: CGPoint(x: w - inset, y: h - inset - cut))
            frame.addLine(to: CGPoint(x: w - inset - cut, y: h - inset))
            frame.addLine(to: CGPoint(x: inset + cut, y: h - inset))
            frame.addLine(to: CGPoint(x: inset, y: h - inset - cut))
            frame.addLine(to: CGPoint(x: inset, y: inset + cut))
            frame.closeSubpath()
            context.stroke(frame, with: .color(strokeColor), lineWidth: 1.6)

            // Three-tier stylized Qi Pagoda silhouette
            var spire = Path()
            // Spire tip
            spire.move(to: CGPoint(x: cx, y: h * 0.17))
            spire.addLine(to: CGPoint(x: cx, y: h * 0.80))
            // Upper eaves
            spire.move(to: CGPoint(x: cx - w * 0.17, y: h * 0.34))
            spire.addLine(to: CGPoint(x: cx, y: h * 0.24))
            spire.addLine(to: CGPoint(x: cx + w * 0.17, y: h * 0.34))
            // Middle eaves
            spire.move(to: CGPoint(x: cx - w * 0.24, y: h * 0.54))
            spire.addLine(to: CGPoint(x: cx, y: h * 0.43))
            spire.addLine(to: CGPoint(x: cx + w * 0.24, y: h * 0.54))
            // Base eaves
            spire.move(to: CGPoint(x: cx - w * 0.30, y: h * 0.74))
            spire.addLine(to: CGPoint(x: cx, y: h * 0.62))
            spire.addLine(to: CGPoint(x: cx + w * 0.30, y: h * 0.74))

            context.stroke(
                spire,
                with: .color(accentColor),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter)
            )
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Section Title Header Bar

struct GuomanSectionHeader: View {
    let seal: String
    let title: String
    let badge: String?
    let accentColor: Color
    let palette: GuomanPalette

    var body: some View {
        HStack(spacing: 7) {
            VermilionSealView(character: seal, color: accentColor, size: 19, filled: true)
            Text(title)
                .font(.system(size: 12.5, weight: .heavy))
                .foregroundStyle(palette.primaryText)
            Spacer()
            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(accentColor.opacity(0.13))
                            .overlay(
                                RoundedRectangle(cornerRadius: 2.5)
                                    .strokeBorder(accentColor.opacity(0.65), lineWidth: 1.2)
                            )
                    )
            }
        }
    }
}

// MARK: - 0.8s Continuous Press-and-Hold Seal Button (高危长按镇印)

@MainActor
private final class HoldToSealController: ObservableObject {
    @Published var isPressing = false
    @Published var progress: Double = 0.0
    @Published var confirmed = false

    private var holdStartDate: Date?
    private var holdTimer: Timer?

    func beginHold(duration: TimeInterval, onConfirmed: @escaping () -> Void) {
        guard !isPressing && !confirmed else { return }
        isPressing = true
        holdStartDate = Date()
        progress = 0.0
        holdTimer?.invalidate()

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] activeTimer in
            guard let self else {
                activeTimer.invalidate()
                return
            }
            Task { @MainActor [weak self] in
                guard let self, let start = self.holdStartDate else { return }
                let elapsed = Date().timeIntervalSince(start)
                let ratio = min(1.0, elapsed / duration)
                self.progress = ratio
                if ratio >= 1.0 {
                    self.confirmed = true
                    self.holdTimer?.invalidate()
                    self.holdTimer = nil
                    self.isPressing = false
                    onConfirmed()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    func cancelHold() {
        holdTimer?.invalidate()
        holdTimer = nil
        isPressing = false
        holdStartDate = nil
        if !confirmed {
            withAnimation(.easeOut(duration: 0.14)) {
                progress = 0.0
            }
        }
    }
}

struct HoldToSealButton: View {
    let title: String
    let holdDuration: TimeInterval
    let palette: GuomanPalette
    let onConfirmed: () -> Void

    @StateObject private var controller = HoldToSealController()

    var body: some View {
        let progress = controller.progress
        let isPressing = controller.isPressing

        ZStack(alignment: .leading) {
            // Base hard-bordered track
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(palette.vermilion.opacity(0.15))

            // Progress fill sweep
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(palette.vermilion)
                    .frame(width: max(0, geo.size.width * progress))
            }

            // Label & countdown ring
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(palette.vermilion.opacity(0.45), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Color(hex: 0xFBF7EC), style: StrokeStyle(lineWidth: 2.4, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                    Text("镇")
                        .font(.system(size: 9.5, weight: .black, design: .serif))
                        .foregroundStyle(progress > 0.45 ? Color(hex: 0xFBF7EC) : palette.vermilion)
                }
                .frame(width: 18, height: 18)

                Text(statusText)
                    .font(.system(size: 11.5, weight: .heavy))
                    .foregroundStyle(progress > 0.45 ? Color(hex: 0xFBF7EC) : palette.vermilion)

                Spacer()

                Text(String(format: "%.1fs", max(0, holdDuration * (1.0 - progress))))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(progress > 0.55 ? Color(hex: 0xFBF7EC) : palette.vermilion)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .frame(height: 34)
        .overlay(
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(palette.vermilion, lineWidth: 2)
        )
        .background(
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .fill(palette.hardShadow)
                .offset(x: isPressing ? 1 : 2.5, y: isPressing ? 1 : 2.5)
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    controller.beginHold(duration: holdDuration, onConfirmed: onConfirmed)
                }
                .onEnded { _ in
                    controller.cancelHold()
                }
        )
        .onDisappear {
            controller.cancelHold()
        }
    }

    private var statusText: String {
        if controller.confirmed {
            return "镇印已成 · 放行"
        }
        if controller.isPressing {
            return "按住勿松 · 正在落印..."
        }
        return title
    }
}
