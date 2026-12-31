#import <Foundation/Foundation.h>
#import <Cocoa/Cocoa.h>
#import "RMInputPolicy.h"

NS_ASSUME_NONNULL_BEGIN

@interface RMInputTrap : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
/// The authoritative current routing mode. Written only on the main thread
/// and read from the event-tap callback without touching window state.
@property (atomic, assign) RMCoverInputMode inputMode;
/// Receives permitted unlock keys on the main queue. The callback never sees
/// PIN text, and the original key event is always consumed by the trap.
@property (atomic, copy, nullable) void (^keyEventHandler)(NSEvent *event);

- (BOOL)start;
- (void)stop;
- (void)reassertEnabled;

@end

NS_ASSUME_NONNULL_END
