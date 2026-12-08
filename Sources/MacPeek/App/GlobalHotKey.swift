#if os(macOS)
import AppKit
import Carbon.HIToolbox

/// A system-wide shortcut ("⌥⌘M") through Carbon's RegisterEventHotKey: it needs no Accessibility permission.
@MainActor
final class GlobalHotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private static var current: GlobalHotKey?

    init(action: @escaping () -> Void) {
        self.action = action
    }

    /// Registers `shortcut` (modifier glyphs then a key: "⌥⌘M", "⌃⌥Space"); an empty or unknown one unregisters.
    func register(_ shortcut: String) {
        unregister()
        guard let (keyCode, modifiers) = Self.parse(shortcut) else { return }
        GlobalHotKey.current = self
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.current?.action() } }
            return noErr
        }, 1, &type, nil, &handler)
        let id = EventHotKeyID(signature: OSType(0x4D50_4B31), id: 1) // "MPK1"
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &reference)
        if status != noErr { Log.app.error("Could not register the shortcut \(shortcut, privacy: .public): \(status)") }
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
        reference = nil
        handler = nil
    }

    static func parse(_ shortcut: String) -> (UInt32, UInt32)? {
        var modifiers: UInt32 = 0
        var rest = Substring(shortcut)
        while let first = rest.first, "⌘⌥⌃⇧".contains(first) {
            switch first {
            case "⌘": modifiers |= UInt32(cmdKey)
            case "⌥": modifiers |= UInt32(optionKey)
            case "⌃": modifiers |= UInt32(controlKey)
            case "⇧": modifiers |= UInt32(shiftKey)
            default: break
            }
            rest = rest.dropFirst()
        }
        guard modifiers != 0, let code = keyCodes[rest.uppercased()] else { return nil }
        return (code, modifiers)
    }

    private static let keyCodes: [String: UInt32] = {
        let letters: [(String, Int)] = [
            ("A", kVK_ANSI_A), ("B", kVK_ANSI_B), ("C", kVK_ANSI_C), ("D", kVK_ANSI_D), ("E", kVK_ANSI_E), ("F", kVK_ANSI_F),
            ("G", kVK_ANSI_G), ("H", kVK_ANSI_H), ("I", kVK_ANSI_I), ("J", kVK_ANSI_J), ("K", kVK_ANSI_K), ("L", kVK_ANSI_L),
            ("M", kVK_ANSI_M), ("N", kVK_ANSI_N), ("O", kVK_ANSI_O), ("P", kVK_ANSI_P), ("Q", kVK_ANSI_Q), ("R", kVK_ANSI_R),
            ("S", kVK_ANSI_S), ("T", kVK_ANSI_T), ("U", kVK_ANSI_U), ("V", kVK_ANSI_V), ("W", kVK_ANSI_W), ("X", kVK_ANSI_X),
            ("Y", kVK_ANSI_Y), ("Z", kVK_ANSI_Z), ("SPACE", kVK_Space),
        ]
        return Dictionary(uniqueKeysWithValues: letters.map { ($0.0, UInt32($0.1)) })
    }()
}
#endif
