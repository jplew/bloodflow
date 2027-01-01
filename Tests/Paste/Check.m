#import "Desktop.h"
int main(void) {
    @autoreleasepool {
        if (!AXIsProcessTrusted()) {
            puts("This optional integration test needs Accessibility.");
            return 2;
        }
        for (NSString *mode in @[ @"field", @"container", @"empty" ]) {
            NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
            NSTask *editor = [NSTask new];
            editor.executableURL = [NSURL fileURLWithPath:@".build/v3/PasteEditor"];
            editor.arguments = @[ mode, board.name ];
            if (![editor launchAndReturnError:nil])
                return 1;
            // Wait for the child, then give its responder chain a turn to settle.
            // Never send a test paste to the user's foreground app.
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:4];
            Target *target = nil;
            while (!target && editor.running && deadline.timeIntervalSinceNow > 0) {
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
                if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == editor.processIdentifier) {
                    [NSThread sleepForTimeInterval:.18];
                    target = [Target focused];
                }
            }
            BOOL active = target && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier ==
                                        editor.processIdentifier;
            [board setString:@"Bloodflow paste test" forType:NSPasteboardTypeString];
            BOOL sent = active && [target paste:board version:board.changeCount];
            [editor waitUntilExit];
            [board releaseGlobally];
            if (!active || editor.terminationStatus || sent == [mode isEqual:@"empty"]) {
                fprintf(stderr, "Paste check failed %s focus=%d sent=%d exit=%d\n", mode.UTF8String, active, sent, editor.terminationStatus);
                return 1;
            }
            printf("Passed %s\n", mode.UTF8String);
        }
        return 0;
    }
}
