#import "Desktop.h"

static id attribute(AXUIElementRef item, CFStringRef key) {
    CFTypeRef value = NULL;
    if (!item || AXUIElementCopyAttributeValue(item, key, &value) != kAXErrorSuccess)
        return nil;
    return CFBridgingRelease(value);
}
static BOOL writable(AXUIElementRef element, CFStringRef key) {
    Boolean yes = false;
    return AXUIElementIsAttributeSettable(element, key, &yes) == kAXErrorSuccess && yes;
}
static AXUIElementRef ax(id obj) {
    return (__bridge AXUIElementRef)obj;
}
BOOL copyText(NSString *text) {
    if (!text.length)
        return NO;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    return [board setString:text forType:NSPasteboardTypeString];
}

@implementation Target {
    NSRunningApplication *_app;
    id _owner, _field;
}
+ (instancetype)focused {
    if (!AXIsProcessTrusted())
        return nil;
    Target *t = [self new];
    t->_app = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (!t->_app)
        return nil;
    t->_owner = CFBridgingRelease(AXUIElementCreateApplication(t->_app.processIdentifier));
    AXUIElementSetMessagingTimeout(ax(t->_owner), .15);
    t->_field = attribute(ax(t->_owner), kAXFocusedUIElementAttribute);
    if (!t->_field)
        return nil;
    AXUIElementSetMessagingTimeout(ax(t->_field), .15);
    return t;
}
- (BOOL)secure {
    return
        [attribute(ax(_field), kAXSubroleAttribute) isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole] ||
        [attribute(ax(_field), CFSTR("AXProtectedContent")) boolValue];
}
// Return the focused element for keyboard paste, or a localized menu item
// for editors exposing only a container through Accessibility.
- (id)route {
    AXUIElementRef f = ax(_field);
    NSString *role = attribute(f, kAXRoleAttribute);
    id editable = attribute(f, CFSTR("AXEditable"));
    BOOL blocked =
        !role || self.secure || [attribute(f, kAXEnabledAttribute) isEqual:@NO] || [editable isEqual:@NO];
    core_Focus focus = core_Focus_Other;
    if ([@[ @"AXTextField", @"AXTextArea", @"AXComboBox", @"AXSearchField" ] containsObject:role])
        focus = core_Focus_Text;
    else if ([role isEqual:@"AXWindow"])
        focus = core_Focus_Window;
    else if ([@[ @"AXGroup", @"AXWebArea", @"AXScrollArea", @"AXUnknown" ] containsObject:role])
        focus = core_Focus_Container;
    BOOL write = !blocked && ([editable boolValue] || writable(f, kAXSelectedTextAttribute));
    BOOL value = !blocked && !write && focus == core_Focus_Text && writable(f, kAXValueAttribute);
    BOOL plain = !blocked && !write && focus == core_Focus_Window &&
                 [attribute(f, kAXSubroleAttribute) isEqual:@"AXStandardWindow"] &&
                 ![attribute(f, kAXModalAttribute) boolValue];
    core_PasteRoute route = bf_paste_route(focus, blocked, write, value, plain);
    if (route == core_PasteRoute_Keyboard)
        return _field;
    if (route != core_PasteRoute_Menu)
        return nil;
    id bar = attribute(ax(_owner), kAXMenuBarAttribute);
    for (id heading in attribute(ax(bar), kAXChildrenAttribute)) {
        id menu = [attribute(ax(heading), kAXChildrenAttribute) firstObject];
        for (id item in attribute(ax(menu), kAXChildrenAttribute)) {
            if ([[attribute(ax(item), kAXMenuItemCmdCharAttribute) uppercaseString] isEqual:@"V"] &&
                [attribute(ax(item), kAXMenuItemCmdModifiersAttribute) isEqual:@0])
                return [attribute(ax(item), kAXEnabledAttribute) boolValue] ? item : nil;
        }
    }
    return nil;
}
- (BOOL)paste:(NSPasteboard *)board version:(NSInteger)version {
    Target *current = [Target focused];
    if (!current || ![_app isEqual:current->_app] || !CFEqual(ax(_field), ax(current->_field)))
        return NO;
    id route = [current route];
    if (!route || _app.terminated)
        return NO;
    if (route != current->_field) {
        if (![self stillFocused:board version:version])
            return NO;
        AXError result = AXUIElementPerformAction(ax(route), kAXPressAction);
        if (result == kAXErrorSuccess)
            return YES;
        if (result != kAXErrorActionUnsupported && result != kAXErrorNotImplemented)
            return NO;
    }
    if (![self stillFocused:board version:version])
        return NO;
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, 9, true),
               up = CGEventCreateKeyboardEvent(NULL, 9, false);
    if (down && up) {
        CGEventSetFlags(down, kCGEventFlagMaskCommand);
        CGEventSetFlags(up, kCGEventFlagMaskCommand);
        CGEventPostToPid(_app.processIdentifier, down);
        CGEventPostToPid(_app.processIdentifier, up);
    }
    if (down)
        CFRelease(down);
    if (up)
        CFRelease(up);
    return down && up;
}
- (BOOL)stillFocused:(NSPasteboard *)board version:(NSInteger)version {
    id focus = attribute(ax(_owner), kAXFocusedUIElementAttribute);
    return focus && CFEqual(ax(_field), ax(focus)) &&
           [_app isEqual:NSWorkspace.sharedWorkspace.frontmostApplication] && board.changeCount == version;
}
@end
