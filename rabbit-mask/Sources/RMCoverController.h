#import <Cocoa/Cocoa.h>
#import "RMInputPolicy.h"

NS_ASSUME_NONNULL_BEGIN

@class RMCoverController;

@protocol RMCoverControllerDelegate <NSObject>
- (void)coverController:(RMCoverController *)controller didSubmitPIN:(NSString *)pin;
@optional
- (void)coverControllerDidRequestBiometricUnlock:(RMCoverController *)controller;
- (void)coverControllerDidRequestPINEntry:(RMCoverController *)controller;
@end

@interface RMCoverController : NSObject

@property (nonatomic, weak, nullable) id<RMCoverControllerDelegate> delegate;
@property (nonatomic, readonly, getter=isCovering) BOOL covering;
@property (nonatomic, readonly) RMCoverInputMode inputMode;
/// Called on the main thread whenever the input routing mode changes.
@property (nonatomic, copy, nullable) void (^inputModeDidChangeHandler)(RMCoverInputMode mode);

- (BOOL)beginCovering;
- (void)endCovering;
- (void)reassertCover;
- (void)recoverFocusAfterSystemTransition;
- (void)handleInputEvent:(NSEvent *)event;
- (void)setBiometricPromptActive:(BOOL)active;
- (void)showBiometricReadyPrompt;
- (void)showBiometricReadyWithMessage:(NSString *)message;
- (void)showBiometricPrompt;
- (void)showPINFallbackWithMessage:(NSString *)message;
- (void)showPINError;
- (void)showPINErrorWithCooldownUntil:(NSTimeInterval)until;

@end

NS_ASSUME_NONNULL_END
