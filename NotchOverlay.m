#import "NotchOverlay.h"
#import <CoreGraphics/CoreGraphics.h>

static NSString *const NotchEnabledKey = @"TopEdgeNotchEnabled";
// The previous 16-inch panel's notch spans roughly 370 of its 3456 pixels.
static const CGFloat NotchWidthRatio = 370.0 / 3456.0;
static const CGFloat ShoulderRatio = 0.15;
static const CGFloat BottomCornerRatio = 0.20;
static const CGFloat TransparentAnchorHeight = 2;
static const NSTimeInterval DesktopSettleDelay = 0.25;

static CGDirectDisplayID DisplayID(NSScreen *screen) {
    return [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
}

static NSScreen *BuiltInScreen(void) {
    for (NSScreen *screen in NSScreen.screens) {
        if (CGDisplayIsBuiltin(DisplayID(screen))) {
            return screen;
        }
    }
    return nil;
}

static BOOL HasFullScreenWindow(NSScreen *screen) {
    const CGFloat tolerance = 2;
    NSRect frame = screen.frame;
    NSRect visible = screen.visibleFrame;
    // A visible Dock reservation distinguishes a regular desktop from a full-screen Space.
    if (NSWidth(visible) < NSWidth(frame) - tolerance || NSMinY(visible) > NSMinY(frame) + tolerance) {
        return NO;
    }

    CGRect display = CGDisplayBounds(DisplayID(screen));
    CGFloat inset = screen.safeAreaInsets.top;
    // Full-screen content on the PROLED display can start below the camera safe area.
    const CGFloat topAllowance = inset + 8;
    CGRect coverage = CGRectNull;
    NSArray<NSDictionary *> *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));

    for (NSDictionary *window in windows) {
        NSInteger layer = [window[(__bridge NSString *)kCGWindowLayer] integerValue];
        NSNumber *alpha = window[(__bridge NSString *)kCGWindowAlpha];
        if (layer < NSNormalWindowLevel || layer >= NSMainMenuWindowLevel || (alpha && alpha.doubleValue == 0)) {
            continue;
        }
        NSDictionary *bounds = window[(__bridge NSString *)kCGWindowBounds];
        CGRect rect;
        if (!bounds || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &rect)) {
            continue;
        }
        CGRect intersection = CGRectIntersection(rect, display);
        if (CGRectIsEmpty(intersection) || CGRectGetMinY(intersection) > CGRectGetMinY(display) + topAllowance ||
            CGRectGetMaxY(intersection) < CGRectGetMaxY(display) - tolerance) {
            continue;
        }
        coverage = CGRectUnion(coverage, intersection);
        if (CGRectGetWidth(coverage) >= CGRectGetWidth(display) - tolerance) {
            return YES;
        }
    }
    return NO;
}

@interface NotchPanel : NSPanel
@end

@implementation NotchPanel
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(__unused NSScreen *)screen { return frame; }
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface NotchSilhouetteView : NSView
@property (nonatomic) CGFloat depth;
@end

@implementation NotchSilhouetteView
- (NSView *)hitTest:(__unused NSPoint)point { return nil; }

- (void)drawRect:(__unused NSRect)dirtyRect {
    NSRect bounds = self.bounds;
    CGFloat top = NSMaxY(bounds);
    CGFloat bottom = top - self.depth;
    CGFloat left = NSMinX(bounds);
    CGFloat right = NSMaxX(bounds);
    CGFloat shoulder = self.depth * ShoulderRatio;
    CGFloat corner = self.depth * BottomCornerRatio;
    CGFloat leftSide = left + shoulder;
    CGFloat rightSide = right - shoulder;
    // Cubic control-point distance for a quarter circle, expressed as a fraction of its radius.
    const CGFloat tangent = 0.55228475;

    NSBezierPath *shape = [NSBezierPath bezierPath];
    [shape moveToPoint:NSMakePoint(left, top)];
    [shape lineToPoint:NSMakePoint(right, top)];
    [shape curveToPoint:NSMakePoint(rightSide, top - shoulder)
          controlPoint1:NSMakePoint(right - tangent * shoulder, top)
          controlPoint2:NSMakePoint(rightSide, top - shoulder + tangent * shoulder)];
    [shape lineToPoint:NSMakePoint(rightSide, bottom + corner)];
    [shape curveToPoint:NSMakePoint(rightSide - corner, bottom)
          controlPoint1:NSMakePoint(rightSide, bottom + corner - tangent * corner)
          controlPoint2:NSMakePoint(rightSide - corner + tangent * corner, bottom)];
    [shape lineToPoint:NSMakePoint(leftSide + corner, bottom)];
    [shape curveToPoint:NSMakePoint(leftSide, bottom + corner)
          controlPoint1:NSMakePoint(leftSide + corner - tangent * corner, bottom)
          controlPoint2:NSMakePoint(leftSide, bottom + corner - tangent * corner)];
    [shape lineToPoint:NSMakePoint(leftSide, top - shoulder)];
    [shape curveToPoint:NSMakePoint(left, top)
          controlPoint1:NSMakePoint(leftSide, top - shoulder + tangent * shoulder)
          controlPoint2:NSMakePoint(left + tangent * shoulder, top)];
    [shape closePath];
    [NSColor.blackColor setFill];
    [shape fill];
}
@end

@interface NotchOverlay ()
@property (nonatomic, strong) NSMenuItem *item;
@property (nonatomic, strong) NotchPanel *panel;
@property (nonatomic, strong) NotchSilhouetteView *silhouette;
@property (nonatomic) BOOL enabled;
@end

@implementation NotchOverlay
- (instancetype)initWithMenuItem:(NSMenuItem *)item {
    self = [super init];
    if (self) {
        _item = item;
        _item.target = self;
        _item.action = @selector(toggle:);
        _enabled = [NSUserDefaults.standardUserDefaults boolForKey:NotchEnabledKey];

        NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
        [workspace addObserver:self selector:@selector(desktopChanged:) name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
        [workspace addObserver:self selector:@selector(desktopChanged:) name:NSWorkspaceDidWakeNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(desktopChanged:)
                                                   name:NSApplicationDidChangeScreenParametersNotification object:nil];
        [self updateOverlay];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
}

- (void)toggle:(__unused NSMenuItem *)sender {
    self.enabled = !self.enabled;
    [NSUserDefaults.standardUserDefaults setBool:self.enabled forKey:NotchEnabledKey];
    [self updateOverlay];
}

- (void)desktopChanged:(__unused NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateOverlay) object:nil];
        if (self.enabled) {
            // Keep the panel visible while the new desktop's window layout settles.
            [self performSelector:@selector(updateOverlay) withObject:nil afterDelay:DesktopSettleDelay];
        }
    });
}

- (void)updateOverlay {
    self.item.title = self.enabled ? @"关闭贴顶刘海" : @"开启贴顶刘海";
    if (!self.enabled) {
        [self.panel orderOut:nil];
        self.item.toolTip = @"在内屏普通桌面显示贴顶刘海";
        return;
    }
    NSScreen *screen = BuiltInScreen();
    if (!screen) {
        [self.panel orderOut:nil];
        self.item.toolTip = @"等待内屏可用";
        return;
    }
    NSRect left = screen.auxiliaryTopLeftArea;
    NSRect right = screen.auxiliaryTopRightArea;
    CGFloat inset = screen.safeAreaInsets.top;
    CGFloat cameraLeft = NSMaxX(left);
    CGFloat cameraRight = NSMinX(right);
    CGFloat cameraWidth = cameraRight - cameraLeft;
    if (inset <= 0 || cameraWidth <= 0) {
        [self.panel orderOut:nil];
        self.item.toolTip = @"等待带摄像头区域的内屏";
        return;
    }
    if (HasFullScreenWindow(screen)) {
        [self.panel orderOut:nil];
        self.item.toolTip = @"全屏时暂停显示";
        return;
    }

    // Match the previous notch's screen-width proportion and cover the current camera
    // area to its full depth, with enough room for rounding outside that area.
    CGFloat roundedEdges = 2 * inset * (ShoulderRatio + BottomCornerRatio);
    CGFloat halfWidth = MAX(NSWidth(screen.frame) * NotchWidthRatio, cameraWidth + roundedEdges) / 2;
    CGFloat center = (cameraLeft + cameraRight) / 2;
    CGFloat scale = screen.backingScaleFactor;
    CGFloat minX = floor((center - halfWidth) * scale) / scale;
    CGFloat maxX = ceil((center + halfWidth) * scale) / scale;
    CGFloat width = maxX - minX;
    // A short transparent strip anchors the window in the ordinary desktop.
    CGFloat height = inset + TransparentAnchorHeight;
    NSRect frame = NSMakeRect(minX, NSMaxY(screen.frame) - height, width, height);
    if (!self.panel) {
        self.panel = [[NotchPanel alloc] initWithContentRect:frame
                                                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                    backing:NSBackingStoreBuffered defer:NO screen:screen];
        self.panel.opaque = NO;
        self.panel.backgroundColor = NSColor.clearColor;
        self.panel.hasShadow = NO;
        self.panel.ignoresMouseEvents = YES;
        self.panel.hidesOnDeactivate = NO;
        self.panel.floatingPanel = YES;
        self.panel.animationBehavior = NSWindowAnimationBehaviorNone;
        // Join other desktops while opting out of other apps' fullscreen spaces.
        self.panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
            NSWindowCollectionBehaviorCanJoinAllApplications | NSWindowCollectionBehaviorStationary |
            NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorFullScreenPrimary;
        // On the PROLED model this keeps the silhouette below the system's menu bar scene.
        self.panel.level = NSMainMenuWindowLevel + 1;
        self.silhouette = [[NotchSilhouetteView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
        self.panel.contentView = self.silhouette;
    }
    if (self.silhouette.depth != inset) {
        self.silhouette.depth = inset;
        self.silhouette.needsDisplay = YES;
    }
    if (!NSEqualRects(self.panel.frame, frame)) {
        [self.panel setFrame:frame display:YES];
    }
    if (!self.panel.visible || !self.panel.onActiveSpace) {
        [self.panel orderFrontRegardless];
    }
    self.item.toolTip = @"点按可关闭贴顶浮层";
}
@end
