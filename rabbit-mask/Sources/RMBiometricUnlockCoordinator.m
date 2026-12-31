#import "RMBiometricUnlockCoordinator.h"

NSString * const RMBiometricUnlockEnabledDefaultsKey = @"RMTouchIDUnlockEnabled";

@interface RMBiometricUnlockCoordinator ()
@property (nonatomic, strong) id<RMBiometricAuthenticating> authenticator;
@property (nonatomic, assign) NSUInteger sessionGeneration;
@property (nonatomic, assign) BOOL sessionActive;
@end

@implementation RMBiometricUnlockCoordinator

- (instancetype)init {
    return [self initWithAuthenticator:[[RMBiometricAuthenticator alloc] init]];
}

- (instancetype)initWithAuthenticator:(id<RMBiometricAuthenticating>)authenticator {
    self = [super init];
    if (self) {
        _authenticator = authenticator;
        _enabled = YES;
    }
    return self;
}

- (RMBiometricAvailability)availability {
    return [self.authenticator availability];
}

- (RMBiometricStartResult)startResultForAvailability:(RMBiometricAvailability)availability {
    switch (availability) {
        case RMBiometricAvailabilityAvailable:
            return RMBiometricStartResultStarted;
        case RMBiometricAvailabilityNotEnrolled:
            return RMBiometricStartResultNotEnrolled;
        case RMBiometricAvailabilityLockedOut:
            return RMBiometricStartResultLockedOut;
        case RMBiometricAvailabilityUnavailable:
        default:
            return RMBiometricStartResultUnavailable;
    }
}

- (RMBiometricUnlockEvent)eventForOutcome:(RMBiometricAuthOutcome)outcome {
    switch (outcome) {
        case RMBiometricAuthOutcomeSuccess:
            return RMBiometricUnlockEventAuthenticated;
        case RMBiometricAuthOutcomeFailed:
            return RMBiometricUnlockEventFailed;
        case RMBiometricAuthOutcomeLockedOut:
            return RMBiometricUnlockEventLockedOut;
        case RMBiometricAuthOutcomeNotEnrolled:
        case RMBiometricAuthOutcomeUnavailable:
            return RMBiometricUnlockEventUnavailable;
        case RMBiometricAuthOutcomeUserCancel:
        case RMBiometricAuthOutcomeUserFallback:
        case RMBiometricAuthOutcomeSystemCancel:
        case RMBiometricAuthOutcomeApplicationCancel:
        default:
            return RMBiometricUnlockEventCancelled;
    }
}

- (RMBiometricStartResult)beginSession {
    [self endSession];
    if (!self.isEnabled) {
        return RMBiometricStartResultDisabled;
    }

    RMBiometricAvailability availability = [self.authenticator availability];
    if (availability != RMBiometricAvailabilityAvailable) {
        return [self startResultForAvailability:availability];
    }

    self.sessionActive = YES;
    NSUInteger generation = self.sessionGeneration;
    __weak typeof(self) weakSelf = self;
    [self.authenticator authenticateWithCompletion:^(RMBiometricAuthOutcome outcome) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RMBiometricUnlockCoordinator *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.sessionActive ||
                strongSelf.sessionGeneration != generation) {
                return;
            }
            strongSelf.sessionActive = NO;
            if (outcome == RMBiometricAuthOutcomeApplicationCancel) {
                return;
            }
            RMBiometricUnlockEvent event = [strongSelf eventForOutcome:outcome];
            if (strongSelf.eventHandler) {
                strongSelf.eventHandler(event);
            }
        });
    }];
    return RMBiometricStartResultStarted;
}

- (void)endSession {
    self.sessionGeneration += 1;
    self.sessionActive = NO;
    [self.authenticator cancelAuthentication];
}

@end
