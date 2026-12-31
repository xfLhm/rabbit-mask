#import "RMKeepAwake.h"
#import <IOKit/pwr_mgt/IOPMLib.h>

@implementation RMKeepAwake {
    IOPMAssertionID _systemAssertion;
    IOPMAssertionID _displayAssertion;
    IOPMAssertionID _activityAssertion;
    NSTimer *_timer;
    BOOL _active;
}

- (BOOL)isActive {
    return _active;
}

- (BOOL)start {
    if (_active) {
        return YES;
    }
    _systemAssertion = 0;
    _displayAssertion = 0;
    _activityAssertion = 0;

    IOReturn result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,
                                                   kIOPMAssertionLevelOn,
                                                   CFSTR("RabbitMask - Keep system awake"),
                                                   &_systemAssertion);
    if (result != kIOReturnSuccess) {
        _systemAssertion = 0;
        return NO;
    }
    result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep,
                                         kIOPMAssertionLevelOn,
                                         CFSTR("RabbitMask - Keep display awake"),
                                         &_displayAssertion);
    if (result != kIOReturnSuccess) {
        if (_systemAssertion) {
            IOPMAssertionRelease(_systemAssertion);
        }
        _systemAssertion = 0;
        _displayAssertion = 0;
        return NO;
    }

    _active = YES;
    [self declareUserActivity];
    _timer = [NSTimer timerWithTimeInterval:20.0
                                     target:self
                                   selector:@selector(declareUserActivity)
                                   userInfo:nil
                                    repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    return YES;
}

- (void)declareUserActivity {
    if (!_active) {
        return;
    }
    IOPMAssertionDeclareUserActivity(CFSTR("RabbitMask - User activity"),
                                     kIOPMUserActiveLocal,
                                     &_activityAssertion);
}

- (void)stop {
    if (_timer) {
        [_timer invalidate];
        _timer = nil;
    }
    if (_activityAssertion) {
        IOPMAssertionRelease(_activityAssertion);
        _activityAssertion = 0;
    }
    if (_displayAssertion) {
        IOPMAssertionRelease(_displayAssertion);
        _displayAssertion = 0;
    }
    if (_systemAssertion) {
        IOPMAssertionRelease(_systemAssertion);
        _systemAssertion = 0;
    }
    _active = NO;
}

- (void)dealloc {
    [self stop];
}

@end
