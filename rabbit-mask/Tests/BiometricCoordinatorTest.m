#import <Foundation/Foundation.h>
#import "RMBiometricAuthenticator.h"
#import "RMBiometricUnlockCoordinator.h"

static int failures = 0;

static void check(BOOL condition, NSString *description) {
    if (!condition) {
        failures += 1;
        fprintf(stderr, "FAIL: %s\n", description.UTF8String);
    } else {
        printf("PASS: %s\n", description.UTF8String);
    }
}

@interface FakeAuthenticator : NSObject <RMBiometricAuthenticating>
@property (nonatomic, assign) RMBiometricAvailability availability;
@property (nonatomic, assign) NSInteger authenticateCalls;
@property (nonatomic, assign) NSInteger cancelCalls;
@property (nonatomic, copy, nullable) void (^completion)(RMBiometricAuthOutcome outcome);
@end

@implementation FakeAuthenticator

- (void)authenticateWithCompletion:(void (^)(RMBiometricAuthOutcome outcome))completion {
    self.authenticateCalls += 1;
    self.completion = completion;
}

- (void)cancelAuthentication {
    self.cancelCalls += 1;
}

@end

static void drainMainQueue(void) {
    for (int i = 0; i < 3; i++) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}

static RMBiometricUnlockCoordinator *makeCoordinator(FakeAuthenticator *fake,
                                                     NSMutableArray<NSNumber *> *events) {
    RMBiometricUnlockCoordinator *coordinator =
        [[RMBiometricUnlockCoordinator alloc] initWithAuthenticator:fake];
    coordinator.eventHandler = ^(RMBiometricUnlockEvent event) {
        [events addObject:@(event)];
    };
    return coordinator;
}

static void testStartedAndSuccess(void) {
    FakeAuthenticator *fake = [[FakeAuthenticator alloc] init];
    fake.availability = RMBiometricAvailabilityAvailable;
    NSMutableArray<NSNumber *> *events = [NSMutableArray array];
    RMBiometricUnlockCoordinator *coordinator = makeCoordinator(fake, events);

    check([coordinator beginSession] == RMBiometricStartResultStarted, @"可用时发起一次指纹会话");
    check(fake.authenticateCalls == 1, @"自动只调用一次系统认证");
    check(coordinator.isSessionActive, @"发起后会话标记为进行中");
    check(events.count == 0, @"系统尚未返回时不提前解锁");

    void (^completion)(RMBiometricAuthOutcome) = fake.completion;
    completion(RMBiometricAuthOutcomeSuccess);
    drainMainQueue();
    check(events.count == 1 && events.firstObject.integerValue == RMBiometricUnlockEventAuthenticated,
          @"指纹成功只上报一次解锁事件");
    check(!coordinator.isSessionActive, @"成功回调后会话结束");

    completion(RMBiometricAuthOutcomeSuccess);
    drainMainQueue();
    check(events.count == 1, @"重复的成功回调不会重复解锁");
    check(fake.authenticateCalls == 1, @"成功后不自动重复认证");
}

static void testFailureFallsBackWithoutRetry(void) {
    FakeAuthenticator *fake = [[FakeAuthenticator alloc] init];
    fake.availability = RMBiometricAvailabilityAvailable;
    NSMutableArray<NSNumber *> *events = [NSMutableArray array];
    RMBiometricUnlockCoordinator *coordinator = makeCoordinator(fake, events);

    [coordinator beginSession];
    fake.completion(RMBiometricAuthOutcomeFailed);
    drainMainQueue();
    check(events.count == 1 && events.firstObject.integerValue == RMBiometricUnlockEventFailed,
          @"指纹未通过时上报失败而不解锁");
    check(fake.authenticateCalls == 1, @"失败后不自动循环重试");
    check([coordinator beginSession] == RMBiometricStartResultStarted, @"下一次遮挡可重新发起认证");
    check(fake.authenticateCalls == 2, @"重新发起会话时才再次调用系统认证");
}

static void testOutcomeMapping(void) {
    struct {
        RMBiometricAuthOutcome outcome;
        NSInteger expectedEvent;
        BOOL expectsEvent;
        __unsafe_unretained NSString *description;
    } cases[] = {
        { RMBiometricAuthOutcomeUserCancel, RMBiometricUnlockEventCancelled, YES, @"用户取消映射为回到 PIN" },
        { RMBiometricAuthOutcomeUserFallback, RMBiometricUnlockEventCancelled, YES, @"选择使用 PIN 映射为取消指纹" },
        { RMBiometricAuthOutcomeSystemCancel, RMBiometricUnlockEventCancelled, YES, @"系统取消映射为回到 PIN" },
        { RMBiometricAuthOutcomeLockedOut, RMBiometricUnlockEventLockedOut, YES, @"系统锁定映射为锁定状态" },
        { RMBiometricAuthOutcomeNotEnrolled, RMBiometricUnlockEventUnavailable, YES, @"运行中失去指纹录入映射为不可用" },
        { RMBiometricAuthOutcomeUnavailable, RMBiometricUnlockEventUnavailable, YES, @"运行中硬件不可用映射为不可用" },
        { RMBiometricAuthOutcomeApplicationCancel, RMBiometricUnlockEventCancelled, YES, @"当前会话被外部取消也必须复位界面" },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        FakeAuthenticator *fake = [[FakeAuthenticator alloc] init];
        fake.availability = RMBiometricAvailabilityAvailable;
        NSMutableArray<NSNumber *> *events = [NSMutableArray array];
        RMBiometricUnlockCoordinator *coordinator = makeCoordinator(fake, events);
        [coordinator beginSession];
        fake.completion(cases[i].outcome);
        drainMainQueue();
        BOOL passed = cases[i].expectsEvent
            ? (events.count == 1 && events.firstObject.integerValue == cases[i].expectedEvent)
            : (events.count == 0);
        check(passed, cases[i].description);
    }
}

static void testUnavailableStarts(void) {
    FakeAuthenticator *fake = [[FakeAuthenticator alloc] init];
    fake.availability = RMBiometricAvailabilityNotEnrolled;
    NSMutableArray<NSNumber *> *events = [NSMutableArray array];
    RMBiometricUnlockCoordinator *coordinator = makeCoordinator(fake, events);
    check([coordinator beginSession] == RMBiometricStartResultNotEnrolled, @"未录入指纹时直接回退 PIN");
    check(fake.authenticateCalls == 0, @"未录入指纹时不调用系统认证");
    check(events.count == 0, @"未录入指纹时不上报解锁事件");

    fake.availability = RMBiometricAvailabilityLockedOut;
    check([coordinator beginSession] == RMBiometricStartResultLockedOut, @"系统锁定时直接回退 PIN");
    check(fake.authenticateCalls == 0, @"系统锁定时不调用系统认证");

    fake.availability = RMBiometricAvailabilityUnavailable;
    check([coordinator beginSession] == RMBiometricStartResultUnavailable, @"硬件不可用时直接回退 PIN");
    check(fake.authenticateCalls == 0, @"硬件不可用时不上报解锁事件");

    coordinator.enabled = NO;
    fake.availability = RMBiometricAvailabilityAvailable;
    check([coordinator beginSession] == RMBiometricStartResultDisabled, @"关闭偏好后不触发指纹");
    check(fake.authenticateCalls == 0, @"关闭偏好后不调用系统认证");
}

static void testStaleSessionIsIgnored(void) {
    FakeAuthenticator *fake = [[FakeAuthenticator alloc] init];
    fake.availability = RMBiometricAvailabilityAvailable;
    NSMutableArray<NSNumber *> *events = [NSMutableArray array];
    RMBiometricUnlockCoordinator *coordinator = makeCoordinator(fake, events);

    [coordinator beginSession];
    void (^firstCompletion)(RMBiometricAuthOutcome) = fake.completion;
    [coordinator endSession];
    check(!coordinator.isSessionActive, @"主动结束会话会清除进行中标记");
    [coordinator beginSession];
    fake.completion(RMBiometricAuthOutcomeFailed);
    drainMainQueue();
    firstCompletion(RMBiometricAuthOutcomeSuccess);
    drainMainQueue();
    check(events.count == 1 && events.firstObject.integerValue == RMBiometricUnlockEventFailed,
          @"PIN 解锁或重新遮挡后，旧的指纹成功回调不会生效");
    check(fake.cancelCalls >= 2, @"结束会话会取消并失效系统认证上下文");
}

int main(void) {
    @autoreleasepool {
        testStartedAndSuccess();
        testFailureFallsBackWithoutRetry();
        testOutcomeMapping();
        testUnavailableStarts();
        testStaleSessionIsIgnored();
        printf("failures=%d\n", failures);
    }
    return failures == 0 ? 0 : 1;
}
