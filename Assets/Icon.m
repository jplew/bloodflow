// Render the Finder icon from the menu artwork with scripts/render-icon.sh.
#import <AppKit/AppKit.h>

static NSColor *rgb(unsigned color) {
    return [NSColor colorWithSRGBRed:(color >> 16) / 255.0 green:((color >> 8) & 255) / 255.0
                               blue:(color & 255) / 255.0 alpha:1];
}

static NSData *icon(NSImage *mark, int size) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    NSAffineTransform *scale = [NSAffineTransform transform];
    [scale scaleBy:size / 1024.0];
    [scale concat];
    NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100, 100, 824, 824)
                                                       xRadius:186 yRadius:186];
    NSGradient *dark = [[NSGradient alloc] initWithStartingColor:rgb(0x2c252a) endingColor:rgb(0x100d11)];
    [dark drawInBezierPath:tile angle:-90];
    [[NSColor colorWithWhite:1 alpha:.1] setStroke];
    tile.lineWidth = 5;
    [tile stroke];
    NSShadow *glow = [NSShadow new];
    glow.shadowColor = [rgb(0xff163e) colorWithAlphaComponent:.32];
    glow.shadowBlurRadius = size * .075;
    glow.shadowOffset = NSMakeSize(0, -size * .015);
    [glow set];
    [mark drawInRect:NSMakeRect(211, 234, 602, 602)];
    [NSGraphicsContext restoreGraphicsState];
    return [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSImage *mark = [[NSImage alloc] initWithContentsOfFile:@"Assets/Bloodflow.svg"];
        if (!mark.valid)
            return 1;
        for (NSNumber *points in @[@16, @32, @128, @256, @512]) {
            for (int scale = 1; scale <= 2; scale++) {
                NSString *name = [NSString stringWithFormat:@".build/Bloodflow.iconset/icon_%@x%@%@.png",
                                  points, points, scale == 1 ? @"" : @"@2x"];
                if (![icon(mark, points.intValue * scale) writeToFile:name atomically:YES])
                    return 1;
            }
        }
    }
}
