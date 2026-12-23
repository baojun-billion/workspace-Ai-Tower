import SwiftUI
import AppKit
import QiTowerCore

@MainActor
final class AppRuntime {
    static let shared = AppRuntime()
    let viewModel = QiTowerViewModel()
    private init() {}
}

final class QiTowerAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Pure accessory menu-bar agent (no Dock icon clutter).
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            AppRuntime.shared.viewModel.bootstrap()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Synchronous cleanup on main thread so all frozen PIDs are guaranteed thawed.
        MainActor.assumeIsolated {
            AppRuntime.shared.viewModel.shutdown()
        }
    }
}

/// Pure-vector template icon renderer for the macOS menu bar (zero raster assets, zero emoji).
enum MenuBarIconRenderer {
    static func makePagodaTemplateImage(alert: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let color: NSColor = alert ? .systemRed : .labelColor
            color.setStroke()
            color.setFill()

            let cx = rect.midX

            // Octagonal outer border
            let frame = NSBezierPath()
            frame.lineWidth = 1.4
            let m: CGFloat = 1.5
            let c: CGFloat = 3.6
            frame.move(to: NSPoint(x: m + c, y: rect.height - m))
            frame.line(to: NSPoint(x: rect.width - m - c, y: rect.height - m))
            frame.line(to: NSPoint(x: rect.width - m, y: rect.height - m - c))
            frame.line(to: NSPoint(x: rect.width - m, y: m + c))
            frame.line(to: NSPoint(x: rect.width - m - c, y: m))
            frame.line(to: NSPoint(x: m + c, y: m))
            frame.line(to: NSPoint(x: m, y: m + c))
            frame.line(to: NSPoint(x: m, y: rect.height - m - c))
            frame.close()
            frame.stroke()

            // Pagoda spine & three eaves (inverted Y because flipped == false)
            let pagoda = NSBezierPath()
            pagoda.lineWidth = 1.5
            pagoda.lineCapStyle = .square
            pagoda.move(to: NSPoint(x: cx, y: 14.5))
            pagoda.line(to: NSPoint(x: cx, y: 3.5))

            pagoda.move(to: NSPoint(x: cx - 3.0, y: 11.4))
            pagoda.line(to: NSPoint(x: cx, y: 13.4))
            pagoda.line(to: NSPoint(x: cx + 3.0, y: 11.4))

            pagoda.move(to: NSPoint(x: cx - 4.2, y: 8.1))
            pagoda.line(to: NSPoint(x: cx, y: 10.2))
            pagoda.line(to: NSPoint(x: cx + 4.2, y: 8.1))

            pagoda.move(to: NSPoint(x: cx - 5.2, y: 4.7))
            pagoda.line(to: NSPoint(x: cx, y: 6.8))
            pagoda.line(to: NSPoint(x: cx + 5.2, y: 4.7))
            pagoda.stroke()

            return true
        }
        image.isTemplate = !alert
        return image
    }
}

@main
struct QiTowerApp: App {
    @NSApplicationDelegateAdaptor(QiTowerAppDelegate.self) private var appDelegate
    @ObservedObject private var viewModel = AppRuntime.shared.viewModel

    var body: some Scene {
        MenuBarExtra {
            MainTowerView(viewModel: viewModel, isPinnedContext: false)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: MenuBarIconRenderer.makePagodaTemplateImage(
                    alert: !viewModel.pendingApprovals.isEmpty || viewModel.memory.pressure == .critical
                ))
                Text(viewModel.menuBarLabelText)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}
