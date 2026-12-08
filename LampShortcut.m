#import "LampShortcut.h"
#import <Carbon/Carbon.h>

static NSString *const LampPreferenceKey = @"LampToggleShortcut";
static NSString *const NotchPreferenceKey = @"NotchToggleShortcut";
static NSString *const CodeKey = @"keyCode";
static NSString *const ModifiersKey = @"modifiers";
static NSString *const MenuKey = @"keyEquivalent";
static const OSType ShortcutSignature = 0x4C414D50;
static const NSEventModifierFlags ShortcutModifiers = NSEventModifierFlagControl | NSEventModifierFlagOption |
    NSEventModifierFlagShift | NSEventModifierFlagCommand;

static NSDictionary *DefaultBinding(UInt16 keyCode, NSString *key) {
    NSEventModifierFlags modifiers = NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand;
    return @{CodeKey: @(keyCode), ModifiersKey: @(modifiers), MenuKey: key};
}

static NSDictionary *LoadBinding(NSString *preferenceKey, NSDictionary *defaultBinding) {
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:preferenceKey];
    if (!saved) {
        return defaultBinding;
    }
    NSNumber *code = saved[CodeKey];
    NSNumber *modifiers = saved[ModifiersKey];
    NSString *key = saved[MenuKey];
    if (![code isKindOfClass:NSNumber.class] || code.unsignedIntegerValue > UINT16_MAX ||
        ![modifiers isKindOfClass:NSNumber.class] ||
        ![key isKindOfClass:NSString.class] || key.length != 1) {
        return nil;
    }
    return saved;
}

static BOOL SameChord(NSDictionary *first, NSDictionary *second) {
    return [first[CodeKey] isEqual:second[CodeKey]] && [first[ModifiersKey] isEqual:second[ModifiersKey]];
}

static UInt32 CarbonModifiers(NSEventModifierFlags flags) {
    UInt32 result = 0;
    if (flags & NSEventModifierFlagControl) result |= controlKey;
    if (flags & NSEventModifierFlagOption) result |= optionKey;
    if (flags & NSEventModifierFlagShift) result |= shiftKey;
    if (flags & NSEventModifierFlagCommand) result |= cmdKey;
    return result;
}

static BOOL IsSystemShortcut(UInt32 keyCode, UInt32 modifiers) {
    CFArrayRef keys = NULL;
    if (CopySymbolicHotKeys(&keys) != noErr || !keys) {
        return NO;
    }
    NSArray<NSDictionary *> *shortcuts = CFBridgingRelease(keys);
    for (NSDictionary *shortcut in shortcuts) {
        if ([shortcut[(__bridge NSString *)kHISymbolicHotKeyEnabled] boolValue] &&
            [shortcut[(__bridge NSString *)kHISymbolicHotKeyCode] unsignedIntValue] == keyCode &&
            [shortcut[(__bridge NSString *)kHISymbolicHotKeyModifiers] unsignedIntValue] == modifiers) {
            return YES;
        }
    }
    return NO;
}

static NSString *MenuKeyFromEvent(NSEvent *event) {
    switch (event.keyCode) {
        case kVK_Delete: return @"\b";
        case kVK_ForwardDelete: return @"\177";
        case kVK_Return: return @"\r";
        default: break;
    }
    NSString *key = [event charactersByApplyingModifiers:0] ?: event.charactersIgnoringModifiers;
    if (key.length != 1 || [key characterAtIndex:0] == 0) {
        return nil;
    }
    NSString *lower = key.lowercaseString;
    return lower.length == 1 ? lower : key;
}

static NSString *BindingTitle(NSDictionary *binding) {
    if (!binding) {
        return @"录制快捷键";
    }
    NSEventModifierFlags flags = [binding[ModifiersKey] unsignedIntegerValue];
    NSMutableString *title = [NSMutableString string];
    if (flags & NSEventModifierFlagControl) [title appendString:@"⌃"];
    if (flags & NSEventModifierFlagOption) [title appendString:@"⌥"];
    if (flags & NSEventModifierFlagShift) [title appendString:@"⇧"];
    if (flags & NSEventModifierFlagCommand) [title appendString:@"⌘"];

    NSString *key = binding[MenuKey];
    unichar character = [key characterAtIndex:0];
    if (character >= NSF1FunctionKey && character <= NSF20FunctionKey) {
        [title appendFormat:@"F%d", character - NSF1FunctionKey + 1];
        return title;
    }
    NSDictionary *specialKeys = @{
        @(NSUpArrowFunctionKey): @"↑", @(NSDownArrowFunctionKey): @"↓",
        @(NSLeftArrowFunctionKey): @"←", @(NSRightArrowFunctionKey): @"→",
        @(' '): @"空格", @('\t'): @"⇥", @('\r'): @"↩", @('\b'): @"⌫", @('\177'): @"⌦",
        @(NSEnterCharacter): @"⌤", @(0x1b): @"Esc",
        @(NSHomeFunctionKey): @"↖", @(NSEndFunctionKey): @"↘",
        @(NSPageUpFunctionKey): @"⇞", @(NSPageDownFunctionKey): @"⇟",
    };
    [title appendString:specialKeys[@(character)] ?: key.uppercaseString];
    return title;
}

@interface LampShortcutAction : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *preferenceKey;
@property (nonatomic, strong) NSMenuItem *menuItem;
@property (nonatomic, copy) dispatch_block_t handler;
@property (nonatomic, copy) NSDictionary *defaultBinding;
@property (nonatomic, copy) NSDictionary *binding;
@property (nonatomic) EventHotKeyRef registration;
@property (nonatomic) UInt32 activeID;
@property (nonatomic, strong) NSButton *recordButton;
@property (nonatomic, strong) NSButton *clearButton;
@end

@implementation LampShortcutAction
@end

static LampShortcutAction *MakeShortcut(NSString *title, NSString *preferenceKey, NSMenuItem *item,
                                        NSDictionary *defaultBinding, dispatch_block_t handler) {
    LampShortcutAction *shortcut = [LampShortcutAction new];
    shortcut.title = title;
    shortcut.preferenceKey = preferenceKey;
    shortcut.menuItem = item;
    shortcut.handler = handler;
    shortcut.defaultBinding = defaultBinding;
    shortcut.binding = LoadBinding(preferenceKey, defaultBinding);
    return shortcut;
}

@class LampShortcutWindow;

@interface LampShortcut () <NSWindowDelegate>
@property (nonatomic, copy) NSArray<LampShortcutAction *> *shortcuts;
@property (nonatomic) EventHandlerRef eventHandler;
@property (nonatomic) UInt32 nextID;
@property (nonatomic, strong) LampShortcutAction *recordingShortcut;
@property (nonatomic) BOOL menuTracking;
@property (nonatomic, strong) LampShortcutWindow *window;
@property (nonatomic, strong) NSTextField *hint;
- (BOOL)recordKey:(NSEvent *)event;
- (OSStatus)handleHotKey:(EventRef)event;
@end

@interface LampShortcutWindow : NSWindow
@property (nonatomic, weak) LampShortcut *shortcut;
@end

@implementation LampShortcutWindow
- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown && [self.shortcut recordKey:event]) {
        return;
    }
    [super sendEvent:event];
}
@end

static OSStatus HandleHotKey(__unused EventHandlerCallRef call, EventRef event, void *context) {
    return [(__bridge LampShortcut *)context handleHotKey:event];
}

@implementation LampShortcut

- (instancetype)initWithLampItem:(NSMenuItem *)lampItem lampAction:(dispatch_block_t)lampAction
                       notchItem:(NSMenuItem *)notchItem notchAction:(dispatch_block_t)notchAction {
    self = [super init];
    if (self) {
        _shortcuts = @[
            MakeShortcut(@"切换机盖灯", LampPreferenceKey, lampItem, DefaultBinding(kVK_ANSI_L, @"l"), lampAction),
            MakeShortcut(@"贴顶刘海", NotchPreferenceKey, notchItem, DefaultBinding(kVK_ANSI_N, @"n"), notchAction),
        ];
        EventTypeSpec event = {kEventClassKeyboard, kEventHotKeyReleased};
        InstallEventHandler(GetApplicationEventTarget(), HandleHotKey, 1, &event, (__bridge void *)self, &_eventHandler);
        [self resumeShortcuts];
        [self showHint:nil];
    }
    return self;
}

- (void)dealloc {
    [self pauseShortcuts];
    if (_eventHandler) {
        RemoveEventHandler(_eventHandler);
    }
}

- (OSStatus)handleHotKey:(EventRef)event {
    EventHotKeyID identifier;
    OSStatus result = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL,
        sizeof identifier, NULL, &identifier);
    if (result != noErr || identifier.signature != ShortcutSignature) {
        return eventNotHandledErr;
    }
    for (LampShortcutAction *shortcut in self.shortcuts) {
        if (shortcut.registration && shortcut.activeID == identifier.id) {
            shortcut.handler();
            return noErr;
        }
    }
    return eventNotHandledErr;
}

- (OSStatus)registerBinding:(NSDictionary *)binding forShortcut:(LampShortcutAction *)shortcut {
    if (!self.eventHandler) {
        return eventInternalErr;
    }
    NSEventModifierFlags flags = [binding[ModifiersKey] unsignedIntegerValue];
    UInt32 modifiers = CarbonModifiers(flags);
    UInt32 code = [binding[CodeKey] unsignedIntValue];
    NSString *key = binding[MenuKey];
    BOOL reservedMenuItem = flags == NSEventModifierFlagCommand && ([key isEqual:@","] || [key isEqual:@"q"]);
    if (reservedMenuItem || IsSystemShortcut(code, modifiers)) {
        return eventHotKeyExistsErr;
    }
    EventHotKeyID eventID = {ShortcutSignature, ++self.nextID};
    EventHotKeyRef registration = NULL;
    OSStatus status = RegisterEventHotKey(code, modifiers, eventID, GetApplicationEventTarget(), kEventHotKeyExclusive, &registration);
    if (status == noErr) {
        [self unregisterShortcut:shortcut];
        shortcut.registration = registration;
        shortcut.activeID = eventID.id;
    }
    return status;
}

- (void)unregisterShortcut:(LampShortcutAction *)shortcut {
    if (shortcut.registration) {
        UnregisterEventHotKey(shortcut.registration);
        shortcut.registration = NULL;
    }
}

- (void)pauseShortcuts {
    for (LampShortcutAction *shortcut in self.shortcuts) {
        [self unregisterShortcut:shortcut];
    }
}

- (void)resumeShortcuts {
    if (self.recordingShortcut || self.menuTracking) {
        return;
    }
    for (LampShortcutAction *shortcut in self.shortcuts) {
        if (shortcut.binding && !shortcut.registration) {
            [self registerBinding:shortcut.binding forShortcut:shortcut];
        }
    }
}

- (void)applyBinding:(NSDictionary *)binding toShortcut:(LampShortcutAction *)shortcut {
    if (binding) {
        for (LampShortcutAction *other in self.shortcuts) {
            if (other != shortcut && SameChord(binding, other.binding)) {
                [self showHint:[NSString stringWithFormat:@"「%@」已使用此组合键。", other.title]];
                return;
            }
        }
        if (!shortcut.registration || !SameChord(binding, shortcut.binding)) {
            OSStatus result = [self registerBinding:binding forShortcut:shortcut];
            if (result != noErr) {
                [self showHint:result == eventHotKeyExistsErr ? @"此组合键已被占用，请换一个。" : @"系统无法注册这个组合键。"];
                return;
            }
        }
    } else {
        [self unregisterShortcut:shortcut];
    }
    self.recordingShortcut = nil;
    shortcut.binding = binding;
    [NSUserDefaults.standardUserDefaults setObject:binding ?: @{} forKey:shortcut.preferenceKey];
    [self resumeShortcuts];
    [self showHint:nil];
}

- (void)showHint:(NSString *)error {
    LampShortcutAction *unavailableShortcut = nil;
    for (LampShortcutAction *shortcut in self.shortcuts) {
        if (!self.menuTracking) {
            shortcut.menuItem.keyEquivalent = shortcut.registration ? shortcut.binding[MenuKey] : @"";
            shortcut.menuItem.keyEquivalentModifierMask = shortcut.registration ? [shortcut.binding[ModifiersKey] unsignedIntegerValue] : 0;
        }
        BOOL unavailable = shortcut.binding && !shortcut.registration && !self.recordingShortcut && !self.menuTracking;
        if (unavailable && !unavailableShortcut) {
            unavailableShortcut = shortcut;
        }
        NSButton *recordButton = shortcut.recordButton;
        recordButton.title = shortcut == self.recordingShortcut ? @"按下组合键…" : BindingTitle(shortcut.binding);
        recordButton.accessibilityValue = recordButton.title;
        recordButton.toolTip = unavailable ? @"此快捷键当前不可用，请重新录制。" : nil;
        shortcut.clearButton.enabled = shortcut.binding != nil;
    }

    if (error) {
        self.hint.stringValue = error;
    } else if (self.recordingShortcut) {
        self.hint.stringValue = @"按下组合键，按 Esc 取消。";
    } else if (unavailableShortcut) {
        self.hint.stringValue = [NSString stringWithFormat:@"「%@」的快捷键当前不可用，请重新录制。", unavailableShortcut.title];
    } else {
        self.hint.stringValue = @"点按快捷键框，用键盘录制组合键。";
    }
    self.hint.textColor = error ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
}

- (void)cancelRecording {
    if (self.recordingShortcut) {
        self.recordingShortcut = nil;
        [self resumeShortcuts];
        [self showHint:nil];
    }
}

- (void)toggleRecording:(NSButton *)sender {
    LampShortcutAction *shortcut = self.shortcuts[sender.tag];
    if (shortcut == self.recordingShortcut) {
        [self cancelRecording];
    } else {
        // Let the window receive the other row's chord so it can report a conflict.
        [self pauseShortcuts];
        self.recordingShortcut = shortcut;
        [self showHint:nil];
    }
}

- (BOOL)recordKey:(NSEvent *)event {
    LampShortcutAction *shortcut = self.recordingShortcut;
    if (!shortcut) {
        return NO;
    }
    if (event.isARepeat) {
        return YES;
    }
    NSEventModifierFlags flags = event.modifierFlags & ShortcutModifiers;
    if (event.keyCode == kVK_Escape && !flags) {
        [self cancelRecording];
        return YES;
    }
    NSString *key = MenuKeyFromEvent(event);
    if (!key || !(flags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) {
        [self showHint:@"请按带 ⌘、⌃ 或 ⌥ 的组合键。"];
        return YES;
    }
    [self applyBinding:@{CodeKey: @(event.keyCode), ModifiersKey: @(flags), MenuKey: key} toShortcut:shortcut];
    return YES;
}

- (void)clearShortcut:(NSButton *)sender {
    [self applyBinding:nil toShortcut:self.shortcuts[sender.tag]];
}

- (void)restoreDefault:(NSButton *)sender {
    LampShortcutAction *shortcut = self.shortcuts[sender.tag];
    [self cancelRecording];
    [self applyBinding:shortcut.defaultBinding toShortcut:shortcut];
}

- (void)windowDidResignKey:(__unused NSNotification *)notification {
    [self cancelRecording];
}

- (void)windowWillClose:(__unused NSNotification *)notification {
    [self cancelRecording];
}

- (void)menuWillOpen:(__unused NSMenu *)menu {
    // Let the open menu handle its native key equivalent.
    self.menuTracking = YES;
    [self pauseShortcuts];
}

- (void)menuDidClose:(__unused NSMenu *)menu {
    self.menuTracking = NO;
    [self resumeShortcuts];
    [self showHint:nil];
}

- (NSStackView *)settingsRowAtIndex:(NSUInteger)index {
    LampShortcutAction *shortcut = self.shortcuts[index];
    NSTextField *label = [NSTextField labelWithString:shortcut.title];
    label.font = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];

    shortcut.recordButton = [NSButton buttonWithTitle:@"" target:self action:@selector(toggleRecording:)];
    shortcut.recordButton.accessibilityLabel = [shortcut.title stringByAppendingString:@"快捷键"];
    shortcut.recordButton.font = label.font;
    shortcut.clearButton = [NSButton buttonWithTitle:@"清除" target:self action:@selector(clearShortcut:)];
    shortcut.clearButton.accessibilityLabel = [@"清除" stringByAppendingString:shortcut.recordButton.accessibilityLabel];
    NSButton *reset = [NSButton buttonWithTitle:@"恢复默认" target:self action:@selector(restoreDefault:)];
    reset.accessibilityLabel = [@"恢复默认" stringByAppendingString:shortcut.recordButton.accessibilityLabel];
    for (NSButton *button in @[shortcut.recordButton, shortcut.clearButton, reset]) {
        button.tag = (NSInteger)index;
    }

    NSStackView *row = [NSStackView stackViewWithViews:@[label, shortcut.recordButton, shortcut.clearButton, reset]];
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8;
    [label.widthAnchor constraintEqualToConstant:108].active = YES;
    [shortcut.recordButton.widthAnchor constraintEqualToConstant:128].active = YES;
    return row;
}

- (void)showSettings {
    if (!self.window) {
        self.window = [[LampShortcutWindow alloc] initWithContentRect:NSMakeRect(0, 0, 436, 126)
                                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                              backing:NSBackingStoreBuffered defer:NO];
        self.window.title = @"快捷键设置";
        self.window.releasedWhenClosed = NO;
        self.window.delegate = self;
        self.window.shortcut = self;

        NSMutableArray<NSView *> *rows = [NSMutableArray array];
        for (NSUInteger index = 0; index < self.shortcuts.count; ++index) {
            [rows addObject:[self settingsRowAtIndex:index]];
        }
        NSStackView *settings = [NSStackView stackViewWithViews:rows];
        settings.orientation = NSUserInterfaceLayoutOrientationVertical;
        settings.alignment = NSLayoutAttributeLeading;
        settings.spacing = 12;
        self.hint = [NSTextField labelWithString:@""];
        self.hint.font = [NSFont systemFontOfSize:12];

        NSView *content = self.window.contentView;
        for (NSView *view in @[settings, self.hint]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [content addSubview:view];
        }
        [NSLayoutConstraint activateConstraints:@[
            [settings.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:22],
            [settings.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
            [settings.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-22],
            [self.hint.leadingAnchor constraintEqualToAnchor:settings.leadingAnchor],
            [self.hint.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-22],
            [self.hint.topAnchor constraintEqualToAnchor:settings.bottomAnchor constant:15],
        ]];
        [self.window center];
    }
    [self showHint:nil];
    [NSApp activate];
    [self.window makeKeyAndOrderFront:nil];
}

@end
