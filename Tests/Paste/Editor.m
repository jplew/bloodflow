#import <AppKit/AppKit.h>

static NSString *mode;
static NSMutableString *received;
@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (void)keyDown:(NSEvent *)event {
    if (!([mode isEqual:@"container"] || [mode isEqual:@"plainLines"]) || event.modifierFlags & NSEventModifierFlagCommand)
        exit(1);
    // Simulate an editor that misses updates posted within a single frame.
    static NSTimeInterval last;
    if (event.timestamp - last < .016)
        exit(2);
    last = event.timestamp;
    // Some terminal inputs consume a space-prefixed event as just Space.
    NSString *chars = event.characters;
    [received appendString:[chars hasPrefix:@" "] ? @" " : chars];
}
@end
@interface Editor : NSTextView
@end
@implementation Editor
- (void)paste:(id)sender {
    // Automatic insertion must never invoke Paste.
    exit(1);
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3)
            return 1;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        mode = @(argv[1]);
        received = [NSMutableString new];
        NSString *text = [@(argv[2]) precomposedStringWithCanonicalMapping];
        NSMenu *menu = [NSMenu new], *commands = [NSMenu new];
        [menu addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""].submenu = commands;
        NSMenuItem *paste = [commands addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        NSApp.mainMenu = menu;
        NSWindow *w = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 80)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        w.title = @"Bloodflow paste test";
        Editor *editor = [[Editor alloc] initWithFrame:w.contentView.bounds];
        w.contentView = editor;
        [w center];
        [w makeKeyAndOrderFront:nil];
        BOOL replace = [mode isEqual:@"field"], caret = [mode isEqual:@"caret"] || [mode isEqual:@"multiline"];
        BOOL keyboard = [mode isEqual:@"container"] || [mode isEqual:@"plainLines"];
        NSSecureTextField *secure = nil;
        if (replace || caret) {
            [w makeFirstResponder:editor];
            editor.string = replace ? @"before replace after" : @"before  after";
            editor.selectedRange = NSMakeRange(7, replace ? 7 : 0);
        } else if ([mode isEqual:@"secure"]) {
            secure = [[NSSecureTextField alloc] initWithFrame:w.contentView.bounds];
            w.contentView = secure;
            [w makeFirstResponder:secure];
        } else {
            editor.editable = NO;
            editor.selectable = NO;
            [w makeFirstResponder:nil];
            commands.autoenablesItems = NO;
            paste.target = editor;
            paste.enabled = keyboard;
        }
        [NSApp activateIgnoringOtherApps:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, [mode isEqual:@"container"] ? 2 * NSEC_PER_SEC : NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            NSString *expected = (replace || caret) ? [NSString stringWithFormat:@"before %@ after", text]
                                 : [mode isEqual:@"plainLines"] ? @"Paragraph one. Paragraph two. Next line. Tabbed. Last line."
                                 : [mode isEqual:@"container"] ? text : @"";
            NSString *actual = secure ? secure.stringValue : keyboard ? received : editor.string;
            if (![actual isEqual:expected]) {
                NSLog(@"Expected %@, got %@", expected, actual);
                exit(1);
            }
            exit(0);
        });
        [NSApp run];
        return 1;
    }
}
