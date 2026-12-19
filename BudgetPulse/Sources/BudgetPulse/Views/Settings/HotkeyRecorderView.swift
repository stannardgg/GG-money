import SwiftUI
import AppKit

/// 全局快捷键录制控件：点击进入录制状态，按下包含修饰键的组合键即保存；Delete 清除，Esc 取消。
struct HotkeyRecorderView: View {
    @BPState private var isRecording = false
    @BPState private var displayText = HotkeyShortcut.displayText()
    @BPState private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                toggleRecording()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isRecording ? "record.circle" : "keyboard")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isRecording ? Theme.danger : Theme.brand)
                    Text(isRecording ? "请按下组合键…" : displayText)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isRecording ? Theme.danger : .primary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minWidth: 128)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isRecording ? Theme.danger.opacity(0.10) : Theme.subtleFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isRecording ? Theme.danger : Theme.stroke, lineWidth: isRecording ? 1.2 : 1)
                )
            }
            .buttonStyle(.plain)
            .help("点击后按下新的组合键（需包含 ⌘ / ⌥ / ⌃ / ⇧）")

            Button {
                stopRecording()
                HotkeyShortcut.resetToDefault()
                refresh()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("恢复默认快捷键 ⌘⇧E")
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func refresh() {
        displayText = HotkeyShortcut.displayText()
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        displayText = "请按下组合键…"
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            if event.type == .flagsChanged {
                return event
            }
            // Esc 取消
            if Int(event.keyCode) == kVK_Escape && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                DispatchQueue.main.async { self.stopRecording(); self.refresh() }
                return nil
            }
            // Delete 清除
            if (Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete)
                && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                DispatchQueue.main.async {
                    self.stopRecording()
                    HotkeyShortcut.clear()
                    self.refresh()
                }
                return nil
            }
            if let shortcut = HotkeyShortcut.from(event: event) {
                DispatchQueue.main.async {
                    self.stopRecording()
                    shortcut.save()
                    self.refresh()
                }
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        isRecording = false
    }
}

private let kVK_Escape: Int = 53
private let kVK_Delete: Int = 51
private let kVK_ForwardDelete: Int = 117
