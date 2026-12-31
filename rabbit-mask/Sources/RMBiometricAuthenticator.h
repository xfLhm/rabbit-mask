#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, RMBiometricAvailability) {
    RMBiometricAvailabilityAvailable = 0,
    RMBiometricAvailabilityNotEnrolled,
    RMBiometricAvailabilityUnavailable,
    RMBiometricAvailabilityLockedOut,
};

typedef NS_ENUM(NSInteger, RMBiometricAuthOutcome) {
    RMBiometricAuthOutcomeSuccess = 0,
    RMBiometricAuthOutcomeFailed,
    RMBiometricAuthOutcomeUserCancel,
    RMBiometricAuthOutcomeUserFallback,
    RMBiometricAuthOutcomeSystemCancel,
    RMBiometricAuthOutcomeLockedOut,
    RMBiometricAuthOutcomeNotEnrolled,
    RMBiometricAuthOutcomeUnavailable,
    RMBiometricAuthOutcomeApplicationCancel,
};

@protocol RMBiometricAuthenticating <NSObject>
- (RMBiometricAvailability)availability;
- (void)authenticateWithCompletion:(void (^)(RMBiometricAuthOutcome outcome))completion;
- (void)cancelAuthentication;
@end

/// A thin LocalAuthentication adapter. It never stores or receives biometric
/// data; macOS performs the fingerprint match.
@interface RMBiometricAuthenticator : NSObject <RMBiometricAuthenticating>
@end

NS_ASSUME_NONNULL_END
