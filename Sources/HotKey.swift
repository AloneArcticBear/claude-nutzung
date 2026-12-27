//claude
import Carbon.HIToolbox

/// Systemweites Tastenkürzel. Dieser Weg braucht keine Bedienungshilfen-Erlaubnis.
@MainActor
final class HotKey {
    static let shared = HotKey()
    var action: (() -> Void)?

    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// Liefert false, wenn macOS das Kürzel ablehnt.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        let modifiers: Int
        switch shortcut {
        case .off: return true
        case .optionCommandC: modifiers = optionKey | cmdKey
        case .controlOptionCommandC: modifiers = controlKey | optionKey | cmdKey
        }
        installHandler()
        let id = EventHotKeyID(signature: 0x434C_4E55, id: 1)
        return RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &reference) == noErr
    }

    private func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.shared.action?() }
            return noErr
        }, 1, &type, nil, &handler)
    }
}
