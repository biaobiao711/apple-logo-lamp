#import <AppKit/AppKit.h>

@interface NotchOverlay : NSObject
- (instancetype)initWithMenuItem:(NSMenuItem *)item;
- (void)toggle:(NSMenuItem *)sender;
@end
