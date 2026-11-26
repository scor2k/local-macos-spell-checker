import AppKit
import Carbon.HIToolbox

/// A system-wide keyboard shortcut. Uses Carbon `RegisterEventHotKey`, which works in the App Sandbox
/// and needs no Accessibility / Input Monitoring permission (the OS delivers only this one key combination).
@MainActor
final class GlobalHotKey {
    struct Shortcut: Hashable, Identifiable {
        var keyCode: UInt32
        var modifiers: UInt32 // Carbon modifier mask (cmdKey, optionKey, controlKey, shiftKey)
        var label: String

        var id: String { "\(modifiers)-\(keyCode)" }

        static let presets: [Shortcut] = [
            Shortcut(keyCode: UInt32(kVK_ANSI_0), modifiers: UInt32(cmdKey | shiftKey), label: "⇧⌘0"), // default
            Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey | cmdKey), label: "⌃⌥⌘S"),
            Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey | cmdKey), label: "⌥⌘S"),
            Shortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey | cmdKey), label: "⌃⌥⌘L"),
            Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), label: "⌃⌥Space"),
            Shortcut(keyCode: UInt32(kVK_ANSI_Semicolon), modifiers: UInt32(cmdKey | shiftKey), label: "⇧⌘;"),
            Shortcut(keyCode: UInt32(kVK_F5), modifiers: 0, label: "F5"),
        ]

        static func preset(id: String) -> Shortcut? { presets.first { $0.id == id } }
    }

    static let shared = GlobalHotKey()

    private var ref: EventHotKeyRef?
    private var handlerInstalled = false
    private var action: (() -> Void)?

    /// Registers `shortcut` (replacing the previous one). Returns false when another app already owns it.
    @discardableResult
    func register(_ shortcut: Shortcut?, action: @escaping () -> Void) -> Bool {
        unregister()
        self.action = action
        guard let shortcut else { return true }
        installHandlerIfNeeded()

        let id = EventHotKeyID(signature: OSType(0x5350_4658) /* 'SPFX' */, id: 1)
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { ref = nil }
        return status == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            // Carbon calls this on the main thread.
            MainActor.assumeIsolated { GlobalHotKey.shared.action?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
