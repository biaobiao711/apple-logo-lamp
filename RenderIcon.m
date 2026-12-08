#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

typedef NS_ENUM(NSInteger, IconStyle) {
    IconStyleApp,
    IconStyleMenuOff,
    IconStyleMenuOn,
};

static CGPathRef CopyAppleOutline(void) CF_RETURNS_RETAINED {
    const UniChar character = 0xF8FF;
    CTFontRef systemFont = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 100, NULL);
    CTFontRef logoFont = CTFontCreateForString(systemFont, CFSTR("\uF8FF"), CFRangeMake(0, 1));
    CFRelease(systemFont);

    CGGlyph glyph = 0;
    CGPathRef outline = NULL;
    if (CTFontGetGlyphsForCharacters(logoFont, &character, &glyph, 1)) {
        outline = CTFontCreatePathForGlyph(logoFont, glyph, NULL);
    }
    CFRelease(logoFont);
    return outline;
}

static CGImageRef DrawIcon(IconStyle style) CF_RETURNS_RETAINED {
    BOOL appIcon = style == IconStyleApp;
    const size_t pixels = appIcon ? 512 : 36;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, pixels, pixels, 8, 0, space, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) {
        return NULL;
    }
    CGPathRef outline = CopyAppleOutline();
    if (!outline) {
        CGContextRelease(context);
        return NULL;
    }
    CGRect bounds = CGPathGetPathBoundingBox(outline);
    CGFloat diameter = appIcon ? 388 : 30;
    CGFloat scale = diameter / MAX(CGRectGetWidth(bounds), CGRectGetHeight(bounds));
    CGAffineTransform placement = CGAffineTransformMake(scale, 0, 0, scale,
        pixels / 2.0 - CGRectGetMidX(bounds) * scale, pixels / 2.0 - CGRectGetMidY(bounds) * scale);
    CGPathRef logo = CGPathCreateCopyByTransformingPath(outline, &placement);
    CGPathRelease(outline);
    CGContextAddPath(context, logo);
    CGPathRelease(logo);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    if (appIcon) {
        CGContextSetRGBFillColor(context, 0.72, 0.74, 0.76, 1);
        CGContextSetRGBStrokeColor(context, 0.37, 0.39, 0.42, 1);
        CGContextSetLineWidth(context, 4);
        CGContextDrawPath(context, kCGPathFillStroke);
    } else if (style == IconStyleMenuOn) {
        CGContextSetRGBFillColor(context, 0, 0, 0, 1);
        CGContextFillPath(context);
    } else {
        CGContextSetRGBStrokeColor(context, 0, 0, 0, 1);
        CGContextSetLineWidth(context, 2.5);
        CGContextStrokePath(context);
    }

    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return image;
}

static BOOL WriteIcon(IconStyle style, const char *path) {
    CGImageRef image = DrawIcon(style);
    if (!image) {
        return NO;
    }
    NSURL *file = [NSURL fileURLWithPath:@(path)];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)file, CFSTR("public.png"), 1, NULL);
    if (!destination) {
        CGImageRelease(image);
        return NO;
    }
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL written = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return written;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) {
            return 1;
        }
        BOOL written = WriteIcon(IconStyleApp, argv[1]) &&
            WriteIcon(IconStyleMenuOff, argv[2]) &&
            WriteIcon(IconStyleMenuOn, argv[3]);
        return written ? 0 : 1;
    }
}
