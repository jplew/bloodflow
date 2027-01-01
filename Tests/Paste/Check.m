#import "Desktop.h"
int main(void) {
    @autoreleasepool {
        if (!AXIsProcessTrusted()) {
            puts("This optional integration test needs Accessibility.");
            return 2;
        }
        for (NSString *mode in @[ @"field", @"caret", @"container", @"multiline", @"plainLines", @"empty", @"secure" ]) {
            NSInteger version = NSPasteboard.generalPasteboard.changeCount;
            NSString *text = @"Bloodflow test 1234🩸 café 你好 — a longer selection replacement.";
            if ([mode isEqual:@"multiline"] || [mode isEqual:@"plainLines"])
                text = @"Paragraph one.\n\nParagraph two.\r\nNext line.\tTabbed.\u2028Last line.";
            if ([mode isEqual:@"container"]) {
                // Force consecutive space-prefixed events in the old 20-unit grouping.
                NSString *prefix = @"12345678901234567890 1234567890123456789  repeated spaces "
                                   @"and a long run                     followed by more text. ";
                text = [[prefix stringByAppendingString:text] stringByPaddingToLength:460
                    withString:@" ordered words in a longer message." startingAtIndex:0];
            }
            NSTask *editor = [NSTask new];
            editor.executableURL = [NSURL fileURLWithPath:@".build/v3/PasteEditor"];
            editor.arguments = @[ mode, text ];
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
            BOOL sent = active && [target insertText:text interrupted:^{ exit(1); }];
            while (editor.running)
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
            [editor waitUntilExit];
            if (NSPasteboard.generalPasteboard.changeCount != version) {
                fprintf(stderr, "Clipboard changed during %s test\n", mode.UTF8String);
                return 1;
            }
            BOOL blocked = [mode isEqual:@"empty"] || [mode isEqual:@"secure"];
            if (!active || editor.terminationStatus || sent == blocked) {
                fprintf(stderr, "Paste check failed %s focus=%d sent=%d exit=%d\n", mode.UTF8String, active, sent, editor.terminationStatus);
                return 1;
            }
            printf("Passed %s with untouched clipboard\n", mode.UTF8String);
        }
        return 0;
    }
}
