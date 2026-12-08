#import <AppKit/AppKit.h>
#import "LampShortcut.h"
#import "NotchOverlay.h"

typedef NS_ENUM(NSInteger, LogoMode) {
    LogoModeUnavailable = -1,
    LogoModeOff = 0,
    LogoModeAutomatic = 2,
};

typedef NS_ENUM(NSInteger, LogoCommand) {
    LogoCommandRefresh,
    LogoCommandTurnOff,
    LogoCommandTurnOn,
    LogoCommandToggle,
};

static NSString *const LogoModeKey = @"LEBacklightMode";

@protocol LogoBrightnessClient <NSObject>
- (id)copyPropertyForKey:(NSString *)key;
- (BOOL)setProperty:(id)value forKey:(NSString *)key;
@end

static id<LogoBrightnessClient> OpenBrightnessClient(void) {
    // The lid LED is controlled by CoreBrightness on PROLED XDR Macs.
    NSBundle *framework = [NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/CoreBrightness.framework"];
    [framework load];
    Class clientClass = NSClassFromString(@"BrightnessSystemClient");
    id<LogoBrightnessClient> client = [[clientClass alloc] init];
    if (![client respondsToSelector:@selector(copyPropertyForKey:)] ||
        ![client respondsToSelector:@selector(setProperty:forKey:)]) {
        return nil;
    }
    return client;
}

static LogoMode ReadLogoMode(id<LogoBrightnessClient> client) {
    NSNumber *mode = [client copyPropertyForKey:LogoModeKey];
    if (![mode isKindOfClass:NSNumber.class]) {
        return LogoModeUnavailable;
    }
    switch (mode.integerValue) {
        case LogoModeOff:
            return LogoModeOff;
        case 1:  // An enabled, nonpersistent mode reported by CoreBrightness.
        case LogoModeAutomatic:
            return LogoModeAutomatic;
        default:
            return LogoModeUnavailable;
    }
}

static LogoMode SetLogoMode(id<LogoBrightnessClient> client, LogoMode target) {
    BOOL sent = [client setProperty:@(target) forKey:LogoModeKey];
    LogoMode actual = ReadLogoMode(client);
    // The daemon acknowledges delivery before it necessarily applies the change.
    for (NSUInteger attempt = 0; sent && actual != target && attempt < 10; ++attempt) {
        [NSThread sleepForTimeInterval:0.05];
        actual = ReadLogoMode(client);
    }
    return actual;
}

static NSImage *LoadMenuIcon(NSString *name) {
    NSURL *file = [NSBundle.mainBundle URLForResource:name withExtension:@"png"];
    NSImage *image = file ? [[NSImage alloc] initWithContentsOfURL:file] : nil;
    image.size = NSMakeSize(18, 18);
    image.template = YES;
    return image;
}

static NSImage *MakeMenuGlyph(NSString *symbol) {
    NSImageSymbolConfiguration *style = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
    NSImage *image = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:style];
    image.template = YES;
    return image;
}

@interface LogoLampApp : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSMenuItem *toggleItem;
@property (nonatomic, strong) LampShortcut *shortcut;
@property (nonatomic, strong) NotchOverlay *notch;
@property (nonatomic, strong) NSImage *menuIconOff;
@property (nonatomic, strong) NSImage *menuIconOn;
@property (nonatomic, strong) dispatch_queue_t brightnessQueue;
@property (nonatomic, strong) id<LogoBrightnessClient> brightnessClient;
@property (nonatomic) NSUInteger commandsInFlight;
@end

@implementation LogoLampApp

- (void)applicationDidFinishLaunching:(__unused NSNotification *)notification {
    self.brightnessQueue = dispatch_queue_create("local.playground.lidlight.brightness", DISPATCH_QUEUE_SERIAL);

    self.menuIconOff = LoadMenuIcon(@"MenuAppleOff");
    self.menuIconOn = LoadMenuIcon(@"MenuAppleOn");
    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSStatusBarButton *menuButton = self.statusItem.button;
    menuButton.image = self.menuIconOff;
    menuButton.appearsDisabled = YES;
    menuButton.toolTip = @"正在读取机盖灯状态…";
    menuButton.accessibilityLabel = @"Apple 标志灯";
    menuButton.accessibilityHelp = @"打开机盖灯菜单";

    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    self.toggleItem = [menu addItemWithTitle:@"正在读取机盖灯…" action:@selector(toggleLogo:) keyEquivalent:@""];
    self.toggleItem.target = self;
    self.toggleItem.enabled = NO;
    self.toggleItem.image = MakeMenuGlyph(@"lightbulb");
    NSMenuItem *notchItem = [menu addItemWithTitle:@"贴顶刘海" action:nil keyEquivalent:@""];
    notchItem.image = MakeMenuGlyph(@"macbook");
    self.notch = [[NotchOverlay alloc] initWithMenuItem:notchItem];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *settings = [menu addItemWithTitle:@"设置…" action:@selector(openSettings:) keyEquivalent:@","];
    settings.target = self;
    settings.image = MakeMenuGlyph(@"gearshape");
    [menu addItem:NSMenuItem.separatorItem];
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *name = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
    NSString *version = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSString *versionTitle = [NSString stringWithFormat:@"%@ %@", name, version];
    NSMenuItem *versionItem = [menu addItemWithTitle:versionTitle action:nil keyEquivalent:@""];
    versionItem.enabled = NO;
    NSMenuItem *quit = [menu addItemWithTitle:@"退出" action:@selector(terminate:) keyEquivalent:@"q"];
    quit.target = NSApp;
    quit.image = MakeMenuGlyph(@"rectangle.portrait.and.arrow.right");
    __weak LogoLampApp *weakSelf = self;
    self.shortcut = [[LampShortcut alloc] initWithLampItem:self.toggleItem lampAction:^{
        [weakSelf runLogoCommand:LogoCommandToggle];
    } notchItem:notchItem notchAction:^{
        [weakSelf.notch toggle:notchItem];
    }];
    menu.delegate = self.shortcut;
    self.statusItem.menu = menu;

    [self runLogoCommand:LogoCommandRefresh];

    // Follow changes made by other clients while the app stays in the menu bar.
    NSTimer *refresh = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf runLogoCommand:LogoCommandRefresh];
    }];
    refresh.tolerance = 1;
}

- (void)toggleLogo:(NSMenuItem *)sender {
    [self runLogoCommand:[sender.representedObject integerValue]];
}

- (void)openSettings:(__unused id)sender {
    [self.shortcut showSettings];
}

- (void)runLogoCommand:(LogoCommand)command {
    if (command == LogoCommandRefresh && self.commandsInFlight) {
        return;
    }
    ++self.commandsInFlight;
    if (command != LogoCommandRefresh) {
        self.toggleItem.enabled = NO;
    }

    dispatch_async(self.brightnessQueue, ^{
        if (!self.brightnessClient) {
            self.brightnessClient = OpenBrightnessClient();
        }
        LogoMode mode = ReadLogoMode(self.brightnessClient);
        BOOL failed = NO;
        LogoMode target = mode;
        switch (command) {
            case LogoCommandRefresh: break;
            case LogoCommandTurnOff: target = LogoModeOff; break;
            case LogoCommandTurnOn: target = LogoModeAutomatic; break;
            case LogoCommandToggle: target = mode == LogoModeOff ? LogoModeAutomatic : LogoModeOff; break;
        }
        if (mode != LogoModeUnavailable && mode != target) {
            mode = SetLogoMode(self.brightnessClient, target);
            failed = mode != target;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            --self.commandsInFlight;
            [self displayLogoMode:mode failed:failed];
        });
    });
}

- (void)displayLogoMode:(LogoMode)mode failed:(BOOL)failed {
    BOOL on = mode == LogoModeAutomatic;
    BOOL available = mode != LogoModeUnavailable;
    NSString *status;
    if (!available) {
        status = @"无法读取背光";
    } else if (failed) {
        status = @"切换未生效";
    } else {
        status = on ? @"背光已开启" : @"背光已关闭";
    }

    if (available) {
        self.toggleItem.title = on ? @"关闭机盖灯" : @"开启机盖灯";
        self.toggleItem.representedObject = @(on ? LogoCommandTurnOff : LogoCommandTurnOn);
    } else {
        self.toggleItem.title = @"机盖灯暂不可用";
        self.toggleItem.representedObject = nil;
    }
    self.toggleItem.enabled = available && self.commandsInFlight == 0;
    NSStatusBarButton *menuButton = self.statusItem.button;
    menuButton.image = on ? self.menuIconOn : self.menuIconOff;
    menuButton.appearsDisabled = !available;
    menuButton.toolTip = status;
    [menuButton setAccessibilityValue:status];
}

@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) LogoLampApp *delegate = [LogoLampApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
