#import <Cocoa/Cocoa.h>
#import "RMCoverController.h"
#import "RMPinStore.h"
#import <unistd.h>
#import <stdlib.h>

@interface SmokeDelegate : NSObject <RMCoverControllerDelegate>
@property (nonatomic, strong) RMPinStore *pinStore;
@property (nonatomic, assign) BOOL unlocked;
@property (nonatomic, assign) NSInteger submissions;
@property (nonatomic, assign) NSInteger biometricRequests;
@end

@implementation SmokeDelegate

- (void)coverController:(RMCoverController *)controller didSubmitPIN:(NSString *)pin {
    self.submissions += 1;
    NSTimeInterval remaining = 0;
    RMVerifyResult result = [self.pinStore verifyPIN:pin remainingSeconds:&remaining];
    if (result == RMVerifyResultOK) {
        self.unlocked = YES;
        [controller endCovering];
    } else if (result == RMVerifyResultLocked || [self.pinStore remainingCooldown] > 0) {
        [controller showPINErrorWithCooldownUntil:self.pinStore.nextAllowedAt];
    } else {
        [controller showPINError];
    }
}

- (void)coverControllerDidRequestBiometricUnlock:(RMCoverController *)controller {
    (void)controller;
    self.biometricRequests += 1;
}

@end

static NSEvent *MakeDigitEvent(unichar digit) {
    NSString *characters = [NSString stringWithCharacters:&digit length:1];
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                             location:NSZeroPoint
                        modifierFlags:0
                            timestamp:0
                         windowNumber:0
                              context:nil
                           characters:characters
          charactersIgnoringModifiers:characters
                            isARepeat:NO
                              keyCode:0];
}

static NSEvent *MakeKeyEvent(NSEventType type, unsigned short keyCode, NSString *characters) {
    return [NSEvent keyEventWithType:type
                             location:NSZeroPoint
                        modifierFlags:0
                            timestamp:0
                         windowNumber:0
                              context:nil
                           characters:characters
          charactersIgnoringModifiers:characters
                            isARepeat:NO
                              keyCode:keyCode];
}

static void SendPIN(NSString *pin) {
    NSWindow *keyWindow = NSApp.keyWindow;
    if (!keyWindow) {
        fprintf(stderr, "没有 key window\n");
        return;
    }
    NSView *view = keyWindow.contentView;
    for (NSUInteger i = 0; i < pin.length; i++) {
        NSEvent *event = MakeDigitEvent([pin characterAtIndex:i]);
        [view keyDown:event];
    }
}

int main(void) {
    __block int exitCode = 1;
    __block BOOL started = NO;
    __block BOOL windowLevelCycleOK = NO;
    __block BOOL keyTriggerOK = NO;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];

        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:
                               [NSString stringWithFormat:@"rabbitmask-coversmoke-%d", getpid()]];
        NSString *configPath = [directory stringByAppendingPathComponent:@"config.json"];
        NSFileManager *fileManager = [NSFileManager defaultManager];
        [fileManager removeItemAtPath:directory error:NULL];

        RMPinStore *store = [[RMPinStore alloc] initWithConfigPath:configPath];
        if (![store savePIN:@"1234" error:NULL]) {
            fprintf(stderr, "无法写入临时 PIN\n");
            return 1;
        }
        RMCoverController *cover = [[RMCoverController alloc] init];
        SmokeDelegate *delegate = [[SmokeDelegate alloc] init];
        delegate.pinStore = store;
        cover.delegate = delegate;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSArray<NSScreen *> *screens = [NSScreen screens];
            started = [cover beginCovering];
            NSWindow *keyWindow = NSApp.keyWindow;
            printf("started=%d covering=%d screens=%lu windows=%lu keyLevel=%ld\n",
                   started,
                   cover.isCovering,
                   (unsigned long)screens.count,
                   (unsigned long)NSApp.windows.count,
                   keyWindow ? (long)keyWindow.level : -1L);

            NSMutableArray<NSWindow *> *coverWindows = [NSMutableArray array];
            for (NSWindow *window in NSApp.windows) {
                if (window.level == CGShieldingWindowLevel()) {
                    [coverWindows addObject:window];
                }
            }
            NSInteger loweredLevel = (NSInteger)(CGWindowLevelForKey(kCGScreenSaverWindowLevelKey) - 1);
            [cover setBiometricPromptActive:YES];
            BOOL lowered = coverWindows.count > 0;
            for (NSWindow *window in coverWindows) {
                lowered = lowered && window.level == loweredLevel;
            }
            [cover setBiometricPromptActive:NO];
            BOOL restored = coverWindows.count > 0;
            for (NSWindow *window in coverWindows) {
                restored = restored && window.level == CGShieldingWindowLevel();
            }
            windowLevelCycleOK = lowered && restored;
            printf("biometricLevelLowered=%d shieldRestored=%d windows=%lu\n",
                   lowered, restored, (unsigned long)coverWindows.count);

            NSView *view = coverWindows.firstObject.contentView;
            NSEvent *spaceDown = MakeKeyEvent(NSEventTypeKeyDown, 49, @" ");
            NSEvent *spaceUp = MakeKeyEvent(NSEventTypeKeyUp, 49, @" ");
            [view keyUp:spaceUp];
            BOOL pinOnlyIgnoredKey = delegate.biometricRequests == 0;
            [cover showBiometricReadyWithMessage:@""];
            [view keyDown:spaceDown];
            BOOL downDidNotTrigger = delegate.biometricRequests == 0;
            [view keyUp:spaceUp];
            BOOL keyUpTriggeredOnce = delegate.biometricRequests == 1;
            [cover showBiometricPrompt];
            [view keyUp:spaceUp];
            BOOL activeIgnoredKey = delegate.biometricRequests == 1;
            [cover showBiometricReadyWithMessage:@""];
            keyTriggerOK = pinOnlyIgnoredKey && downDidNotTrigger &&
                           keyUpTriggeredOnce && activeIgnoredKey;
            printf("keyTrigger=%d pinOnlyIgnored=%d downIgnored=%d keyUpCount=%ld activeIgnored=%d\n",
                   keyTriggerOK, pinOnlyIgnoredKey, downDidNotTrigger,
                   (long)delegate.biometricRequests, activeIgnoredKey);
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SendPIN(@"0000");
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            printf("after wrong: covering=%d unlocked=%d failedAttempts=%ld submissions=%ld\n",
                   cover.isCovering,
                   delegate.unlocked,
                   (long)store.failedAttempts,
                   (long)delegate.submissions);
            SendPIN(@"1234");
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            BOOL pass = started && !cover.isCovering && delegate.unlocked &&
                        store.failedAttempts == 0 && delegate.submissions == 2 &&
                        windowLevelCycleOK && keyTriggerOK;
            printf("after correct: covering=%d unlocked=%d failedAttempts=%ld submissions=%ld\n",
                   cover.isCovering,
                   delegate.unlocked,
                   (long)store.failedAttempts,
                   (long)delegate.submissions);
            printf("RESULT: %s\n", pass ? "PASS" : "FAIL");
            exitCode = pass ? 0 : 2;
            [fileManager removeItemAtPath:directory error:NULL];
            exit(exitCode);
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            fprintf(stderr, "安全超时，自动退出\n");
            [fileManager removeItemAtPath:directory error:NULL];
            exit(3);
        });

        [app run];
        [fileManager removeItemAtPath:directory error:NULL];
    }
    return exitCode;
}
