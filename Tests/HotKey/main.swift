import AppKit
import Carbon.HIToolbox
let app = NSApplication.shared
let key = PasteShortcut()
key.register()
print("Shortcut registered",key.registered)
var count = 0
key.onPress = { count += 1 }
func send(_ kind: Int, _ code: UInt32 = 1) {
    var event: EventRef?
    var id = EventHotKeyID(signature: 0x42464C57, id: code)
    precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(), 0, &event) == noErr)
    defer { ReleaseEvent(event) }
    precondition(SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id) == noErr)
    SendEventToEventTarget(event, GetApplicationEventTarget())
}
send(kEventHotKeyPressed, 2)
precondition(count == 0)
send(kEventHotKeyPressed)
send(kEventHotKeyPressed)
send(kEventHotKeyReleased)
precondition(count == 1)
send(kEventHotKeyPressed)
send(kEventHotKeyReleased)
precondition(count == 2)
print("Passed hotkey event routing, repeat guard and second press")
