#import <Cocoa/Cocoa.h>

@class RMCoverController;

@protocol RMCoverControllerDelegate <NSObject>
- (void)coverController:(RMCoverController *)controller didSubmitPIN:(NSString *)pin;
@optional
- (void)coverControllerDidRequestBiometricUnlock:(RMCoverController *)controller;
- (void)coverControllerDidRequestPINEntry:(RMCoverController *)controller;
@end

@interface RMCoverController : NSObject

@property (nonatomic, weak) id<RMCoverControllerDelegate> delegate;
@property (nonatomic, readonly, getter=isCovering) BOOL covering;

- (BOOL)beginCovering;
- (void)endCovering;
- (void)reassertCover;
- (void)setBiometricPromptActive:(BOOL)active;
- (void)showBiometricReadyPrompt;
- (void)showBiometricReadyWithMessage:(NSString *)message;
- (void)showBiometricPrompt;
- (void)showPINFallbackWithMessage:(NSString *)message;
- (void)showPINError;
- (void)showPINErrorWithCooldownUntil:(NSTimeInterval)until;

@end
