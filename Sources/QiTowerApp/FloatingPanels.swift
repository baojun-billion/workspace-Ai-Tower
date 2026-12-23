import AppKit
import SwiftUI

// MARK: - Non-Activating Floating NSPanel Base

/// Floating NSPanel that never steals focus or activates the app unless explicitly permitted
/// (e.g. when the operator clicks inside the inline "传音纠偏" text field).
final class NonActivatingPanel: NSPanel {
    var allowsKeyFocus: Bool = false

    override var canBecomeKey: Bool {
        allowsKeyFocus
    }

    override var canBecomeMain: Bool {
        false
    }
}

// MARK: - Spirit Capsule Panel Controller (浮动无焦点灵炁胶囊)

@MainActor
final class SpiritCapsuleController {
    private var panel: NonActivatingPanel?
    private var hostingView: NSHostingView<AnyView>?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show<Content: View>(
        rootView: Content,
        expanded: Bool,
        allowsTextFocus: Bool = false
    ) {
        let targetSize = expanded
            ? NSSize(width: 416, height: 296)
            : NSSize(width: 268, height: 40)

        if let existing = panel {
            existing.allowsKeyFocus = allowsTextFocus
            hostingView?.rootView = AnyView(rootView)
            resizePanel(existing, to: targetSize)
            if !existing.isVisible {
                existing.orderFrontRegardless()
            }
            return
        }

        let initialRect = defaultCapsuleFrame(size: targetSize)
        let newPanel = NonActivatingPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.allowsKeyFocus = allowsTextFocus
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]

        let host = NSHostingView(rootView: AnyView(rootView))
        host.frame = NSRect(origin: .zero, size: targetSize)
        host.autoresizingMask = [.width, .height]
        newPanel.contentView = host

        self.panel = newPanel
        self.hostingView = host
        newPanel.orderFrontRegardless()
    }

    func update<Content: View>(rootView: Content, expanded: Bool, allowsTextFocus: Bool = false) {
        guard let panel else { return }
        panel.allowsKeyFocus = allowsTextFocus
        hostingView?.rootView = AnyView(rootView)
        let targetSize = expanded
            ? NSSize(width: 416, height: 296)
            : NSSize(width: 268, height: 40)
        resizePanel(panel, to: targetSize)
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func defaultCapsuleFrame(size: NSSize) -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.maxX - size.width - 18
        let y = visible.maxY - size.height - 14
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func resizePanel(_ panel: NSPanel, to newSize: NSSize) {
        let oldFrame = panel.frame
        if abs(oldFrame.width - newSize.width) < 1 && abs(oldFrame.height - newSize.height) < 1 {
            return
        }
        // Keep top-right corner anchored when expanding downward for approval card.
        let newOrigin = NSPoint(
            x: oldFrame.maxX - newSize.width,
            y: oldFrame.maxY - newSize.height
        )
        panel.setFrame(NSRect(origin: newOrigin, size: newSize), display: true, animate: true)
    }
}

// MARK: - Pinned Floating Command Deck Controller (钉住悬浮窗)

@MainActor
final class PinnedWindowController: NSObject, NSWindowDelegate {
    private var panel: NonActivatingPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var onCloseCallback: (() -> Void)?
    private var onMoveCallback: ((NSPoint) -> Void)?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show<Content: View>(
        rootView: Content,
        savedOrigin: NSPoint?,
        onClose: @escaping () -> Void,
        onMove: @escaping (NSPoint) -> Void
    ) {
        self.onCloseCallback = onClose
        self.onMoveCallback = onMove

        if let existing = panel {
            hostingView?.rootView = AnyView(rootView)
            existing.orderFrontRegardless()
            return
        }

        let size = NSSize(width: 432, height: 640)
        let origin = savedOrigin ?? defaultOrigin(size: size)
        let rect = NSRect(origin: origin, size: size)

        let newPanel = NonActivatingPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.allowsKeyFocus = true
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = false
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.delegate = self
        newPanel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary
        ]

        let host = NSHostingView(rootView: AnyView(rootView))
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        newPanel.contentView = host

        self.panel = newPanel
        self.hostingView = host
        newPanel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func toggle<Content: View>(
        rootView: Content,
        savedOrigin: NSPoint?,
        onClose: @escaping () -> Void,
        onMove: @escaping (NSPoint) -> Void
    ) {
        if isVisible {
            hide()
            onClose()
        } else {
            show(rootView: rootView, savedOrigin: savedOrigin, onClose: onClose, onMove: onMove)
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard let origin = panel?.frame.origin else { return }
        onMoveCallback?(origin)
    }

    func windowWillClose(_ notification: Notification) {
        onCloseCallback?()
    }

    private func defaultOrigin(size: NSSize) -> NSPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(
            x: visible.maxX - size.width - 24,
            y: visible.maxY - size.height - 54
        )
    }
}
