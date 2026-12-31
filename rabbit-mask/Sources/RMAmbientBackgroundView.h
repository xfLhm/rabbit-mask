#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// A dark, slowly moving backdrop drawn entirely with Core Animation.
/// It follows the system Reduce Motion setting and has no timers.
@interface RMAmbientBackgroundView : NSView

- (void)refreshMotionPreference;

@end

NS_ASSUME_NONNULL_END
