import AppKit
import Carbon.HIToolbox

extension Notification.Name {
    static let hotkeyShortcutDidChange = Notification.Name("bp.hotkeyShortcutDidChange")
}

/// 全局快捷键定义（Carbon RegisterEventHotKey），持久化在 UserDefaults。
struct HotkeyShortcut: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var keyLabel: String

    static let defaultShortcut = HotkeyShortcut(
        keyCode: UInt32(kVK_ANSI_E),
        carbonModifiers: UInt32(cmdKey | shiftKey),
        keyLabel: "E"
    )

    private static let keyCodeKey = "bp.hotkey.keyCode"
    private static let modifiersKey = "bp.hotkey.modifiers"
    private static let labelKey = "bp.hotkey.label"
    private static let disabledKey = "bp.hotkey.disabled"

    var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyLabel
    }

    static var isDisabled: Bool {
        UserDefaults.standard.bool(forKey: disabledKey)
    }

    static func load() -> HotkeyShortcut {
        let defaults = UserDefaults.standard
        guard let label = defaults.string(forKey: labelKey), !label.isEmpty else {
            return .defaultShortcut
        }
        return HotkeyShortcut(
            keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
            carbonModifiers: UInt32(defaults.integer(forKey: modifiersKey)),
            keyLabel: label
        )
    }

    /// 录制框显示的文本：禁用时显示「未设置」
    static func displayText() -> String {
        isDisabled ? "未设置" : load().displayString
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(Int(keyCode), forKey: Self.keyCodeKey)
        defaults.set(Int(carbonModifiers), forKey: Self.modifiersKey)
        defaults.set(keyLabel, forKey: Self.labelKey)
        defaults.set(false, forKey: Self.disabledKey)
        NotificationCenter.default.post(name: .hotkeyShortcutDidChange, object: nil)
    }

    static func clear() {
        UserDefaults.standard.set(true, forKey: disabledKey)
        NotificationCenter.default.post(name: .hotkeyShortcutDidChange, object: nil)
    }

    static func resetToDefault() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: keyCodeKey)
        defaults.removeObject(forKey: modifiersKey)
        defaults.removeObject(forKey: labelKey)
        defaults.set(false, forKey: disabledKey)
        NotificationCenter.default.post(name: .hotkeyShortcutDidChange, object: nil)
    }

    /// 从键盘事件生成快捷键（必须包含至少一个修饰键）
    static func from(event: NSEvent) -> HotkeyShortcut? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.isEmpty else { return nil }
        // 过滤仅修饰键的按键
        if [54, 55, 56, 57, 58, 59, 60, 61, 62, 63].contains(Int(event.keyCode)) { return nil }

        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }

        var label = (event.charactersIgnoringModifiers ?? "").uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty || label.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
            label = specialKeyName(Int(event.keyCode))
        }
        guard !label.isEmpty else { return nil }
        return HotkeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbon, keyLabel: label)
    }

    static func specialKeyName(_ keyCode: Int) -> String {
        switch keyCode {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "Space"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_DownArrow: return "↓"
        case kVK_UpArrow: return "↑"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_ANSI_KeypadEnter: return "⌤"
        default: return ""
        }
    }
}

/// 全局快捷键管理器：基于 Carbon RegisterEventHotKey，无需辅助功能权限，适用于全屏应用之上。
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?
    private var observer: NSObjectProtocol?
    private var started = false

    func start(onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
        guard !started else {
            registerCurrent()
            return
        }
        started = true
        installHandler()
        observer = NotificationCenter.default.addObserver(forName: .hotkeyShortcutDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.registerCurrent()
            }
        }
        registerCurrent()
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                manager.fire()
            }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
    }

    private func fire() {
        onTrigger?()
    }

    private func registerCurrent() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        guard !HotkeyShortcut.isDisabled else { return }
        let shortcut = HotkeyShortcut.load()
        var reference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x42504C53), id: 1) // 'BPLS'
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &reference
        )
        if status == noErr {
            hotKeyRef = reference
        } else {
            NSLog("[BudgetPulse] 全局快捷键注册失败（可能已被其他应用占用），status=\(status)")
        }
    }

    /// 注册是否成功（用于设置页提示）
    var isRegistered: Bool { hotKeyRef != nil }
}
