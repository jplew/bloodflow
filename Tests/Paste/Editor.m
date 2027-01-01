#import <AppKit/AppKit.h>

static NSString *mode;
static NSPasteboard *board;
@interface Editor : NSTextView
@end
@implementation Editor
- (void)paste:(id)sender {
    if ([mode isEqual:@"container"])
        self.string = [board stringForType:NSPasteboardTypeString] ?: @"";
    else
        [self readSelectionFromPasteboard:board];
    exit(![mode isEqual:@"empty"] && [self.string isEqual:@"Bloodflow paste test"] ? 0 : 1);
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3)
            return 1;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        mode = @(argv[1]);
        board = [NSPasteboard pasteboardWithName:@(argv[2])];
        NSMenu *menu = [NSMenu new], *commands = [NSMenu new];
        [menu addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""].submenu = commands;
        NSMenuItem *paste = [commands addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        NSApp.mainMenu = menu;
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 80)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
        w.title = @"Bloodflow paste test";
        Editor *editor = [[Editor alloc] initWithFrame:w.contentView.bounds];
        w.contentView = editor;
        [w center];
        [w makeKeyAndOrderFront:nil];
        if ([mode isEqual:@"field"])
            [w makeFirstResponder:editor];
        else {
            editor.editable = NO;
            editor.selectable = NO;
            [w makeFirstResponder:nil];
            commands.autoenablesItems = NO;
            paste.target = editor;
            paste.enabled = [mode isEqual:@"container"];
        }
        [NSApp activateIgnoringOtherApps:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            exit([mode isEqual:@"empty"] ? 0 : 1);
        });
        [NSApp run];
        return 1;
    }
}
