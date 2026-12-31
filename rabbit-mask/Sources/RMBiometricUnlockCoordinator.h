#import <Foundation/Foundation.h>
#import "RMBiometricAuthenticator.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString * const RMBiometricUnlockEnabledDefaultsKey;

typedef NS_ENUM(NSInteger, RMBiometricStartResult) {
    RMBiometricStartResultStarted = 0,
    RMBiometricStartResultDisabled,
    RMBiometricStartResultNotEnrolled,
    RMBiometricStartResultUnavailable,
    RMBiometricStartResultLockedOut,
};

typedef NS_ENUM(NSInteger, RMBiometricUnlockEvent) {
    RMBiometricUnlockEventAuthenticated = 0,
    RMBiometricUnlockEventCancelled,
    RMBiometricUnlockEventFailed,
    RMBiometricUnlockEventLockedOut,
    RMBiometricUnlockEventUnavailable,
};

/// Owns one cover's biometric attempt. Results are always delivered on the
/// main queue, at most once, and only while the originating session is alive.
@interface RMBiometricUnlockCoordinator : NSObject

@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
@property (nonatomic, copy, nullable) void (^eventHandler)(RMBiometricUnlockEvent event);
@property (nonatomic, readonly) RMBiometricAvailability availability;
@property (nonatomic, readonly, getter=isSessionActive) BOOL sessionActive;

- (instancetype)init;
- (instancetype)initWithAuthenticator:(id<RMBiometricAuthenticating>)authenticator NS_DESIGNATED_INITIALIZER;

/// Starts a fresh session and initiates at most one system attempt.
- (RMBiometricStartResult)beginSession;

/// Invalidates any in-flight context and makes late callbacks harmless.
- (void)endSession;

@end

NS_ASSUME_NONNULL_END
