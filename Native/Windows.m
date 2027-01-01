#import "Desktop.h"

static NSMutableArray<NSArray<NSString *> *> *fields;
void mac_field(const uint8_t *label, size_t n, const uint8_t *key, size_t m, const uint8_t *options,
               size_t k) {
    @autoreleasepool {
        if (!fields)
            fields = [NSMutableArray array];
        [fields addObject:@[
            [[NSString alloc] initWithBytes:label length:n encoding:NSUTF8StringEncoding],
            [[NSString alloc] initWithBytes:key length:m encoding:NSUTF8StringEncoding],
            [[NSString alloc] initWithBytes:options length:k encoding:NSUTF8StringEncoding]
        ]];
    }
}
@interface Flipped : NSView
@end
@implementation Flipped
- (BOOL)isFlipped {
    return YES;
}
@end
@interface RowButton : NSButton
@property Entry *entry;
@end
@implementation RowButton
@end
static NSTextField *label(NSView *parent, NSString *text, NSRect frame, double size, BOOL bold) {
    NSTextField *field = [NSTextField labelWithString:text];
    field.frame = frame;
    field.font = [NSFont systemFontOfSize:size weight:bold ? NSFontWeightSemibold : NSFontWeightRegular];
    field.textColor = bold ? NSColor.labelColor : NSColor.secondaryLabelColor;
    [parent addSubview:field];
    return field;
}
static NSWindow *window(NSString *title, double w, double h) {
    NSWindow *win =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, h)
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskMiniaturizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    win.title = title;
    win.releasedWhenClosed = NO;
    win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    win.backgroundColor = [NSColor colorWithWhite:.105 alpha:1];
    [win center];
    return win;
}
static NSScrollView *scroll(NSWindow *win, NSRect frame) {
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:frame];
    s.drawsBackground = NO;
    s.hasVerticalScroller = YES;
    s.autohidesScrollers = YES;
    s.documentView = [Flipped new];
    [win.contentView addSubview:s];
    return s;
}
static NSString *opacityKey(void) {
    return [[prefs stringForKey:@"hudStyle"] isEqual:@"Black"] ? @"blackOpacity" : @"glassOpacity";
}
static BOOL allowed(NSString *key) {
    return [key isEqual:@"Accessibility"]
               ? AXIsProcessTrusted()
               : [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] ==
                     AVAuthorizationStatusAuthorized;
}
@interface Windows : NSObject <NSSearchFieldDelegate, NSSoundDelegate>
@property NSWindow *settings, *log;
@property NSScrollView *form, *rows;
@property NSSearchField *query;
@property NSTextField *percentage, *widthValue;
@property NSSound *playback;
@property NSString *playingID;
@end
static Windows *windows;
@implementation Windows
- (void)editDictionary:(NSString *)source original:(NSString *)original error:(NSString *)problem {
    NSAlert *sheet = [NSAlert new];
    sheet.messageText = @"Personal dictionary";
    sheet.informativeText = problem ?: @"Enter one preferred spelling per line. Add mishearings after an equals sign, separated by commas. For example, Bloodflow = blood flow, blood flo.";
    NSScrollView *box = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 410, 168)];
    box.hasVerticalScroller = YES;
    box.borderType = NSBezelBorder;
    NSTextView *edit = [[NSTextView alloc] initWithFrame:box.contentView.bounds];
    edit.autoresizingMask = NSViewWidthSizable;
    edit.richText = NO;
    edit.automaticQuoteSubstitutionEnabled = NO;
    edit.automaticDashSubstitutionEnabled = NO;
    edit.automaticSpellingCorrectionEnabled = NO;
    edit.automaticTextReplacementEnabled = NO;
    edit.textContainerInset = NSMakeSize(5, 8);
    edit.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightRegular];
    edit.string = source;
    box.documentView = edit;
    sheet.accessoryView = box;
    [sheet addButtonWithTitle:@"Save"];
    [sheet addButtonWithTitle:@"Cancel"];
    sheet.window.initialFirstResponder = edit;
    [sheet beginSheetModalForWindow:_settings completionHandler:^(NSModalResponse action) {
        if (action != NSAlertFirstButtonReturn)
            return;
        NSString *rules = [edit.string copy];
        NSString *error = saveDictionary(rules, original);
        if (error) {
            [self editDictionary:rules original:original error:error];
            return;
        }
        requestInput(Input(Preferences));
    }];
}
- (void)change:(NSControl *)view {
    NSString *key = view.identifier;
    if ([key isEqual:@"personalDictionary"]) {
        NSString *source = dictionarySource();
        [self editDictionary:source original:source error:nil];
        return;
    }
    if ([key isEqual:@"clearRecordings"]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Delete all debug recordings?";
        alert.informativeText = @"Deletes saved WAV files and diagnostic reports. History and canceled takes stay available.";
        [alert addButtonWithTitle:@"Cancel"];
        [alert addButtonWithTitle:@"Delete recordings"].hasDestructiveAction = YES;
        [alert beginSheetModalForWindow:_settings completionHandler:^(NSModalResponse choice) {
            if (choice == NSAlertSecondButtonReturn) {
                stopPlayback();
                [history.debugArchive remove:nil];
            }
        }];
        return;
    }
    if ([key isEqual:@"hudWidth"]) {
        double width = round(view.doubleValue / 4) * 4;
        [prefs setDouble:width forKey:key];
        _widthValue.stringValue = [NSString stringWithFormat:@"%.0f pt", width];
        // A drag must not reset an in-flight correction or restart cleanup.
        [hud refresh];
        return;
    }
    if ([key isEqual:@"opacity"]) {
        [prefs setDouble:view.doubleValue forKey:opacityKey()];
        _percentage.stringValue = [NSString stringWithFormat:@"%.0f%%", view.doubleValue * 100];
    } else if ([key isEqual:@"start"] || [key isEqual:@"finish"] || [key isEqual:@"reset"]) {
        core_Keys current = mac_keys();
        NSMutableArray *pair = [@[
            [NSString stringWithFormat:@"%d-%d", current.start, current.start_single ? 1 : 2],
            [NSString stringWithFormat:@"%d-%d", current.finish, current.finish_single ? 1 : 2]
        ] mutableCopy];
        if ([key isEqual:@"reset"])
            [prefs removeObjectForKey:@"dictationShortcuts"];
        else {
            pair[[key isEqual:@"start"] ? 0 : 1] = shortcutIDs()[[(NSPopUpButton *)view indexOfSelectedItem]];
            [prefs setObject:pair forKey:@"dictationShortcuts"];
        }
    } else if ([key isEqual:@"Accessibility"] || [key isEqual:@"Microphone"]) {
        if ([key isEqual:@"Microphone"] &&
            [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] ==
                AVAuthorizationStatusNotDetermined) {
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio
                                     completionHandler:^(BOOL granted) {
                                         mainAsync([self drawForm]);
                                     }];
        } else
            [NSWorkspace.sharedWorkspace
                openURL:[NSURL
                            URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?Privacy_"
                                              stringByAppendingString:key]]];
        return;
    } else if ([view isKindOfClass:NSSegmentedControl.class]) {
        NSSegmentedControl *seg = (id)view;
        [prefs setObject:[seg labelForSegment:seg.selectedSegment] forKey:key];
    } else {
        BOOL on = [(NSSwitch *)view state] == NSControlStateValueOn;
        [prefs setBool:[key isEqual:@"compactHUD"] ? !on : on forKey:key];
        if ([key isEqual:@"debugRecordings"] && !on)
            history.active.debug = NO;
    }
    requestInput(Input(Preferences));
    if ([key isEqual:@"reset"] || [key isEqual:@"hudStyle"])
        [self drawForm];
}
- (void)drawForm {
    if (!_form)
        return;
    NSView *v = _form.documentView;
    v.subviews = @[];
    CGFloat y = 12;
    for (NSArray *spec in fields) {
        NSString *title = spec[0], *key = spec[1], *options = spec[2];
        if (!key.length) {
            y += 7;
            label(v, title, NSMakeRect(22, y, 400, 22), 16, YES).textColor = redInk();
            y += 32;
            continue;
        }
        if (![key isEqual:@"reset"])
            label(v, title, NSMakeRect(24, y + 5, 245, 21), 13, NO).textColor = NSColor.labelColor;
        NSControl *c = nil;
        NSRect rect = NSMakeRect(252, y, 216, 27);
        if ([key isEqual:@"personalDictionary"]) {
            c = [NSButton buttonWithTitle:@"Edit dictionary…" target:self action:@selector(change:)];
            rect.origin.x = 297;
            rect.size.width = 171;
        } else if ([key isEqual:@"clearRecordings"]) {
            c = [NSButton buttonWithTitle:@"Delete recordings…" target:self action:@selector(change:)];
            rect.origin.x = 297;
            rect.size.width = 171;
        } else if ([key isEqual:@"veduStatus"]) {
            label(v, cleanupStatus(), NSMakeRect(194, y + 5, 272, 21), 12, NO).alignment = NSTextAlignmentRight;
        } else if ([key isEqual:@"hudWidth"]) {
            c = [NSSlider sliderWithValue:[prefs doubleForKey:key] minValue:348 maxValue:1200
                                  target:self action:@selector(change:)];
            c.continuous = YES;
            rect.size.width = 146;
            _widthValue = label(v, [NSString stringWithFormat:@"%.0f pt", c.doubleValue],
                                NSMakeRect(401, y + 5, 65, 20), 13, NO);
            _widthValue.alignment = NSTextAlignmentRight;
        } else if ([key isEqual:@"opacity"]) {
            c = [NSSlider sliderWithValue:[prefs doubleForKey:opacityKey()]
                                 minValue:0
                                 maxValue:1
                                   target:self
                                   action:@selector(change:)];
            rect.size.width = 158;
            _percentage = label(v, [NSString stringWithFormat:@"%.0f%%", c.doubleValue * 100],
                                NSMakeRect(413, y + 5, 53, 20), 13, NO);
            _percentage.alignment = NSTextAlignmentRight;
        } else if ([key isEqual:@"start"] || [key isEqual:@"finish"]) {
            NSPopUpButton *pop = [NSPopUpButton new];
            core_Keys keys = mac_keys();
            BOOL start = [key isEqual:@"start"];
            NSString *choice =
                [NSString stringWithFormat:@"%d-%d", start ? keys.start : keys.finish,
                                           (start ? keys.start_single : keys.finish_single) ? 1 : 2];
            for (NSString *token in shortcutIDs())
                [pop addItemWithTitle:shortcutTitle(token)];
            [pop selectItemAtIndex:[shortcutIDs() indexOfObject:choice]];
            c = pop;
        } else if ([key isEqual:@"reset"]) {
            c = [NSButton buttonWithTitle:title target:self action:@selector(change:)];
            rect.origin.x = 20;
        } else if ([key isEqual:@"Microphone"] || [key isEqual:@"Accessibility"]) {
            BOOL ok = allowed(key);
            c = [NSButton buttonWithTitle:ok ? @"✓ Allowed" : @"Enable…"
                                   target:self
                                   action:@selector(change:)];
            c.enabled = !ok;
            rect.origin.x = 362;
            rect.size.width = 106;
        } else if ([options containsString:@"|"]) {
            NSArray *choices = [options componentsSeparatedByString:@"|"];
            NSSegmentedControl *seg =
                [NSSegmentedControl segmentedControlWithLabels:choices
                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                        target:self
                                                        action:@selector(change:)];
            seg.selectedSegment = [choices indexOfObject:[prefs stringForKey:key]];
            c = seg;
        } else if (options.length) {
            NSString *text = [key isEqual:@"paste"] && !shortcutAvailable() ? @"⌃⌘V unavailable" : options;
            label(v, text, NSMakeRect(280, y + 4, 186, 20), 14, YES).alignment = NSTextAlignmentRight;
        } else {
            NSSwitch *toggle = [NSSwitch new];
            toggle.state = ([prefs boolForKey:key] != [key isEqual:@"compactHUD"]) ? NSControlStateValueOn
                                                                                   : NSControlStateValueOff;
            rect.origin.x = 422;
            rect.size.width = 44;
            c = toggle;
        }
        if (c) {
            c.identifier = key;
            c.frame = rect;
            c.target = self;
            c.action = @selector(change:);
            [c setAccessibilityLabel:title];
            [v addSubview:c];
        }
        y += 37;
    }
    v.frame = NSMakeRect(0, 0, 478, y + 14);
}
- (void)settingsWindow {
    if (!_settings) {
        double h = MIN(612, NSScreen.mainScreen.visibleFrame.size.height - 80);
        _settings = window(@"Bloodflow Settings", 498, h);
        _form = scroll(_settings, _settings.contentView.bounds);
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:nil
                                                    usingBlock:^(NSNotification *n) {
                                                        if (self.settings.visible)
                                                            [self drawForm];
                                                    }];
    }
    [self drawForm];
    [NSApp activateIgnoringOtherApps:YES];
    [_settings makeKeyAndOrderFront:nil];
}
- (void)controlTextDidChange:(NSNotification *)n {
    [self drawRows];
    [_rows.documentView scrollPoint:NSZeroPoint];
}
- (void)playTake:(RowButton *)button {
    BOOL wasPlaying = [_playingID isEqual:button.entry.uid];
    stopPlayback();
    NSURL *url = [history.debugArchive recording:button.entry.uid];
    if (!wasPlaying && url && phase == core_Phase_Idle) {
        _playback = [[NSSound alloc] initWithContentsOfURL:url byReference:NO];
        _playback.delegate = self;
        if ([_playback play])
            _playingID = button.entry.uid;
        else
            NSBeep();
    }
    [self drawRows];
}
- (void)sound:(NSSound *)sound didFinishPlaying:(BOOL)done {
    mainAsync(if (self.playback == sound) stopPlayback());
}
- (void)revealTake:(RowButton *)button {
    NSURL *url = [history.debugArchive recording:button.entry.uid];
    if (url)
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
}
- (void)toggleOriginal:(RowButton *)b {
    b.entry.showOriginal = !b.entry.showOriginal;
    [self drawRows];
}
- (void)copyRow:(RowButton *)b {
    BOOL ok = copyText(b.entry.showOriginal ? b.entry.original : b.entry.text);
    b.title = ok ? @"Copied" : @"Retry";
    after(1, b.title = @"Copy");
}
- (void)recoverRow:(RowButton *)b {
    [history recover:b.entry];
}
- (void)deleteRow:(RowButton *)b {
    Entry *entry = b.entry;
    NSAlert *alert = [NSAlert new];
    alert.messageText = entry ? @"Delete this dictation?" : @"Clear all dictation history?";
    alert.informativeText = @"Saved text and canceled audio will be permanently removed from this Mac.";
    [alert addButtonWithTitle:@"Cancel"];
    [alert addButtonWithTitle:@"Delete"].hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:_log
                  completionHandler:^(NSModalResponse result) {
                      if (result == NSAlertSecondButtonReturn)
                          [history remove:entry.uid];
                  }];
}
- (void)drawRows {
    if (!_rows)
        return;
    NSView *v = _rows.documentView;
    v.subviews = @[];
    double y = 4;
    NSString *query =
        [_query.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDate *last = nil;
    if (history.warning) {
        label(v, history.warning, NSMakeRect(0, y, 650, 22), 13, NO).textColor = redInk();
        y += 26;
    }
    for (Entry *e in history.entries) {
        if (query.length && ![e.text localizedStandardContainsString:query] &&
            ![e.original localizedStandardContainsString:query])
            continue;
        if (!last || ![calendar isDate:last inSameDayAsDate:e.date]) {
            NSString *day = [calendar isDateInToday:e.date] ? @"Today"
                            : [calendar isDateInYesterday:e.date]
                                ? @"Yesterday"
                                : [NSDateFormatter localizedStringFromDate:e.date
                                                                 dateStyle:NSDateFormatterLongStyle
                                                                 timeStyle:NSDateFormatterNoStyle];
            label(v, day, NSMakeRect(0, y + 6, 480, 22), 14, YES);
            last = e.date;
            y += 36;
        }
        Flipped *row = [Flipped new];
        row.wantsLayer = YES;
        row.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:.055].CGColor;
        row.layer.cornerRadius = 13;
        label(row,
              [NSDateFormatter localizedStringFromDate:e.date
                                             dateStyle:NSDateFormatterNoStyle
                                             timeStyle:NSDateFormatterShortStyle],
              NSMakeRect(13, 17, 82, 20), 12, NO);
        if (e.draft && !e.canceled)
            label(row, @"Draft", NSMakeRect(13, 39, 66, 18), 12, YES).textColor = redInk();
        BOOL changed = e.original && ![e.original isEqual:e.text];
        if (e.original) {
            label(row, e.showOriginal ? @"Original" : e.dictionaryOnly ? @"Spelling" : @"Vedu", NSMakeRect(13, 39, 80, 18), 12, YES)
                .textColor = redInk();
        }
        NSString *text = e.canceled ? (e.error ? [NSString stringWithFormat:@"%@\n%@", e.error, e.text]
                                               : @"Dictation canceled")
                                    : e.showOriginal ? e.original : e.text;
        NSTextField *body = [NSTextField wrappingLabelWithString:text];
        body.selectable = YES;
        body.font = [NSFont systemFontOfSize:15];
        body.preferredMaxLayoutWidth = 415;
        double height = ceil([body.cell cellSizeForBounds:NSMakeRect(0, 0, 415, CGFLOAT_MAX)].height) + 4;
        body.frame = NSMakeRect(99, 14, 415, height);
        [row addSubview:body];
        BOOL recorded = [history.debugArchive recording:e.uid] != nil;
        double rowHeight = MAX(changed ? 82 : 70, height + 28);
        if (recorded) {
            for (int index = 0; index < 2; index++) {
                RowButton *link = [[RowButton alloc] initWithFrame:NSMakeRect(96 + 108 * index,
                                                                             height + 20, 104, 23)];
                link.entry = e;
                link.bordered = NO;
                link.alignment = NSTextAlignmentLeft;
                link.target = self;
                link.title = index ? @"Show files" : [_playingID isEqual:e.uid] ? @"Stop audio" : @"Play audio";
                link.action = index ? @selector(revealTake:) : @selector(playTake:);
                link.contentTintColor = redInk();
                [row addSubview:link];
            }
            rowHeight = MAX(rowHeight, height + 54);
        }
        row.frame = NSMakeRect(0, y, 650, rowHeight);
        [v addSubview:row];
        RowButton *button = [[RowButton alloc] initWithFrame:NSMakeRect(518, 13, 84, 30)];
        button.bezelStyle = NSBezelStylePush;
        button.entry = e;
        button.target = self;
        button.title = e.busy ? @"Working…" : e.canceled ? @"Recover" : @"Copy";
        button.enabled = !e.busy;
        button.action = e.canceled ? @selector(recoverRow:) : @selector(copyRow:);
        if (e.canceled)
            button.contentTintColor = redInk();
        [row addSubview:button];
        if (changed) {
            RowButton *toggle = [[RowButton alloc] initWithFrame:NSMakeRect(516, 45, 88, 24)];
            toggle.bordered = NO;
            toggle.entry = e;
            toggle.target = self;
            toggle.action = @selector(toggleOriginal:);
            toggle.title = e.showOriginal ? @"Cleaned" : @"Original";
            toggle.contentTintColor = redInk();
            [row addSubview:toggle];
        }
        RowButton *trash = [[RowButton alloc] initWithFrame:NSMakeRect(609, 16, 24, 24)];
        trash.bordered = NO;
        trash.image = [NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:@"Delete"];
        trash.imagePosition = NSImageOnly;
        trash.entry = e;
        trash.target = self;
        trash.action = @selector(deleteRow:);
        [row addSubview:trash];
        y += NSHeight(row.frame) + 9;
    }
    if (!last)
        label(v, query.length ? @"No matches" : @"No dictations yet", NSMakeRect(0, y + 40, 650, 28), 18, YES)
            .alignment = NSTextAlignmentCenter;
    v.frame = NSMakeRect(0, 0, 650, MAX(y, _rows.contentSize.height));
}
- (void)historyWindow {
    if (!_log) {
        double h = MIN(640, NSScreen.mainScreen.visibleFrame.size.height - 80);
        _log = window(@"Bloodflow", 720, h);
        label(_log.contentView, @"Dictations", NSMakeRect(28, h - 54, 185, 36), 26, YES);
        label(_log.contentView, @"On this Mac", NSMakeRect(410, h - 46, 110, 21), 13, NO);
        RowButton *clear = [[RowButton alloc] initWithFrame:NSMakeRect(536, h - 53, 160, 32)];
        clear.title = @"Clear history…";
        clear.bezelStyle = NSBezelStylePush;
        clear.target = self;
        clear.action = @selector(deleteRow:);
        [_log.contentView addSubview:clear];
        _query = [[NSSearchField alloc] initWithFrame:NSMakeRect(29, h - 95, 657, 28)];
        _query.placeholderString = @"Search dictations";
        _query.delegate = self;
        [_log.contentView addSubview:_query];
        _rows = scroll(_log, NSMakeRect(30, 12, 677, h - 121));
    }
    [self drawRows];
    [NSApp activateIgnoringOtherApps:YES];
    [_log makeKeyAndOrderFront:nil];
}
@end
void stopPlayback(void) {
    if (!windows.playback)
        return;
    windows.playback.delegate = nil;
    [windows.playback stop];
    windows.playback = nil;
    windows.playingID = nil;
    if (windows.log.visible)
        [windows drawRows];
}
void setupWindows(void) {
    if (!windows)
        windows = [Windows new];
}
void showSettings(void) {
    setupWindows();
    [windows settingsWindow];
}
void showHistory(void) {
    setupWindows();
    [windows historyWindow];
}
void reloadWindows(void) {
    if (windows.log.visible)
        [windows drawRows];
    if (windows.settings.visible)
        [windows drawForm];
}
void recover(NSString *uid) {
    for (Entry *entry in history.entries)
        if ([entry.uid isEqual:uid]) {
            [history recover:entry];
            break;
        }
}
#ifdef BF_CHECKS
void checkWindows(void) {
    setupWindows();
    NSCAssert(fields.count == 25, @"settings form missing");
    windows.form = scroll(window(@"Settings", 498, 612), NSMakeRect(0, 0, 498, 612));
    [windows drawForm];
    NSCAssert(windows.form.documentView.subviews.count >= 20, @"settings controls missing");
    NSSlider *width = nil;
    for (NSView *view in windows.form.documentView.subviews)
        if ([view.identifier isEqual:@"hudWidth"])
            width = (NSSlider *)view;
    NSCAssert(width.doubleValue == 640 && width.minValue == 348 && width.maxValue == 1200, @"width slider");
    width.doubleValue = 880;
    [width sendAction:width.action to:width.target];
    [windows drawForm];
    NSCAssert([windows.widthValue.stringValue isEqual:@"880 pt"] && [prefs doubleForKey:@"hudWidth"] == 880,
              @"width should survive a settings reload");
    [prefs removeObjectForKey:@"hudWidth"];
    windows.rows = scroll(window(@"History", 720, 600), NSMakeRect(0, 0, 677, 480));
    windows.query = [NSSearchField new];
    [windows drawRows];
    NSCAssert(windows.rows.documentView.subviews.count >= 2, @"history missing");
    windows.query.stringValue = @"unmatched";
    [windows drawRows];
    NSCAssert(windows.rows.documentView.subviews.count == 1, @"filter failed");
}
#endif
