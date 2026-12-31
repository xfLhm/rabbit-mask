#import "RMBiometricAuthenticator.h"
#import <LocalAuthentication/LocalAuthentication.h>

static RMBiometricAvailability RMOutcomeAvailabilityForError(NSError *error) {
    if (![error.domain isEqualToString:LAErrorDomain]) {
        return RMBiometricAvailabilityUnavailable;
    }
    switch (error.code) {
        case LAErrorBiometryNotEnrolled:
            return RMBiometricAvailabilityNotEnrolled;
        case LAErrorBiometryLockout:
            return RMBiometricAvailabilityLockedOut;
        case LAErrorBiometryNotAvailable:
        case LAErrorPasscodeNotSet:
        default:
            return RMBiometricAvailabilityUnavailable;
    }
}

static RMBiometricAuthOutcome RMOutcomeForError(NSError *error) {
    if (!error || ![error.domain isEqualToString:LAErrorDomain]) {
        return RMBiometricAuthOutcomeFailed;
    }
    switch (error.code) {
        case LAErrorAuthenticationFailed:
            return RMBiometricAuthOutcomeFailed;
        case LAErrorUserCancel:
            return RMBiometricAuthOutcomeUserCancel;
        case LAErrorUserFallback:
            return RMBiometricAuthOutcomeUserFallback;
        case LAErrorSystemCancel:
            return RMBiometricAuthOutcomeSystemCancel;
        case LAErrorBiometryLockout:
            return RMBiometricAuthOutcomeLockedOut;
        case LAErrorBiometryNotEnrolled:
            return RMBiometricAuthOutcomeNotEnrolled;
        case LAErrorBiometryNotAvailable:
        case LAErrorPasscodeNotSet:
        case LAErrorNotInteractive:
            return RMBiometricAuthOutcomeUnavailable;
        case LAErrorAppCancel:
        case LAErrorInvalidContext:
            return RMBiometricAuthOutcomeApplicationCancel;
        default:
            return RMBiometricAuthOutcomeFailed;
    }
}

@interface RMBiometricAuthenticator ()
@property (nonatomic, strong, nullable) LAContext *context;
@end

@implementation RMBiometricAuthenticator

- (RMBiometricAvailability)availability {
    LAContext *context = [[LAContext alloc] init];
    NSError *error = nil;
    BOOL canEvaluate = [context canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics
                                           error:&error];
    if (canEvaluate) {
        return RMBiometricAvailabilityAvailable;
    }
    return RMOutcomeAvailabilityForError(error);
}

- (void)authenticateWithCompletion:(void (^)(RMBiometricAuthOutcome outcome))completion {
    [self cancelAuthentication];

    LAContext *context = [[LAContext alloc] init];
    context.localizedReason = @"验证指纹以解锁兔子遮罩";
    context.localizedCancelTitle = @"取消";
    // With the biometrics-only policy this button cannot switch to the Mac
    // account password; it ends the request and returns to our PIN fallback.
    context.localizedFallbackTitle = @"使用 PIN";
    self.context = context;

    [context evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics
            localizedReason:context.localizedReason
                      reply:^(BOOL success, NSError *error) {
                          RMBiometricAuthOutcome outcome = success
                              ? RMBiometricAuthOutcomeSuccess
                              : RMOutcomeForError(error);
                          completion(outcome);
                      }];
}

- (void)cancelAuthentication {
    LAContext *context = self.context;
    self.context = nil;
    [context invalidate];
}

@end
