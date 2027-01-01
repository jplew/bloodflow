#import "Desktop.h"
#import "Checks.h"
#include <assert.h>
NSUserDefaults *testDefaults;
NSString *testSuite;
NSPasteboard *testPasteboard;
static NSURL *folder;
static int deliveries, starts;
static NSInteger clipboardVersion;
static BOOL testVedu;
static void awaitCleanup(void) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:45];
    while ([cleanupStatus() hasPrefix:@"Loading"] && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
    assert([cleanupStatus() hasPrefix:@"Ready"]);
}
static void testBufferedStop(void) {
    uint64_t t = [AVAudioTime hostTimeForSeconds:1];
    AVAudioTime *stamp = [AVAudioTime timeWithHostTime:t];
    assert(framesBeforeStop(4800, 48000, stamp, 0) == 4800);
    assert(framesBeforeStop(4800, 48000, stamp, t) == 0);
    assert(framesBeforeStop(4800, 48000, stamp, t - 1) == 0);
    assert(framesBeforeStop(4800, 48000, stamp, 2*t) == 4800);
    // Fn falls inside the last tap. Keep the first 50 ms of this 100 ms buffer.
    AVAudioFrameCount kept = framesBeforeStop(4800, 48000, stamp, t + t/20);
    assert(kept == 2400 || kept == 2399);
    puts("Passed pre-stop, post-stop and split microphone buffer checks");
}
static void testDebugArchive(NSData *pcm) {
    DebugArchive *archive = history.debugArchive;
    NSString *uid = history.entries[1].uid;
    assert(![archive recording:uid]);
    [archive save:uid pcm:pcm trace:@{@"raw":@"Um, first.", @"final":@"First."}];
    [archive flush];
    NSURL *url = [archive recording:uid];
    assert(url);
    AVAudioFile *wave = [[AVAudioFile alloc] initForReading:url error:NULL];
    assert(wave.processingFormat.sampleRate == 16000 && wave.length == pcm.length/2);
    assert([[[NSData dataWithContentsOfURL:url] subdataWithRange:NSMakeRange(44, pcm.length)] isEqual:pcm]);
    NSURL *json = [url.URLByDeletingPathExtension URLByAppendingPathExtension:@"json"];
    NSDictionary *trace = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:json]
                                                         options:0 error:NULL];
    assert([trace[@"raw"] isEqual:@"Um, first."]);
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDate *old = [NSDate dateWithTimeIntervalSinceNow:-8*86400];
    assert([fm setAttributes:@{NSFileModificationDate:old} ofItemAtPath:url.path error:NULL]);
    [archive prune];
    [archive flush];
    assert(![archive recording:uid] && ![fm fileExistsAtPath:json.path]);
    [archive save:uid pcm:pcm trace:trace];
    [archive flush];
    // A sparse file checks size eviction without keeping 100 MB of samples.
    NSFileHandle *file = [NSFileHandle fileHandleForWritingToURL:url error:NULL];
    assert([file truncateAtOffset:100000001 error:NULL] && [file closeAndReturnError:NULL]);
    [archive prune];
    [archive flush];
    assert(![archive recording:uid] && ![fm fileExistsAtPath:json.path]);
    [archive save:uid pcm:pcm trace:trace];
    [archive remove:nil];
    [archive flush];
    assert(![archive recording:uid] && [history.last isEqual:@"First."]);
    assert([[history audio:history.entries.firstObject.uid] isEqual:pcm]);
    puts("Passed exact debug WAV, trace, expiry, size limit and isolated deletion");
}
static NSTask *dictionaryTask(NSArray *arguments) {
    NSTask *task = [NSTask new];
    task.executableURL = NSBundle.mainBundle.executableURL;
    task.arguments = [@[@"--cli"] arrayByAddingObjectsFromArray:arguments];
    task.environment = @{@"BF_TEST_SUITE":testSuite};
    task.standardOutput = [NSPipe pipe];
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    assert([task launchAndReturnError:nil]);
    return task;
}
static NSString *cliOutput(NSTask *task, int code) {
    [task waitUntilExit];
    assert(task.terminationStatus == code);
    NSData *output = [[task.standardOutput fileHandleForReading] readDataToEndOfFile];
    return [[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding];
}
static void testDictionaryCLI(void) {
    assert(!saveDictionary(@"AppKit = app kit", @""));
    NSString *opened = dictionarySource();
    NSTask *one = dictionaryTask(@[@"learn", @"Orbit", @"or bit"]);
    NSTask *two = dictionaryTask(@[@"learn", @"Orbit", @"Ohrbit"]);
    cliOutput(one, 0);
    cliOutput(two, 0);
    assert([applyDictionary(@"or bit") isEqual:@"or bit"]);
    reloadDictionary();
    assert([applyDictionary(@"or bit Ohrbit app kit") isEqual:@"Orbit Orbit AppKit"]);
    NSString *updated = dictionarySource();
    assert(saveDictionary(@"Outdated", opened));
    cliOutput(dictionaryTask(@[@"dictionary", @"add", @"Orbit", @"OR BIT"]), 0);
    cliOutput(dictionaryTask(@[@"learn", @"Collision", @"ohrbit"]), 1);
    cliOutput(dictionaryTask(@[@"learn", @"Invalid\nSecond"]), 1);
    assert([dictionarySource() isEqual:updated]);
    assert([cliOutput(dictionaryTask(@[@"dictionary", @"test", @"OR BIT, Orbiting."]), 0)
            isEqual:@"Orbit, Orbiting.\n"]);
    cliOutput(dictionaryTask(@[@"dictionary", @"remove", @"Orbit"]), 0);
    assert([cliOutput(dictionaryTask(@[@"dictionary", @"list"]), 0) isEqual:@"AppKit = app kit\n"]);
    assert(!saveDictionary(@"", opened));
    puts("Passed CLI merge, concurrent writers, conflict handling and live dictionary reload");
}
static void testLiveHUD(void) {
    assert(!setDictionary(@"Orbit = or bit, Ohrbit, or\nAppKit = app kit"));
    assert([applyDictionary(@"OHRBIT, or bit! Orbiting app kit.") isEqual:@"Orbit, Orbit! Orbiting AppKit."]);
    assert(setDictionary(@"Orbit = alias\nSomeone = alias"));
    assert([finishSpelling(@"Send to Orbit.", @"Send to it.") isEqual:@"Send to Orbit."]);
    core_Phase previous = phase;
    phase = core_Phase_Listening;
    resetPreview();
    [hud show:@"Listening…" recording:YES];
    updatePreview(@"Go to Ohrbit.", .6, 1);
    NSAttributedString *change = hud.label.attributedStringValue;
    assert([change.string isEqual:@"Go to Ohrbit. Orbit."]);
    assert([change attribute:NSStrikethroughStyleAttributeName atIndex:6 effectiveRange:NULL]);
    assert(![change attribute:NSStrikethroughStyleAttributeName atIndex:14 effectiveRange:NULL]);
    assert(![[change attribute:NSForegroundColorAttributeName atIndex:14 effectiveRange:NULL] isEqual:NSColor.whiteColor]);
    [prefs setBool:NO forKey:@"showCorrections"];
    updatePreview(@"Go to Ohrbit. Next.", .6, 1.1);
    assert([hud.label.stringValue isEqual:@"Go to Orbit. Next."]);
    assert(![hud.label.attributedStringValue attribute:NSStrikethroughStyleAttributeName atIndex:6 effectiveRange:NULL]);
    [prefs setBool:YES forKey:@"showCorrections"];
    NSString *before = @"My recipe calls for two tomatoes. I mean three tomatoes.";
    NSString *final = @"My recipe calls for three tomatoes.";
    double t = CACurrentMediaTime();
    for (int i = 0; i < 200; i++) {
        @autoreleasepool {
            hud.label.attributedStringValue = wordChanges(before, final, YES);
            hud.label.attributedStringValue = wordChanges(before, final, NO);
            assert([hud.label.stringValue isEqual:final]);
        }
    }
    printf("Word diff and two HUD label assignments %.3f ms mean (200 iterations)\n", (CACurrentMediaTime()-t)*5);
    resetPreview();
    if (testVedu) {
        NSString *spoken = @"I said four, no wait, five bananas.";
        updatePreview(spoken, .65, 2.0);
        updatePreview(spoken, .12, 2.3);
        assert([hud.label.stringValue isEqual:spoken]);
        t = CACurrentMediaTime();
        updatePreview(spoken, .10, 2.6);
        while (![hud.label.attributedStringValue attribute:NSStrikethroughStyleAttributeName atIndex:7 effectiveRange:NULL] && CACurrentMediaTime()-t < 2)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
        assert([hud.label.stringValue containsString:@"five bananas"]);
        assert([hud.label.attributedStringValue attribute:NSStrikethroughStyleAttributeName atIndex:7 effectiveRange:NULL]);
        printf("Live Vedu to first highlighted edit %.1f ms after pause trigger\n", (CACurrentMediaTime()-t)*1000);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.30]];
        assert([hud.label.stringValue isEqual:@"I said five bananas."]);
        updatePreview(spoken, .1, 4.0);
        assert([hud.label.stringValue isEqual:@"I said five bananas."]);
        updatePreview([spoken stringByAppendingString:@" Next."], .6, 4.1);
        assert([hud.label.stringValue isEqual:@"I said five bananas. Next."]);
        updatePreview(@"Please take four no wait five apples.", .6, 5.0);
        updatePreview(@"Please take four no wait five apples.", .1, 5.6);
        updatePreview(@"New speech.", .6, 5.7);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.65]];
        assert([hud.label.stringValue isEqual:@"New speech."]);
        assert(cleanPreview(@"Try Tuesday, no wait, Wednesday.", ^(NSString *r) { assert(0); }));
        __block NSString *answer;
        cleanTranscript(spoken, 2, ^(NSString *r) { answer = r; });
        t = CACurrentMediaTime();
        while (!answer && CACurrentMediaTime()-t < 2)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        assert([answer isEqual:@"I said five bananas."]);
    }
    assert(!setDictionary(@""));
    resetPreview();
    [hud hide];
    phase = previous;
    puts("Passed dictionary, inline word changes and live HUD checks");
}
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
        testBufferedStop();
        testDictionaryCLI();
        folder = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
            URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        history = [[History alloc] initAt:folder];
        assert(!history.warning && history.entries.count == 0);
        [history begin];
        assert(!history.active.debug);
        [history checkpoint:@"unfinished draft"];
        [history finish:nil];
        [history begin];
        history.active.original = @"Um, first.";
        [history finish:@"First."];
        [history begin];
        Entry *e = [history detach];
        NSData *pcm = [NSData dataWithContentsOfFile:@".build/v3/recover.pcm"];
        assert(pcm.length > 0 && [history save:e pcm:pcm]);
        history = [[History alloc] initAt:folder];
        e = history.entries.firstObject;
        assert(history.entries.count == 3 && e.canceled && [history.last isEqual:@"First."]);
        assert([history.entries[1].original isEqual:@"Um, first."]);
        assert([[history audio:e.uid] isEqual:pcm]);
        testDebugArchive(pcm);
        [history recover:e];
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:40];
        while (e.busy && until.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        assert(!e.canceled && [e.text containsString:@"fox"] && ![history audio:e.uid]);
        checkWindows();
        testPasteboard = [NSPasteboard pasteboardWithUniqueName];
        [testPasteboard setString:@"Unrelated clip" forType:NSPasteboardTypeString];
        NSString *formatted = @"First paragraph.\n\nSecond paragraph.";
        [hud offerCopy:@"Not inserted · In History · ⌃⌘V to retry" transcript:formatted];
        assert(hud.copyPending && !hud.undoPending);
        assert([[testPasteboard stringForType:NSPasteboardTypeString] isEqual:@"Unrelated clip"]);
        for (NSView *view in hud.surface.subviews) {
            if ([view isKindOfClass:NSButton.class] && !view.hidden &&
                [((NSButton *)view).title isEqual:@"Copy transcript"])
                [(NSButton *)view performClick:nil];
        }
        assert(!hud.copyPending && [hud.label.stringValue isEqual:@"Transcript copied"]);
        assert([[testPasteboard stringForType:NSPasteboardTypeString] isEqual:formatted]);
        [hud hide];
        puts("Passed explicit HUD copy with original paragraph breaks on a private pasteboard");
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
        NSRect screen = hud.panel.screen.visibleFrame;
        assert(!hud.label.hidden && NSWidth(hud.surface.frame) == MIN(640, NSWidth(screen) - 20));
        NSString *phrase = @"to the development server and check the deployment logs before lunch.";
        NSString *old = [@"Go " stringByAppendingString:phrase];
        NSString *newText = [@"Connect " stringByAppendingString:phrase];
        [prefs setDouble:1200 forKey:@"hudWidth"];
        [hud refresh];
        CGFloat wide = MIN(1200, NSWidth(screen) - 20);
        assert(NSWidth(hud.label.frame) == wide - 32 && NSWidth(hud.panel.frame) == wide + 20);
        assert(fabs(NSMidX(screen) - NSMidX(hud.panel.frame)) <= 1 && NSContainsRect(screen, hud.panel.frame));
        assert(NSMidX(hud.label.frame) == wide / 2);
        assert([wordChanges(old, newText, YES).string hasSuffix:phrase]);
        [prefs setDouble:348 forKey:@"hudWidth"];
        [hud refresh];
        assert(NSWidth(hud.label.frame) == 316);
        assert([wordChanges(old, newText, YES).string hasSuffix:@"…"]);
        [prefs removeObjectForKey:@"hudWidth"];
        [hud refresh];
        [hud notice:@"Canceled" undo:YES];
        assert(hud.undoPending && NSWidth(hud.surface.frame) == 348);
        [hud hide];
        assert(!hud.undoPending && !hud.panel.visible);
        testVedu = getenv("BF_TEST_VEDU") != NULL;
        if (testVedu) {
            [prefs setBool:YES forKey:@"veduEnabled"];
            configureCleanup();
            awaitCleanup();
            __block int fallback = 0;
            cleanTranscript(@"This response should time out.", .001, ^(NSString *result) {
                assert(!result);
                fallback++;
            });
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
            assert(fallback == 1);
            configureCleanup();
            awaitCleanup();
            puts("Passed local Vedu warmup, deadline fallback and restart");
        }
        testLiveHUD();
        [prefs setBool:YES forKey:@"debugRecordings"];
        clipboardVersion = NSPasteboard.generalPasteboard.changeCount;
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
    assert([history.active.text isEqual:@"test"] && history.active.debug);
    if (starts == 1) {
        requestInput(Input(Escape));
        requestInput(Input(Escape));
        post(Input(Result), ticket, @"stale", 0);
        start();
    } else {
        post(Input(Recognized), ticket, testVedu ? @"I said four, no wait, five bananas." : @"Bloodflow.", 0);
    }
}
void checkDelivery(NSString *text, BOOL previous) {
    NSString *expected = testVedu ? @"I said five bananas." : @"Bloodflow.";
    assert([text isEqual:expected] && previous == (deliveries == 1));
    if (testVedu)
        assert([history.entries.firstObject.original isEqual:@"I said four, no wait, five bananas."]);
    if (previous) {
        assert(hud.copyPending && [hud.label.stringValue containsString:@"History"]);
        assert(![hud.label.stringValue containsString:@"copied"]);
        assert([[testPasteboard stringForType:NSPasteboardTypeString] isEqual:@"First paragraph.\n\nSecond paragraph."]);
    }
    deliveries++;
    if (!previous) {
        post(Input(Result), 3, @"duplicate", 0);
        injectPaste();
        requestInput(Input(Quit));
    }
}
void checkShutdown(void) {
    assert(NSPasteboard.generalPasteboard.changeCount == clipboardVersion);
    [testPasteboard releaseGlobally];
    assert(deliveries == 2 && starts == 2 && !hud.undoPending);
    Entry *last = history.entries.firstObject;
    NSURL *url = [history.debugArchive recording:last.uid];
    assert(url);
    NSURL *json = [url.URLByDeletingPathExtension URLByAppendingPathExtension:@"json"];
    NSDictionary *trace = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:json]
                                                         options:0 error:NULL];
    assert([trace[@"raw"] isEqual:last.original ?: last.text] && [trace[@"final"] isEqual:last.text]);
    assert([trace[@"lastPreview"] isEqual:@"test"] && [trace[@"deliveryAttempt"] isEqual:@"history"]);
    [history remove:last.uid];
    [history.debugArchive flush];
    assert(![history.debugArchive recording:last.uid]);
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
