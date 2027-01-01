import Carbon.HIToolbox

// Register the chord rather than observing V keystrokes. macOS then consumes
// the original shortcut instead of also forwarding it to the frontmost app.
final class PasteShortcut {
    private let id = EventHotKeyID(signature: 0x42464C57, id: 1) // BFLW
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var held = false
    var onPress: (() -> Void)?
    var registered: Bool { key != nil }

    func register() {
        guard !registered else { return }
        if handler == nil {
            var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
            }
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                let shortcut = Unmanaged<PasteShortcut>.fromOpaque(context).takeUnretainedValue()
                var received = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &received) == noErr,
                      received.signature == shortcut.id.signature, received.id == shortcut.id.id else {
                    return OSStatus(eventNotHandledErr)
                }
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                let trigger = pressed && !shortcut.held
                shortcut.held = pressed
                if trigger { shortcut.onPress?() }
                return noErr
            }, 2, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return }
        }
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | cmdKey),
                                         id, GetApplicationEventTarget(), 0, &key)
        if status != noErr { key = nil }
    }

    deinit {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
    }
}
