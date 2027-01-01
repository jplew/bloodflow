#import "Desktop.h"

// Only the last few words can fit in the one-line HUD. Bound the word diff
// independently of the duration of the recording.
enum { maxWords = 48 };
static NSArray *words(NSString *text) {
    NSMutableArray *tokens = [NSMutableArray array];
    for (NSString *part in [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])
        if (part.length)
            [tokens addObject:part];
    return tokens.count <= maxWords ? tokens : [tokens subarrayWithRange:NSMakeRange(tokens.count-maxWords, maxWords)];
}

NSAttributedString *wordChanges(NSString *before, NSString *afterText, BOOL showRemoved) {
    NSArray *a = words(before), *b = words(afterText);
    int m = (int)a.count, n = (int)b.count;
    uint8_t common[maxWords+1][maxWords+1] = {0};
    for (int i = m-1; i >= 0; i--)
        for (int j = n-1; j >= 0; j--)
            common[i][j] = [a[i] isEqual:b[j]] ? 1 + common[i+1][j+1] : MAX(common[i+1][j], common[i][j+1]);

    NSMutableAttributedString *line = [NSMutableAttributedString new];
    NSFont *font = hud.label.font ?: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    NSColor *mint = [NSColor colorWithSRGBRed:.41 green:.97 blue:.72 alpha:1];
    NSUInteger changeEnd = 0;
    for (int i = 0, j = 0; i < m || j < n;) {
        BOOL same = i < m && j < n && [a[i] isEqual:b[j]];
        BOOL removed = !same && (j == n || (i < m && common[i+1][j] >= common[i][j+1]));
        NSString *token = removed ? a[i++] : b[j++];
        if (same)
            i++;
        if (removed && !showRemoved)
            continue;
        if (line.length)
            [line appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:@{NSFontAttributeName:font}]];
        NSMutableDictionary *style = [@{NSFontAttributeName:font,
            NSForegroundColorAttributeName:same ? NSColor.whiteColor : removed ? redInk() : mint} mutableCopy];
        if (removed)
            style[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:token attributes:style]];
        if (!same)
            changeEnd = line.length;
    }
    // Keep the latest edit visible even when a long unchanged suffix follows it.
    CGFloat available = NSWidth(hud.label.bounds) - 6;
    if (changeEnd && changeEnd < line.length && line.size.width > available) {
        NSDictionary *attrs = @{NSFontAttributeName:font, NSForegroundColorAttributeName:NSColor.whiteColor};
        CGFloat budget = available * .45;
        NSUInteger end = changeEnd;
        while (end < line.length) {
            NSRange rest = NSMakeRange(end + 1, line.length - end - 1);
            NSRange space = [line.string rangeOfString:@" " options:0 range:rest];
            NSUInteger next = space.location == NSNotFound ? line.length : space.location;
            NSString *word = [line.string substringWithRange:NSMakeRange(end, next - end)];
            budget -= [word sizeWithAttributes:attrs].width;
            if (budget < 0) {
                [line deleteCharactersInRange:NSMakeRange(end, line.length - end)];
                [line appendAttributedString:[[NSAttributedString alloc] initWithString:@"…" attributes:attrs]];
                break;
            }
            end = next;
        }
    }
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.alignment = NSTextAlignmentCenter;
    p.lineBreakMode = NSLineBreakByTruncatingHead;
    [line addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0,line.length)];
    return line;
}

static core_Pause pauseState;
static NSString *raw, *corrected, *prefix, *displayed;
static NSUInteger revision;
static void plain(NSString *text) {
    hud.label.stringValue = [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    hud.label.textColor = NSColor.whiteColor;
}
void resetPreview(void) {
    revision++;
    pauseState = (core_Pause){0};
    raw = corrected = prefix = displayed = nil;
    [hud.label.layer removeAnimationForKey:@"correction"];
}
static void crossfade(void) {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
        return;
    CATransition *fade = [CATransition animation];
    fade.type = kCATransitionFade;
    fade.duration = .16;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [hud.label.layer addAnimation:fade forKey:@"correction"];
}
static void present(NSString *old, NSString *result) {
    if ([old isEqual:result] || ![prefs boolForKey:@"showCorrections"] || hud.label.hidden) {
        plain(result);
        return;
    }
    NSUInteger token = revision;
    crossfade();
    hud.label.attributedStringValue = wordChanges(old, result, YES);
    after(.55, {
        if (token != revision || phase != core_Phase_Listening)
            return;
        crossfade();
        hud.label.attributedStringValue = wordChanges(old, result, NO);
    });
    after(1.12, {
        if (token != revision || phase != core_Phase_Listening)
            return;
        crossfade();
        plain(result);
    });
}

// Keep inference bounded to the recent phrase. Never feed a previous cleanup
// into recognition, draft checkpoints, or the final pass.
static NSString *tail(NSString *text) {
    if (text.length <= 240)
        return text;
    NSRange r = [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet
                                     options:0 range:NSMakeRange(text.length-240, 240)];
    return r.location == NSNotFound ? @"" : [text substringFromIndex:NSMaxRange(r)];
}
void updatePreview(NSString *text, double level, double now) {
    if (!text.length)
        return;
    BOOL changed = ![raw isEqual:text];
    BOOL pause = bf_pause(&pauseState, now, level, changed);
    if (changed) {
        revision++;
        NSString *previous = raw;
        raw = text;
        NSString *visible = tail(text);
        if (prefix && [text hasPrefix:prefix])
            visible = tail([corrected stringByAppendingString:[text substringFromIndex:prefix.length]]);
        else
            prefix = corrected = nil;
        if (!visible.length)
            visible = text;
        NSString *spelled = applyDictionary(visible);
        // Already-corrected names shouldn't flash again on each appended word.
        if (previous && displayed && [text hasPrefix:previous]) {
            NSString *extended = [displayed stringByAppendingString:[text substringFromIndex:previous.length]];
            if ([spelled isEqual:extended])
                visible = spelled;
        }
        displayed = spelled;
        present(visible, spelled);
    }
    if (!pause || hud.label.hidden || ![prefs boolForKey:@"liveCleanup"] || ![prefs boolForKey:@"veduEnabled"])
        return;
    NSString *input = applyDictionary(tail(text));
    if (!input.length)
        return;
    NSUInteger token = revision;
    BOOL started = cleanPreview(input, ^(NSString *output) {
        if (token != revision || phase != core_Phase_Listening || !output.length || hud.label.hidden)
            return;
        NSString *result = finishSpelling(input, output);
        corrected = result;
        prefix = text;
        if (![displayed isEqual:result]) {
            revision++;
            NSString *old = displayed;
            displayed = result;
            present(old, result);
        }
    });
    if (!started)
        pauseState.dirty = true;
}
