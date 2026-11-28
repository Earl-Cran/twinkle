import AppKit
import Carbon.HIToolbox

extension Notification.Name {
    /// Posted on the main queue when a Twinkle keyboard shortcut is pressed. `object` is the shortcut.
    static let twinkleHotKey = Notification.Name("TwinkleHotKey")
}

/// Global keyboard shortcuts, using the system hot-key service
/// (which, unlike watching every key press, needs no Accessibility permission).
enum HotKeys {
    enum Shortcut: UInt32 {
        case lights = 1   // ⌃⌥L
        case effect = 2   // ⌃⌥S
    }

    private static var refs: [EventHotKeyRef] = []
    private static var handler: EventHandlerRef?

    static func setEnabled(_ on: Bool) {
        if on { register() } else { unregister() }
    }

    private static func register() {
        guard refs.isEmpty else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
                var hotKey = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                guard status == noErr, let shortcut = HotKeys.Shortcut(rawValue: hotKey.id) else { return status }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .twinkleHotKey, object: shortcut.rawValue)
                }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let modifiers = UInt32(controlKey | optionKey)
        add(keyCode: UInt32(kVK_ANSI_L), modifiers: modifiers, shortcut: .lights)
        add(keyCode: UInt32(kVK_ANSI_S), modifiers: modifiers, shortcut: .effect)
    }

    private static func add(keyCode: UInt32, modifiers: UInt32, shortcut: Shortcut) {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5457_4B4C), id: shortcut.rawValue)   // 'TWKL'
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs.append(ref) }
    }

    private static func unregister() {
        for ref in refs { UnregisterEventHotKey(ref) }
        refs.removeAll()
    }
}
