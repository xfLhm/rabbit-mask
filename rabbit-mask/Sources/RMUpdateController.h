#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class RMUpdateController;

@protocol RMUpdateControllerDelegate <NSObject>
/// The app must return NO while masked, authenticating, editing settings, or
/// otherwise unable to tolerate an automatic relaunch.
- (BOOL)updateControllerCanApplyUpdate:(RMUpdateController *)controller;

@optional
- (void)updateControllerWillBeginUpdateTransition:(RMUpdateController *)controller;
- (void)updateController:(RMUpdateController *)controller didEndUpdateAttemptWithError:(nullable NSError *)error;
/// Called in the OLD process after the replacement instance confirmed health.
- (void)updateControllerDidHandOffToNewVersion:(RMUpdateController *)controller;
/// Called in the NEW handoff instance once the old process can be replaced.
- (void)updateControllerDidCompleteHandoffLaunch:(RMUpdateController *)controller;
- (void)updateControllerDidChangeStatus:(RMUpdateController *)controller;
@end

@interface RMUpdateController : NSObject

@property (nonatomic, weak, nullable) id<RMUpdateControllerDelegate> delegate;
@property (nonatomic, readonly) NSInteger currentBuild;
@property (nonatomic, readonly, copy) NSString *currentVersion;
/// YES from preparing an installation until the old process exits or rolls
/// back, and while a replacement process is completing its handoff.
@property (nonatomic, readonly, getter=isTransitionActive) BOOL transitionActive;
@property (nonatomic, readonly, getter=isHandoffLaunch) BOOL handoffLaunch;
@property (nonatomic, readonly, copy) NSString *statusText;
@property (nonatomic, readonly, copy, nullable) NSString *availableVersion;
@property (nonatomic, readonly, copy) NSURL *feedDirectoryURL;
@property (nonatomic, readonly, copy) NSURL *installedApplicationURL;

/// Returns the handoff token only when the environment token matches the
/// supervisor's private state file and the target build is this process.
+ (nullable NSString *)validatedHandoffTokenForCurrentProcess;

- (instancetype)init;
- (void)start;
- (void)startWithHandoffToken:(NSString *)token;
- (void)reevaluateNow;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
