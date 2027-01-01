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
static BOOL typing; // Main-thread only. Never interleave two insertions.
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
// Some editors expose only a container. Check whether they accept text
// using the standard Paste menu item's state, without invoking it.
- (BOOL)acceptsText {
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
    if (route == core_PasteRoute_Insert)
        return YES;
    if (route != core_PasteRoute_CheckMenu)
        return NO;
    id bar = attribute(ax(_owner), kAXMenuBarAttribute);
    for (id heading in attribute(ax(bar), kAXChildrenAttribute)) {
        id menu = [attribute(ax(heading), kAXChildrenAttribute) firstObject];
        for (id item in attribute(ax(menu), kAXChildrenAttribute)) {
            if ([[attribute(ax(item), kAXMenuItemCmdCharAttribute) uppercaseString] isEqual:@"V"] &&
                [attribute(ax(item), kAXMenuItemCmdModifiersAttribute) isEqual:@0])
                return [attribute(ax(item), kAXEnabledAttribute) boolValue];
        }
    }
    return NO;
}
- (BOOL)stillFocused {
    id focus = attribute(ax(_owner), kAXFocusedUIElementAttribute);
    return focus && CFEqual(ax(_field), ax(focus)) && !_app.terminated &&
           [_app isEqual:NSWorkspace.sharedWorkspace.frontmostApplication];
}
- (BOOL)insertText:(NSString *)text interrupted:(void (^)(void))interrupted {
    if (typing || !text.length || !AXIsProcessTrusted() || ![self stillFocused] || ![self acceptsText])
        return NO;

    // Replace just the selection (or insert at the caret). Never rewrite AXValue.
    if (writable(ax(_field), kAXSelectedTextAttribute)) {
        if (![self stillFocused])
            return NO;
        AXError result = AXUIElementSetAttributeValue(ax(_field), kAXSelectedTextAttribute,
                                                     (__bridge CFStringRef)text);
        if (result == kAXErrorSuccess)
            return YES;
        // A timeout may mean the edit already happened. Don't type it twice.
        if (result != kAXErrorAttributeUnsupported && result != kAXErrorNotImplemented)
            return NO;
    }

    // Editors without a writable selection receive literal Unicode keystrokes.
    // Return can submit a message and Tab can move focus. Flatten only the
    // keyboard payload, leaving AX replacement, History and Copy verbatim.
    if ([text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound ||
        [text containsString:@"\t"]) {
        text = [text stringByReplacingOccurrencesOfString:@"(?:\\R|\\t)+"
                                              withString:@" " options:NSRegularExpressionSearch
                                                   range:NSMakeRange(0, text.length)];
        if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length)
            return NO;
        _flattened = YES;
    }
    NSCharacterSet *controls = [NSCharacterSet characterSetWithRange:NSMakeRange(0, 32)];
    if ([text rangeOfCharacterFromSet:controls].location != NSNotFound ||
        [text rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        return NO;
    _usedKeys = YES;
    return [self type:text offset:0 interrupted:interrupted];
}
// Some custom editors drop entire events arriving in the same display frame.
// Give them a turn between chunks without blocking the menu or recognition.
- (BOOL)type:(NSString *)text offset:(NSUInteger)offset interrupted:(void (^)(void))interrupted {
    if (![self stillFocused] || self.secure)
        return NO;
    UniChar chars[20];
    // A leading space may be interpreted as a single Space keystroke, swallowing
    // the rest of the event. Keep it with the preceding text or send it alone.
    NSCharacterSet *spaces = NSCharacterSet.whitespaceCharacterSet;
    NSUInteger end = MIN(text.length, offset + sizeof(chars) / sizeof(*chars));
    if ([spaces characterIsMember:[text characterAtIndex:offset]]) {
        end = offset + 1;
    } else if (end < text.length) {
        // If the next event would start with whitespace, carry the preceding
        // character over with it. A long run of spaces still makes progress.
        NSUInteger boundary = [text rangeOfComposedCharacterSequenceAtIndex:end].location;
        if (boundary > offset)
            end = boundary;
        else if (CFStringIsSurrogateLowCharacter([text characterAtIndex:end]))
            end--;
        if ([spaces characterIsMember:[text characterAtIndex:end]]) {
            NSUInteger candidate = end;
            while (candidate > offset && [spaces characterIsMember:[text characterAtIndex:candidate]])
                candidate = [text rangeOfComposedCharacterSequenceAtIndex:candidate - 1].location;
            if (candidate > offset)
                end = candidate;
        }
    }
    NSUInteger count = end - offset;
    [text getCharacters:chars range:NSMakeRange(offset, count)];
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, 0, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, 0, false);
    if (!down || !up) {
        if (down) CFRelease(down);
        if (up) CFRelease(up);
        return NO;
    }
    for (int i = 0; i < 2; i++) {
        CGEventRef key = i ? up : down;
        CGEventSetFlags(key, 0);
        CGEventKeyboardSetUnicodeString(key, count, chars);
        CGEventPostToPid(_app.processIdentifier, key);
        CFRelease(key);
    }
    typing = offset + count < text.length;
    if (typing) {
        after(.030, {
            if (![self type:text offset:offset + count interrupted:interrupted]) {
                typing = NO;
                if (interrupted)
                    interrupted();
            }
        });
    }
    return YES;
}
@end
