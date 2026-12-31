#import <Cocoa/Cocoa.h>
#import "RMPinStore.h"

@interface RMSetupWindowController : NSWindowController

- (instancetype)initWithPinStore:(RMPinStore *)pinStore;
- (void)showWindowWithMessage:(NSString *)message isError:(BOOL)isError;

@end
