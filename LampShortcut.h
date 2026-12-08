#import <AppKit/AppKit.h>

@interface LampShortcut : NSObject <NSMenuDelegate>
- (instancetype)initWithLampItem:(NSMenuItem *)lampItem lampAction:(dispatch_block_t)lampAction
                       notchItem:(NSMenuItem *)notchItem notchAction:(dispatch_block_t)notchAction;
- (void)showSettings;
@end
