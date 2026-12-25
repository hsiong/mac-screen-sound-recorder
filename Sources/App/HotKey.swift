import Carbon.HIToolbox

/// A global shortcut. Unlike event monitoring, this needs no accessibility permission.
final class HotKey {
    private static var action: () -> Void = {}
    private var reference: EventHotKeyRef?

    /// Returns nil when another program already owns the shortcut.
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        HotKey.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.action() }
            return noErr
        }, 1, &type, nil, nil)
        let identifier = EventHotKeyID(signature: OSType(0x5252_4543), id: 1)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), identifier, GetApplicationEventTarget(), 0, &reference)
        if status != noErr { return nil }
    }
}
