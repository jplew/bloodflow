import AppKit
import ApplicationServices

private extension AXUIElement {
    func attribute(_ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &value) == .success else { return nil }
        return value
    }

    func element(_ key: String) -> AXUIElement? {
        guard let value = attribute(key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func writable(_ key: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, key as CFString, &settable) == .success && settable.boolValue
    }

    // Match the standard command by key equivalent, including localized menus.
    var pasteCommand: AXUIElement? {
        guard let bar = element(kAXMenuBarAttribute),
              let headings = bar.attribute(kAXChildrenAttribute) as? [AXUIElement] else { return nil }
        for heading in headings {
            guard let menu = (heading.attribute(kAXChildrenAttribute) as? [AXUIElement])?.first,
                  let items = menu.attribute(kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for item in items where (item.attribute(kAXMenuItemCmdCharAttribute) as? String)?.uppercased() == "V" {
                if item.attribute(kAXMenuItemCmdModifiersAttribute) as? Int == 0 {
                    return item.attribute(kAXEnabledAttribute) as? Bool == true ? item : nil
                }
            }
        }
        return nil
    }
}

struct Destination {
    enum Result { case pasteSent, copied, copyFailed }

    private let app: NSRunningApplication
    private let field: AXUIElement
    private let owner: AXUIElement

    init?() {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let owner = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(owner, 0.15)
        guard let field = owner.element(kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(field, 0.15)
        self.app = front
        self.owner = owner
        self.field = field
    }

    var secure: Bool {
        field.attribute(kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole ||
            field.attribute("AXProtectedContent") as? Bool == true
    }

    private enum Route {
        case menu(AXUIElement)
        case keyboard
    }

    var acceptsText: Bool { route != nil }

    private var route: Route? {
        guard !secure, field.attribute(kAXEnabledAttribute) as? Bool != false,
              let role = field.attribute(kAXRoleAttribute) as? String else { return nil }

        let editable = field.attribute("AXEditable") as? Bool
        guard editable != false else { return nil }
        if editable == true || field.writable(kAXSelectedTextAttribute) { return .keyboard }

        // Some editors expose only their container or a read-only display buffer.
        // Ask the active app whether its responder chain can handle Paste.
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField":
            if field.writable(kAXValueAttribute) { return .keyboard }
        case kAXWindowRole:
            guard field.attribute(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  field.attribute(kAXModalAttribute) as? Bool != true else { return nil }
        case kAXGroupRole, "AXWebArea", kAXScrollAreaRole, "AXUnknown": break
        default: return nil
        }
        return owner.pasteCommand.map(Route.menu)
    }

    private func postPaste(board: NSPasteboard, version: Int) -> Bool {
        guard let current = Destination(), current.app == app, CFEqual(current.field, field),
              let route = current.route, !app.isTerminated,
              let focused = owner.element(kAXFocusedUIElementAttribute), CFEqual(focused, field),
              app == NSWorkspace.shared.frontmostApplication, board.changeCount == version else { return false }
        if case .menu(let command) = route {
            // Invoke Paste directly even when Control is still held from ⌃⌘V.
            let result = AXUIElementPerformAction(command, kAXPressAction as CFString)
            if result == .success { return true }
            // Never retry an ambiguous timeout, which could paste twice.
            guard result == .actionUnsupported || result == .notImplemented,
                  app == NSWorkspace.shared.frontmostApplication, board.changeCount == version else { return false }
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            event.postToPid(app.processIdentifier)
        }
        return true
    }

    // Copy first so an editor that silently ignores Cmd-V still leaves usable text.
    static func deliver(_ text: String, to target: Destination?, board: NSPasteboard = .general) -> Result {
        board.clearContents()
        guard board.setString(text, forType: .string) else { return .copyFailed }
        return target?.postPaste(board: board, version: board.changeCount) == true ? .pasteSent : .copied
    }
}
