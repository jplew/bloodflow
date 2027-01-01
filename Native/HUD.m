#import "Desktop.h"
static id path(double *v, int n, double sx, double sy) {
    CGAffineTransform scale = CGAffineTransformMakeScale(sx, sy);
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, &scale, v[0], v[1]);
    for (int i = 2; i < n; i += 6)
        CGPathAddCurveToPoint(p, &scale, v[i], v[i + 1], v[i + 2], v[i + 3], v[i + 4], v[i + 5]);
    CGPathCloseSubpath(p);
    return CFBridgingRelease(p);
}

@interface Drops : NSView
@property(nonatomic) BOOL recording, centered;
- (void)sample:(double)level;
@end
@implementation Drops {
    CADisplayLink *_clock;
    core_Wave _wave;
    double _ring[512], _levels[15];
    NSGradient *_ink;
}
- (void)setRecording:(BOOL)recording {
    _recording = recording;
    [_clock invalidate];
    _clock = nil;
    _wave = (core_Wave){0};
    memset(_levels, 0, sizeof _levels);
    self.needsDisplay = YES;
    if (recording) {
        _clock = [self displayLinkWithTarget:self selector:@selector(frame:)];
        [_clock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}
- (void)sample:(double)level {
    bf_sample(&_wave, level, CACurrentMediaTime());
}
- (void)frame:(CADisplayLink *)link {
    if (bf_frame(&_wave, _ring, 512, _levels, 15, link.targetTimestamp, _centered))
        self.needsDisplay = YES;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}
- (void)mouseUp:(NSEvent *)event {
    if (_recording)
        requestInput(Input(Transcript));
}
- (void)drawRect:(NSRect)rect {
    if (!_ink)
        _ink = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithSRGBRed:1 green:.39 blue:.39 alpha:1]
                      endingColor:[NSColor colorWithSRGBRed:.83 green:.025 blue:.15 alpha:1]];
    for (int i = 0; i < 15; i++) {
        double x = NSWidth(self.bounds) * (i + .5) / 15, points[26];
        core_Drop d = bf_drop(_levels[i], NSMidY(self.bounds));
        bf_ink(&d, x, points, 26);
        id shape = path(points, 26, 1, 1);
        [_ink drawInBezierPath:[NSBezierPath bezierPathWithCGPath:(__bridge CGPathRef)shape] angle:-90];
        [[NSColor.whiteColor colorWithAlphaComponent:.44 * _levels[i]] setStroke];
        NSBezierPath *glint = [NSBezierPath bezierPath];
        [glint appendBezierPathWithArcWithCenter:NSMakePoint(x, d.base + d.radius)
                                          radius:d.radius * .62
                                      startAngle:140
                                        endAngle:198];
        glint.lineWidth = 1.1;
        glint.lineCapStyle = NSLineCapStyleRound;
        [glint stroke];
    }
}
@end

@implementation HUD {
    NSView *_glassHost, *_glass;
    CAShapeLayer *_back, *_mask;
    NSArray *_full, *_small, *_lift;
    CGFloat _fullWidth;
    NSButton *_done, *_cancel, *_noticeButton;
    NSString *_offeredText;
    Drops *_drops;
    NSInteger _generation;
}
- (NSButton *)button:(NSString *)symbol input:(core_Input)action {
    NSString *name = action == Input(Cancel) ? @"Discard recording" : @"Finish and paste";
    NSButton *b = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol
                                                      accessibilityDescription:name]
                                     target:self
                                     action:@selector(click:)];
    b.tag = action;
    b.bordered = NO;
    b.toolTip = name;
    b.contentTintColor = NSColor.whiteColor;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 17;
    b.layer.backgroundColor =
        (action == Input(Cancel) ? [NSColor colorWithWhite:.23 alpha:1] : redInk()).CGColor;
    [_surface addSubview:b];
    return b;
}
- (void)click:(id)sender {
    if (sender == _noticeButton && _offeredText) {
        copyWithNotice(_offeredText);
        return;
    }
    requestInput((core_Input)[sender tag]);
}
- (instancetype)init {
    if (!(self = [super init]))
        return nil;
    _panel =
        [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 368, 112)
                                   styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                     backing:NSBackingStoreBuffered
                                       defer:NO];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.level = NSStatusWindowLevel;
    _panel.hidesOnDeactivate = NO;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorFullScreenAuxiliary |
                                NSWindowCollectionBehaviorIgnoresCycle;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    _panel.contentView.wantsLayer = YES;
    _surface = [NSView new];
    _glassHost = [NSView new];
    _surface.wantsLayer = YES;
    _glassHost.wantsLayer = YES;
    if (@available(macOS 26, *)) {
        NSGlassEffectView *glass = [NSGlassEffectView new];
        glass.style = NSGlassEffectViewStyleClear;
        glass.contentView = [NSView new];
        _glass = glass;
    } else {
        NSVisualEffectView *glass = [NSVisualEffectView new];
        glass.material = NSVisualEffectMaterialHUDWindow;
        glass.state = NSVisualEffectStateActive;
        glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        _glass = glass;
    }
    _glass.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [_glassHost addSubview:_glass];
    [_panel.contentView addSubview:_glassHost];
    [_panel.contentView addSubview:_surface];
    _back = [CAShapeLayer layer];
    _mask = [CAShapeLayer layer];
    _glassHost.layer.mask = _mask;
    _back.contentsScale = _mask.contentsScale = _panel.backingScaleFactor;
    [_surface.layer insertSublayer:_back atIndex:0];
    _label = [NSTextField labelWithString:@""];
    _label.textColor = NSColor.whiteColor;
    _label.alignment = NSTextAlignmentCenter;
    _label.lineBreakMode = NSLineBreakByTruncatingHead;
    _label.maximumNumberOfLines = 1;
    _label.wantsLayer = YES;
    _label.layer.shadowOpacity = .9;
    _label.layer.shadowRadius = 2;
    _label.layer.shadowOffset = CGSizeMake(0, -1);
    [_surface addSubview:_label];
    _drops = [Drops new];
    [_surface addSubview:_drops];
    _cancel = [self button:@"xmark" input:Input(Cancel)];
    _done = [self button:@"checkmark" input:Input(Toggle)];
    _noticeButton = [NSButton buttonWithTitle:@"↶  Undo" target:self action:@selector(click:)];
    _noticeButton.frame = NSMakeRect(84, 38, 180, 34);
    _noticeButton.tag = Input(Undo);
    _noticeButton.bordered = NO;
    _noticeButton.contentTintColor = redInk();
    _noticeButton.hidden = YES;
    [_surface addSubview:_noticeButton];
    NSMutableArray *lift = [NSMutableArray array];
    for (int i = 0; i <= 30; i++)
        [lift addObject:@(bf_pose(i / 30. * .46).lift)];
    _lift = lift;
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    for (NSString *title in @[ @"Scrolling", @"Center Out", @"Show Live Transcript" ]) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(click:) keyEquivalent:@""];
        item.target = self;
        item.tag = menu.numberOfItems == 1   ? Input(Scroll)
                   : menu.numberOfItems == 2 ? Input(Center)
                                             : Input(Transcript);
    }
    _drops.menu = menu;
    _drops.toolTip = @"Click to switch layout · Right-click for waveform settings";
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenChanged:)
                                              name:NSApplicationDidChangeScreenParametersNotification object:nil];
    [self refresh];
    [_panel.contentView layoutSubtreeIfNeeded];
    [_panel displayIfNeeded];
    return self;
}
- (void)sample:(double)level {
    [_drops sample:level];
}
- (NSArray *)outlines:(core_Layout)plan {
    // Extend the straight edges of the full HUD without stretching the corners.
    double width = plan.compact ? 348 : plan.width;
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:31];
    for (int i = 0; i <= 30; i++) {
        core_Pose pose = bf_pose(i / 30. * .46);
        double points[50];
        bf_outline(&pose, width, points, 50);
        [frames addObject:path(points, 50, plan.width / width, plan.height / 84)];
    }
    return frames;
}
- (void)screenChanged:(NSNotification *)note {
    if (_panel.visible)
        [self refresh];
}
- (void)refresh {
    [self refreshOnScreen:_panel.screen ?: NSScreen.mainScreen];
}
- (void)refreshOnScreen:(NSScreen *)screen {
    BOOL recording = _drops.recording;
    NSRect visible = screen.visibleFrame;
    core_Layout plan = bf_layout(recording, ![prefs boolForKey:@"compactHUD"],
                                 [prefs doubleForKey:@"hudWidth"], NSWidth(visible) - 20);
    if (plan.compact && !_small)
        _small = [self outlines:plan];
    if (!plan.compact && plan.width != _fullWidth) {
        _full = [self outlines:plan];
        _fullWidth = plan.width;
    }
    BOOL glass = ![[prefs stringForKey:@"hudStyle"] isEqual:@"Black"];
    NSWorkspace *ws = NSWorkspace.sharedWorkspace;
    core_Appearance theme =
        bf_appearance(recording, glass, [prefs doubleForKey:glass ? @"glassOpacity" : @"blackOpacity"],
                      [prefs boolForKey:@"breathingEdge"], ws.accessibilityDisplayShouldReduceTransparency,
                      ws.accessibilityDisplayShouldReduceMotion);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    double width = plan.width + 20;
    NSRect frame = NSMakeRect(NSMidX(visible) - width / 2, NSMinY(visible) + 22, width, plan.height + 28);
    if (!NSEqualRects(_panel.frame, frame)) {
        [_back removeAnimationForKey:@"flow"];
        [_mask removeAnimationForKey:@"flow"];
        [_panel setFrame:frame display:NO];
    }
    _surface.frame = _glassHost.frame = NSMakeRect(10, 14, plan.width, plan.height);
    _back.frame = _mask.frame = _glass.frame = _surface.bounds;
    if (@available(macOS 26, *))
        ((NSGlassEffectView *)_glass).cornerRadius = plan.corner;
    _back.path = _mask.path = (__bridge CGPathRef)(plan.compact ? _small : _full).lastObject;
    _glassHost.hidden = !theme.glass;
    _glass.alphaValue = theme.opacity;
    _back.fillColor = [NSColor colorWithWhite:.075 alpha:theme.fill].CGColor;
    _back.strokeColor = [NSColor colorWithWhite:1 alpha:theme.stroke].CGColor;
    if (theme.breathe && ![_back animationForKey:@"breath"]) {
        CABasicAnimation *color = [CABasicAnimation animationWithKeyPath:@"strokeColor"],
                         *stroke = [CABasicAnimation animationWithKeyPath:@"lineWidth"];
        color.fromValue = (id)[NSColor colorWithWhite:1 alpha:.2].CGColor;
        color.toValue = (id)[NSColor colorWithSRGBRed:1 green:.67 blue:.71 alpha:.84].CGColor;
        stroke.fromValue = @.85;
        stroke.toValue = @1.65;
        CAAnimationGroup *breath = [CAAnimationGroup animation];
        breath.duration = stroke.duration = color.duration = 2.1;
        breath.animations = @[ color, stroke ];
        breath.repeatCount = HUGE_VALF;
        breath.autoreverses = YES;
        breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_back addAnimation:breath forKey:@"breath"];
    } else if (!theme.breathe)
        [_back removeAnimationForKey:@"breath"];
    _drops.frame = NSMakeRect(plan.wave_x, plan.wave_y, plan.wave_width, 40);
    _label.frame = NSMakeRect(16, 12, plan.width - 32, 19);
    _cancel.frame = NSMakeRect(15, 39, 34, 34);
    _done.frame = NSMakeRect(plan.width - 49, 39, 34, 34);
    _label.hidden = plan.compact;
    _done.hidden = _cancel.hidden = !plan.buttons;
    _drops.centered = [[prefs stringForKey:@"waveMode"] isEqual:@"Center Out"];
    for (NSMenuItem *item in _drops.menu.itemArray) {
        BOOL selected = item.tag == Input(Transcript) ? ![prefs boolForKey:@"compactHUD"]
                                                     : (item.tag == Input(Center)) == _drops.centered;
        item.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [CATransaction commit];
    [_panel invalidateShadow];
}
- (void)show:(NSString *)text recording:(BOOL)recording {
    _generation++;
    _undoPending = NO;
    _offeredText = nil;
    _noticeButton.hidden = YES;
    _drops.hidden = NO;
    _label.stringValue = text;
    _label.font = [NSFont systemFontOfSize:recording ? 13 : 12 weight:NSFontWeightMedium];
    _drops.recording = recording;
    for (CALayer *layer in @[ _surface.layer, _glassHost.layer, _mask, _back ])
        [layer removeAllAnimations];
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *s in NSScreen.screens)
        if (NSPointInRect(NSEvent.mouseLocation, s.frame))
            screen = s;
    [self refreshOnScreen:screen];
    if (recording) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @0;
        fade.toValue = @1;
        fade.duration = .060;
        for (CALayer *l in @[ _surface.layer, _glassHost.layer ])
            [l addAnimation:fade forKey:@"fade"];
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            CAKeyframeAnimation *rise = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.y"],
                                *flow = [CAKeyframeAnimation animationWithKeyPath:@"path"];
            rise.duration = flow.duration = .46;
            rise.values = _lift;
            flow.values = _label.hidden ? _small : _full;
            for (CALayer *l in @[ _surface.layer, _glassHost.layer ])
                [l addAnimation:rise forKey:@"rise"];
            for (CALayer *l in @[ _back, _mask ])
                [l addAnimation:flow forKey:@"flow"];
        }
    }
    [_panel orderFrontRegardless];
}
- (void)finishing {
    _drops.recording = NO;
    _cancel.hidden = _done.hidden = YES;
    [_back removeAnimationForKey:@"breath"];
    if ([_label.stringValue isEqual:@"Listening…"])
        _label.stringValue = @"Finishing…";
}
- (void)hide {
    _generation++;
    _undoPending = NO;
    _offeredText = nil;
    [self finishing];
    [_panel orderOut:nil];
    _label.stringValue = @"";
}
- (BOOL)copyPending {
    return _offeredText != nil;
}
- (void)offerCopy:(NSString *)message transcript:(NSString *)text {
    [self notice:message undo:NO transcript:text];
}
- (void)notice:(NSString *)text undo:(BOOL)undo {
    [self notice:text undo:undo transcript:nil];
}
- (void)notice:(NSString *)text undo:(BOOL)undo transcript:(NSString *)transcript {
    [self show:text recording:NO];
    _undoPending = undo;
    _offeredText = transcript;
    BOOL actionable = undo || self.copyPending;
    _noticeButton.title = undo ? @"↶  Undo" : @"Copy transcript";
    _noticeButton.hidden = !actionable;
    _drops.hidden = actionable;
    NSInteger generation = _generation;
    after(actionable ? 6 : 3, if (self->_generation == generation)[self hide]);
}
@end
