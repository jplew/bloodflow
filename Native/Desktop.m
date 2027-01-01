#import "Desktop.h"
#import <Carbon/Carbon.h>

History *history;
HUD *hud;
core_Phase phase;
static Audio *audio;
static Target *destination;
static NSStatusItem *status;
static NSMenu *menu;
static EventHotKeyRef hotkey;
static NSString *undoID;
#ifdef BF_CHECKS
#import "../Tests/Checks.h"
#define testing YES
#else
#define testing NO
#endif
static int draining;
static NSString *string(const uint8_t *bytes, size_t n) {
    return [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding];
}

@interface Envelope : NSObject
@property core_Message message;
@property id payload;
@end
@implementation Envelope
@end
static NSMutableArray<Envelope *> *events;
static id payload;

static void enqueue(core_Message message, id value) {
    NSCAssert(NSThread.isMainThread, @"Main queue only");
    Envelope *event = [Envelope new];
    event.message = message;
    event.payload = value;
    [events addObject:event];
    if (events.count == 1)
        [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                            location:NSZeroPoint
                                       modifierFlags:0
                                           timestamp:0
                                        windowNumber:0
                                             context:nil
                                             subtype:0
                                               data1:0
                                               data2:0]
                 atStart:NO];
}
void post(core_Input kind, int64_t ticket, id value, double level) {
    enqueue((core_Message){.kind = kind, .ticket = ticket, .level = level}, value);
}
void requestInput(core_Input kind) {
    post(kind, 0, nil, 0);
}
void mac_next(core_Message *out) {
#ifdef BF_CHECKS
    static BOOL initialized;
    if (!initialized) {
        initialized = YES;
        runChecks();
    }
#endif
    payload = nil;
    while (!events.count) {
        @autoreleasepool {
            NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny
                                            untilDate:NSDate.distantFuture
                                               inMode:NSDefaultRunLoopMode
                                              dequeue:YES];
            if (e)
                [NSApp sendEvent:e];
            [NSApp updateWindows];
        }
    }
    Envelope *first = events.firstObject;
    *out = first.message;
    payload = first.payload;
    [events removeObjectAtIndex:0];
}

NSArray<NSString *> *shortcutIDs(void) {
    static NSArray *ids;
    if (!ids) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSNumber *code in @[ @63, @61, @58, @62, @59, @54, @55 ]) {
            [a addObject:[NSString stringWithFormat:@"%@-1", code]];
            [a addObject:[NSString stringWithFormat:@"%@-2", code]];
        }
        ids = a;
    }
    return ids;
}
NSString *shortcutTitle(NSString *key) {
    NSDictionary *names = @{
        @63 : @"fn",
        @61 : @"Right Option",
        @58 : @"Left Option",
        @62 : @"Right Control",
        @59 : @"Left Control",
        @54 : @"Right Command",
        @55 : @"Left Command"
    };
    return [([key hasSuffix:@"-1"] ? @"Tap " : @"Double-tap ") stringByAppendingString:names[@(key.intValue)]
                                                                                           ?: @"fn"];
}
static NSString *shortcut(int i) {
    NSArray *choices = [prefs stringArrayForKey:@"dictationShortcuts"];
    if (choices.count == 2 && [shortcutIDs() containsObject:choices[i]])
        return choices[i];
    return i ? @"63-1" : @"63-2";
}
core_Keys mac_keys(void) {
    @autoreleasepool {
        NSString *start = shortcut(0), *finish = shortcut(1);
        return (core_Keys){start.intValue, finish.intValue, [start hasSuffix:@"-1"],
                           [finish hasSuffix:@"-1"]};
    }
}
static void keyboard(NSEvent *e) {
    if (e.type == NSEventTypeKeyDown && e.keyCode == 53) {
        if (!e.isARepeat)
            requestInput(Input(Escape));
        return;
    }
    if (phase != core_Phase_Idle && phase != core_Phase_Listening)
        return;
    NSEventModifierFlags flags =
        e.modifierFlags & (NSEventModifierFlagFunction | NSEventModifierFlagCommand |
                           NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    NSEventModifierFlags flag = e.keyCode == 63                        ? NSEventModifierFlagFunction
                                : (e.keyCode == 58 || e.keyCode == 61) ? NSEventModifierFlagOption
                                : (e.keyCode == 59 || e.keyCode == 62) ? NSEventModifierFlagControl
                                                                       : NSEventModifierFlagCommand;
    int edge = e.type != NSEventTypeFlagsChanged ? -1 : flags == 0 ? 0 : flags == flag ? 1 : -1;
    // Ignore key contents. A non-modifier only cancels a pending tap.
    enqueue(
        (core_Message){
            .kind = Input(Key), .code = edge < 0 ? 0 : e.keyCode, .edge = edge, .time = e.timestamp * 1000},
        nil);
}
static OSStatus hotkeyHandler(EventHandlerCallRef handler, EventRef event, void *context) {
    static BOOL held;
    EventHotKeyID id;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof id, NULL, &id) ||
        id.signature != 0x42464C57 || id.id != 1)
        return eventNotHandledErr;
    BOOL pressed = GetEventKind(event) == kEventHotKeyPressed;
    if (pressed && !held)
        requestInput(Input(Paste));
    held = pressed;
    return noErr;
}
static void registerKey(void) {
    if (hotkey || testing)
        return;
    static EventHandlerRef handler;
    EventTypeSpec types[] = {{kEventClassKeyboard, kEventHotKeyPressed},
                             {kEventClassKeyboard, kEventHotKeyReleased}};
    if (!handler && InstallEventHandler(GetApplicationEventTarget(), hotkeyHandler, 2, types, NULL, &handler))
        return;
    if (RegisterEventHotKey(kVK_ANSI_V, controlKey | cmdKey, (EventHotKeyID){0x42464C57, 1},
                            GetApplicationEventTarget(), 0, &hotkey))
        hotkey = NULL;
}
BOOL shortcutAvailable(void) {
    return hotkey != NULL;
}

@interface Desktop : NSObject <NSMenuDelegate, NSApplicationDelegate>
@end
static Desktop *desktop;
@implementation Desktop
- (void)command:(NSMenuItem *)item {
    if (item.representedObject) {
        if (copyText([item.representedObject text]) && phase == core_Phase_Idle)
            [hud notice:@"Transcript copied" undo:NO];
        return;
    }
    requestInput((core_Input)item.tag);
}
- (void)menuNeedsUpdate:(NSMenu *)sender {
    registerKey();
    for (NSMenuItem *item in menu.itemArray) {
        if (item.tag == Input(Paste)) {
            item.enabled = phase == core_Phase_Idle && history.last.length;
            item.title = hotkey ? @"Paste last transcript     ⌃⌘V" : @"Paste last transcript";
        }
        if (item.tag == Input(Copy))
            item.hidden = !history.last.length;
        if (item.submenu)
            [menu removeItem:item];
    }
    NSMenu *recent = [NSMenu new];
    for (Entry *e in history.entries) {
        if (e.canceled || !e.text.length)
            continue;
        NSString *line = [e.text stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        if (line.length > 54)
            line =
                [[line substringWithRange:[line rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 54)]]
                    stringByAppendingString:@"…"];
        NSMenuItem *choice =
            [recent addItemWithTitle:e.draft ? [@"Draft · " stringByAppendingString:line] : line
                              action:@selector(command:)
                       keyEquivalent:@""];
        choice.representedObject = e;
        choice.target = self;
        if (recent.numberOfItems == 3)
            break;
    }
    if (recent.numberOfItems) {
        NSMenuItem *group = [menu insertItemWithTitle:@"Copy Recent"
                                               action:NULL
                                        keyEquivalent:@""
                                              atIndex:[menu indexOfItemWithTag:Input(History)] + 1];
        group.submenu = recent;
    }
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    requestInput(Input(Shutdown));
    return NSTerminateLater;
}
@end

void mac_phase(core_Phase value) {
    @autoreleasepool {
        phase = value;
        [menu removeAllItems];
        BOOL active = value != core_Phase_Idle;
        status.button.image = [NSImage imageWithSystemSymbolName:active ? @"stop.circle.fill" : @"waveform"
                                        accessibilityDescription:@"Bloodflow"];
        status.button.contentTintColor = active ? NSColor.systemRedColor : nil;
        status.button.toolTip = [@"Bloodflow · " stringByAppendingString:shortcutTitle(shortcut(active))];
    }
}
void mac_item(core_Input input, const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        if (!len) {
            [menu addItem:NSMenuItem.separatorItem];
            return;
        }
        NSString *title = string(bytes, len);
        if (input == Input(Toggle))
            title =
                [title stringByAppendingFormat:@"     %@", shortcutTitle(shortcut(phase != core_Phase_Idle))];
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(command:) keyEquivalent:@""];
        item.target = desktop;
        item.tag = input;
    }
}
void mac_authorize(int64_t ticket) {
    @autoreleasepool {
#ifdef BF_CHECKS
        post(Input(Granted), ticket, nil, 0);
        return;
#endif
        if ([Target focused].secure) {
            post(Input(Denied), ticket, @"Choose a non-password field", 0);
            return;
        }
        void (^reply)(BOOL) = ^(BOOL granted) {
            post(granted ? Input(Granted) : Input(Denied), ticket, @"Allow microphone access in Settings", 0);
        };
        AVAuthorizationStatus permission = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
        if (permission == AVAuthorizationStatusNotDetermined) {
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio
                                     completionHandler:^(BOOL allowed) {
                                         mainAsync(reply(allowed));
                                     }];
        } else
            reply(permission == AVAuthorizationStatusAuthorized);
    }
}
bool mac_begin(int64_t ticket) {
    @autoreleasepool {
#ifdef BF_CHECKS
        simulateAudio(ticket);
#else
        @try {
            if (![audio start:ticket])
                return false;
        } @catch (NSException *error) {
            return false;
        }
#endif
        [history begin];
        return true;
    }
}
void mac_record(const uint8_t *bytes, size_t n) {
    @autoreleasepool {
        [hud show:string(bytes, n) recording:YES];
        [CATransaction flush];
    }
}
void mac_label(const uint8_t *bytes, size_t n) {
    @autoreleasepool {
        hud.label.stringValue = string(bytes, n);
    }
}
void mac_preview(double level) {
    @autoreleasepool {
        [hud sample:level];
        NSString *text = payload;
        if (text.length) {
            [history checkpoint:text];
            hud.label.stringValue = [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        }
    }
}
void mac_finish(int64_t ticket, double seconds) {
    @autoreleasepool {
#ifdef BF_CHECKS
        simulateFinish(ticket);
        return;
#endif
        destination = [Target focused];
        [hud finishing];
        after(seconds, post(Input(Timeout), ticket, nil, 0));
        [audio
              stop:^(NSData *pcm, NSString *text) {
                  post(text.length ? Input(Result) : Input(Error), ticket,
                       text.length ? text
                       : text      ? @"No speech detected"
                                   : @"Recognition failed",
                       0);
              }
            finish:YES];
    }
}
bool mac_stop(bool discard, bool reset) {
    @autoreleasepool {
        destination = nil;
        [audio stop:nil finish:NO];
        if (reset) {
            audio = [Audio new];
            [audio warm];
        }
        if (discard) {
            Entry *entry = [history detach];
            if (entry.text.length)
                [history remove:entry.uid];
            return false;
        }
        return [history finish:nil];
    }
}
void mac_save(int64_t ticket) {
    @autoreleasepool {
        destination = nil;
        Entry *entry = [history detach];
        [hud hide];
        hud.undoPending = YES;
        draining++;
#ifdef BF_CHECKS
        [history save:entry pcm:nil];
        draining--;
        post(Input(Saved), ticket, nil, 0);
        return;
#endif
        [audio
              stop:^(NSData *pcm, NSString *text) {
                  BOOL saved = [history save:entry pcm:pcm];
                  post(Input(Saved), ticket, saved ? entry.uid : nil, 0);
                  draining--;
              }
            finish:NO];
    }
}
void mac_undo(bool show) {
    @autoreleasepool {
        if (!hud.undoPending)
            return;
        if (!show) {
            [hud hide];
            return;
        }
        undoID = payload;
        [hud notice:undoID ? @"Dictation canceled · Saved in History" : @"No recording to recover"
               undo:undoID != nil];
    }
}
void mac_hide(void) {
    @autoreleasepool {
        [hud hide];
    }
}
void mac_notice(const uint8_t *bytes, size_t n) {
    @autoreleasepool {
        [hud notice:n ? string(bytes, n) : payload undo:NO];
    }
}
int32_t mac_deliver(bool previous) {
    @autoreleasepool {
        Target *to = testing ? nil : previous ? [Target focused] : destination;
        destination = nil;
        NSString *text = previous ? history.last : payload;
        if (!previous)
            [history finish:text];
        if (!text.length)
            return 3;
#ifdef BF_CHECKS
        checkDelivery(text, previous);
        return 0;
#endif
        if (!copyText(text))
            return 4;
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        if ([to paste:board version:board.changeCount])
            return 0;
        return AXIsProcessTrusted() ? 1 : 2;
    }
}
void mac_control(core_Input input) {
    @autoreleasepool {
        switch (input) {
        case Input(History):
            showHistory();
            break;
        case Input(Settings):
            showSettings();
            break;
        case Input(Copy):
            copyText(history.last);
            break;
        case Input(Undo):
            if (hud.undoPending && undoID) {
                [hud hide];
                recover(undoID);
                showHistory();
            }
            break;
        case Input(Transcript):
            [prefs setBool:![prefs boolForKey:@"compactHUD"] forKey:@"compactHUD"];
            [hud refresh];
            reloadWindows();
            break;
        case Input(Scroll):
        case Input(Center):
            [prefs setObject:input == Input(Scroll) ? @"Scrolling" : @"Center Out" forKey:@"waveMode"];
            [hud refresh];
            reloadWindows();
            break;
        case Input(Preferences):
            [hud refresh];
            break;
        }
    }
}
void mac_shutdown(void) {
    @autoreleasepool {
        [hud hide];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
        while (draining && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        if (hotkey)
            UnregisterEventHotKey(hotkey);
#ifdef BF_CHECKS
        checkShutdown();
#endif
        history = nil;
    }
}

bool mac_boot(void) {
    @autoreleasepool {
        NSArray *args = NSProcessInfo.processInfo.arguments;
        if (args.count == 3 && [args[1] isEqual:@"--transcribe"])
            exit(transcribe(args[2]));
#ifdef BF_CHECKS
        testDefaults = [[NSUserDefaults alloc] initWithSuiteName:NSUUID.UUID.UUIDString];
#endif
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        desktop = [Desktop new];
        NSApp.delegate = desktop;
        [NSApp finishLaunching];
        [prefs registerDefaults:@{
            @"glassOpacity" : @.68,
            @"blackOpacity" : @.97,
            @"breathingEdge" : @YES,
            @"waveMode" : @"Scrolling",
            @"hudStyle" : @"Liquid Glass"
        }];
        events = [NSMutableArray array];
        hud = [HUD new];
        menu = [NSMenu new];
        menu.delegate = desktop;
        menu.autoenablesItems = NO;
#ifdef BF_CHECKS
        if ([args containsObject:@"--bench"])
            exit(benchmark());
        if (![args containsObject:@"--check"])
            exit(2);
        return true;
#endif
        NSURL *root = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                           inDomains:NSUserDomainMask]
                          .firstObject;
        history = [[History alloc] initAt:[root URLByAppendingPathComponent:@"Bloodflow"]];
        audio = [Audio new];
        [audio warm];
        status = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        status.menu = menu;
        registerKey();
        [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged | NSEventMaskKeyDown
                                               handler:^(NSEvent *e) {
                                                   keyboard(e);
                                               }];
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                              handler:^NSEvent *(NSEvent *e) {
                                                  if (e.keyCode == 53 &&
                                                      (hud.undoPending || phase != core_Phase_Idle)) {
                                                      keyboard(e);
                                                      return nil;
                                                  }
                                                  return e;
                                              }];
        for (NSString *name in
             @[ NSWorkspaceWillSleepNotification, NSWorkspaceSessionDidResignActiveNotification ])
            [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:name
                                                                        object:nil
                                                                         queue:NSOperationQueue.mainQueue
                                                                    usingBlock:^(NSNotification *note) {
                                                                        requestInput(Input(Interrupted));
                                                                    }];
        if (!AXIsProcessTrusted())
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)
                                              @{(__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES});
        return true;
    }
}

#ifdef BF_CHECKS
void injectPaste(void) {
    EventHotKeyID key = {0x42464C57, 1};
    for (int i = 0; i < 3; i++) {
        EventRef event = NULL;
        OSStatus status =
            CreateEvent(NULL, kEventClassKeyboard, i < 2 ? kEventHotKeyPressed : kEventHotKeyReleased,
                        GetCurrentEventTime(), kEventAttributeNone, &event);
        NSCAssert(!status, @"create hotkey");
        SetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, sizeof key, &key);
        NSCAssert(!hotkeyHandler(NULL, event, NULL), @"process hotkey");
        ReleaseEvent(event);
    }
}
void injectKey(int64_t ms, int edge) {
    enqueue((core_Message){.kind = Input(Key), .time = ms, .code = 63, .edge = edge}, nil);
}
#endif
