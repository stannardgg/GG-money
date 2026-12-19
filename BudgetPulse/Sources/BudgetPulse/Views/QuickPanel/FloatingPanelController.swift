import AppKit
import SwiftUI

extension Notification.Name {
    static let quickCaptureDidOpen = Notification.Name("bp.quickCaptureDidOpen")
}

/// 无焦点抢占的悬浮输入面板（可覆盖在全屏应用之上）
final class QuickCapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 全局快捷键悬浮记账窗控制器
@MainActor
final class FloatingPanelController {
    static let shared = FloatingPanelController()

    private var panel: QuickCapturePanel?
    private var keyMonitor: Any?
    private(set) var panelSize = NSSize(width: 640, height: 192)

    func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            show()
        }
    }

    func show() {
        ensurePanel()
        guard let panel else { return }
        position(panel)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        NotificationCenter.default.post(name: .quickCaptureDidOpen, object: nil)
    }

    func close() {
        panel?.orderOut(nil)
        removeKeyMonitor()
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let model = AppModel.shared
        let root = QuickCaptureView()
            .environment(model)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: panelSize)
        hosting.autoresizingMask = [.width, .height]

        let newPanel = QuickCapturePanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = true
        newPanel.isMovableByWindowBackground = true
        newPanel.isReleasedWhenClosed = false
        newPanel.animationBehavior = .utilityWindow
        newPanel.contentView = hosting
        panel = newPanel
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame
        let x = visible.midX - panelSize.width / 2
        let y = visible.maxY - panelSize.height - visible.height * 0.22
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible else { return }
                if event.type == .keyDown {
                    if event.keyCode == 53 { // ESC
                        self.close()
                    }
                } else if event.window !== panel {
                    self.close()
                }
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}
