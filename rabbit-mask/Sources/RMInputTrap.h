#import <Foundation/Foundation.h>

@interface RMInputTrap : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
/// Lets left-button clicks reach the system Touch ID sheet while it is shown.
/// Keyboard filtering and blocking of scrolling/right-button events stay on.
@property (nonatomic, assign) BOOL mouseEventsAllowed;

- (BOOL)start;
- (void)stop;

@end
