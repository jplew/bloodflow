#import "Desktop.h"
#import "Checks.h"
#include <assert.h>
NSUserDefaults *testDefaults;
static NSURL *folder;
static int deliveries, starts;
static void tapAt(int64_t ms) {
    injectKey(ms, 1);
    injectKey(ms + 45, 0);
}
static void start(void) {
    tapAt(100);
    tapAt(240);
}
void runChecks(void) {
    @autoreleasepool {
        folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
            URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        history = [[History alloc] initAt:folder];
        assert(!history.warning && history.entries.count == 0);
        [history begin];
        [history checkpoint:@"unfinished draft"];
        [history finish:nil];
        [history begin];
        [history finish:@"First."];
        [history begin];
        Entry *e = [history detach];
        NSData *pcm = [NSData dataWithContentsOfFile:@".build/v3/recover.pcm"];
        assert(pcm.length > 0 && [history save:e pcm:pcm]);
        history = [[History alloc] initAt:folder];
        e = history.entries.firstObject;
        assert(history.entries.count == 3 && e.canceled && [history.last isEqual:@"First."]);
        assert([[history audio:e.uid] isEqual:pcm]);
        [history recover:e];
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:40];
        while (e.busy && until.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        assert(!e.canceled && [e.text containsString:@"fox"] && ![history audio:e.uid]);
        checkWindows();
        [history begin];
        [history checkpoint:@"protected"];
        [history remove:nil];
        assert(history.entries.count == 0);
        history = [[History alloc] initAt:folder];
        assert(history.entries.count == 1 && history.entries.firstObject.draft);
        [history remove:nil];
        puts("Passed SQLite restart, recovery, active draft protection, settings and search");
        [prefs setBool:YES forKey:@"compactHUD"];
        [hud show:@"Listening…" recording:YES];
        assert(hud.label.hidden && hud.surface.frame.size.width == 196 && !hud.panel.keyWindow);
        [prefs setBool:NO forKey:@"compactHUD"];
        [hud refresh];
        assert(!hud.label.hidden && hud.surface.frame.size.width == 348);
        [hud notice:@"Canceled" undo:YES];
        assert(hud.undoPending);
        [hud hide];
        assert(!hud.undoPending && !hud.panel.visible);
        after(.03, start());
    }
}
void simulateAudio(int64_t ticket) {
    starts++;
    assert(starts <= 2);
    post(Input(Preview), ticket, @"test", .5);
    tapAt(900);
}
void simulateFinish(int64_t ticket) {
    assert([history.active.text isEqual:@"test"]);
    if (starts == 1) {
        requestInput(Input(Escape));
        requestInput(Input(Escape));
        post(Input(Result), ticket, @"stale", 0);
        start();
    } else {
        post(Input(Result), ticket, @"Bloodflow.", 0);
        post(Input(Result), ticket, @"duplicate", 0);
        injectPaste();
        requestInput(Input(Quit));
    }
}
void checkDelivery(NSString *text, BOOL previous) {
    assert([text isEqual:@"Bloodflow."] && previous == (deliveries == 1));
    deliveries++;
}
void checkShutdown(void) {
    assert(deliveries == 2 && starts == 2 && !hud.undoPending);
    [NSFileManager.defaultManager removeItemAtURL:folder error:nil];
    puts("Passed Blood main loop, taps, double Esc, stale and duplicate finals, paste last");
}

static int compare(const void *a, const void *b) {
    return (*(double *)a > *(double *)b) - (*(double *)a < *(double *)b);
}
int benchmark(void) {
    double values[3][20] = {0};
    for (int i = -1; i < 20; i++) {
        @autoreleasepool {
            double t = CACurrentMediaTime(), half = 0, full = 0, low = 1;
            [hud show:@"Listening…" recording:YES];
            [CATransaction flush];
            double submitted = CACurrentMediaTime();
            while (CACurrentMediaTime() - t < 1) {
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.001]];
                CALayer *layer = hud.surface.layer.presentationLayer;
                if (!layer)
                    continue;
                double opacity = layer.opacity;
                low = MIN(low, opacity);
                if (opacity >= .5 && !half)
                    half = CACurrentMediaTime();
                if (opacity >= .9) {
                    full = CACurrentMediaTime();
                    break;
                }
            }
            assert(!hud.panel.keyWindow);
            [hud hide];
            [CATransaction flush];
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.04]];
            if (low >= .5 || !half || !full) {
                fprintf(stderr, "missed presentation sample\n");
                return 1;
            }
            if (i < 0)
                printf("First show ms %.2f %.2f %.2f\n", 1000 * (submitted - t), 1000 * (half - t),
                       1000 * (full - t));
            else {
                values[0][i] = 1000 * (submitted - t);
                values[1][i] = 1000 * (half - t);
                values[2][i] = 1000 * (full - t);
            }
        }
    }
    for (int i = 0; i < 3; i++) {
        qsort(values[i], 20, sizeof(double), compare);
        printf("%s ms p50 %.2f p95 %.2f n 20\n",
               i == 0   ? "Submit"
               : i == 1 ? "Half"
                        : "90%",
               values[i][9], values[i][18]);
    }
    return 0;
}
