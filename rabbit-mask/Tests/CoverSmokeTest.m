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
@property (nonatomic, assign) NSInteger pinFallbackRequests;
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

- (void)coverControllerDidRequestPINEntry:(RMCoverController *)controller {
    (void)controller;
    self.pinFallbackRequests += 1;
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

static void SendPINThroughCover(RMCoverController *cover, NSString *pin) {
    for (NSUInteger i = 0; i < pin.length; i++) {
        NSEvent *event = MakeDigitEvent([pin characterAtIndex:i]);
        [cover handleInputEvent:event];
    }
}

static NSButton *FindButtonByAccessibilityLabel(NSView *view, NSString *label) {
    if ([view isKindOfClass:[NSButton class]] &&
        [view.accessibilityLabel isEqualToString:label]) {
        return (NSButton *)view;
    }
    for (NSView *subview in view.subviews) {
        NSButton *button = FindButtonByAccessibilityLabel(subview, label);
        if (button) {
            return button;
        }
    }
    return nil;
}

static NSTextField *FindLabelContainingText(NSView *view, NSString *text) {
    if ([view isKindOfClass:[NSTextField class]] &&
        [(NSTextField *)view stringValue] &&
        [[(NSTextField *)view stringValue] containsString:text]) {
        return (NSTextField *)view;
    }
    for (NSView *subview in view.subviews) {
        NSTextField *label = FindLabelContainingText(subview, text);
        if (label) {
            return label;
        }
    }
    return nil;
}

static BOOL CardHasVisibleFittedLabel(NSView *card, NSString *text) {
    if (!card) {
        return NO;
    }
    NSTextField *label = FindLabelContainingText(card, text);
    if (!label || label.hidden || label.alphaValue <= 0.0) {
        return NO;
    }
    NSRect labelRect = [label convertRect:label.bounds toView:card];
    NSRect allowed = NSInsetRect(card.bounds, -0.5, -0.5);
    if (!NSContainsRect(allowed, labelRect)) {
        return NO;
    }
    NSSize intrinsic = label.intrinsicContentSize;
    return labelRect.size.width + 0.5 >= intrinsic.width &&
           labelRect.size.height + 0.5 >= intrinsic.height;
}

static BOOL ButtonCoversCard(NSButton *button) {
    NSView *card = button.superview;
    if (!card) {
        return NO;
    }
    return NSWidth(button.frame) + 0.5 >= NSWidth(card.bounds) &&
           NSHeight(button.frame) + 0.5 >= NSHeight(card.bounds);
}

static BOOL ButtonIsHitAtCardCenter(NSButton *button, NSView *rootView) {
    NSView *card = button.superview;
    if (!card) {
        return NO;
    }
    NSPoint center = NSMakePoint(NSMidX(card.bounds), NSMidY(card.bounds));
    NSView *hit = [rootView hitTest:[card convertPoint:center toView:rootView]];
    return hit == button || [hit isDescendantOf:button];
}

int main(void) {
    __block int exitCode = 1;
    __block BOOL started = NO;
    __block BOOL windowLevelCycleOK = NO;
    __block BOOL keyTriggerOK = NO;
    __block BOOL clickBiometricOK = NO;
    __block BOOL clickPINOK = NO;
    __block BOOL firstMouseOK = NO;
    __block BOOL focusStolen = NO;
    __block BOOL pinEnteredWithoutFocus = NO;
    __block BOOL focusRecovered = NO;
    __block BOOL initialPINModeOK = NO;
    __block BOOL readyModeOK = NO;
    __block BOOL activeModeOK = NO;
    __block BOOL readyModeRestoredOK = NO;
    __block BOOL readyLabelFits = NO;
    __block BOOL activeLabelFits = NO;
    __block BOOL hitAreaCoversCard = NO;
    __block BOOL hitTestReachesButton = NO;
    __block RMCoverInputMode lastInputMode = RMCoverInputModeBlocked;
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
        cover.inputModeDidChangeHandler = ^(RMCoverInputMode mode) {
            lastInputMode = mode;
        };

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSArray<NSScreen *> *screens = [NSScreen screens];
            started = [cover beginCovering];
            initialPINModeOK = lastInputMode == RMCoverInputModePINOnly;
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
            NSButton *biometricButton = FindButtonByAccessibilityLabel(view, @"使用 Touch ID 解锁");
            NSEvent *spaceDown = MakeKeyEvent(NSEventTypeKeyDown, 49, @" ");
            NSEvent *spaceUp = MakeKeyEvent(NSEventTypeKeyUp, 49, @" ");
            [view keyUp:spaceUp];
            BOOL pinOnlyIgnoredKey = delegate.biometricRequests == 0;
            [cover showBiometricReadyWithMessage:@""];
            [view layoutSubtreeIfNeeded];
            readyModeOK = lastInputMode == RMCoverInputModeBiometricReady;
            readyLabelFits = CardHasVisibleFittedLabel(
                biometricButton.superview, @"点这里，或按空格键使用 Touch ID");
            [view keyDown:spaceDown];
            BOOL downDidNotTrigger = delegate.biometricRequests == 0;
            [view keyUp:spaceUp];
            BOOL keyUpTriggeredOnce = delegate.biometricRequests == 1;
            [cover showBiometricPrompt];
            [view layoutSubtreeIfNeeded];
            activeModeOK = lastInputMode == RMCoverInputModeBiometricActive;
            activeLabelFits = CardHasVisibleFittedLabel(
                biometricButton.superview, @"请按系统提示验证指纹");
            [view keyUp:spaceUp];
            BOOL activeIgnoredKey = delegate.biometricRequests == 1;
            [cover showBiometricReadyWithMessage:@""];
            [view layoutSubtreeIfNeeded];
            readyModeRestoredOK = lastInputMode == RMCoverInputModeBiometricReady;
            hitAreaCoversCard = ButtonCoversCard(biometricButton);
            hitTestReachesButton = ButtonIsHitAtCardCenter(biometricButton, view);
            keyTriggerOK = pinOnlyIgnoredKey && downDidNotTrigger &&
                           keyUpTriggeredOnce && activeIgnoredKey;
            printf("keyTrigger=%d pinOnlyIgnored=%d downIgnored=%d keyUpCount=%ld activeIgnored=%d\n",
                   keyTriggerOK, pinOnlyIgnoredKey, downDidNotTrigger,
                   (long)delegate.biometricRequests, activeIgnoredKey);

            NSButton *pinButton = FindButtonByAccessibilityLabel(view, @"改用 4 位 PIN 解锁");
            firstMouseOK = biometricButton != nil &&
                           [biometricButton acceptsFirstMouse:nil];
            [pinButton performClick:nil];
            clickPINOK = pinButton != nil && delegate.pinFallbackRequests == 1;
            [view.window makeFirstResponder:view];
            [cover showBiometricReadyWithMessage:@""];
            [biometricButton performClick:nil];
            clickBiometricOK = biometricButton != nil && delegate.biometricRequests == 2;
            printf("clickBiometric=%d clickPIN=%d firstMouse=%d pinFallbackCount=%ld\n",
                   clickBiometricOK, clickPINOK, firstMouseOK,
                   (long)delegate.pinFallbackRequests);
            printf("inputModes initialPIN=%d ready=%d active=%d restored=%d\n",
                   initialPINModeOK, readyModeOK, activeModeOK, readyModeRestoredOK);
            printf("layout readyLabel=%d activeLabel=%d hitArea=%d hitTest=%d\n",
                   readyLabelFits, activeLabelFits, hitAreaCoversCard,
                   hitTestReachesButton);
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSWindow *dummyWindow = [[NSWindow alloc]
                initWithContentRect:NSMakeRect(0.0, 0.0, 120.0, 80.0)
                          styleMask:NSWindowStyleMaskTitled
                            backing:NSBackingStoreBuffered
                              defer:NO];
            dummyWindow.title = @"焦点丢失测试";
            dummyWindow.releasedWhenClosed = NO;
            [dummyWindow makeKeyAndOrderFront:nil];
            focusStolen = NSApp.keyWindow == dummyWindow;
            SendPINThroughCover(cover, @"0000");
            pinEnteredWithoutFocus = delegate.submissions == 1 &&
                                     store.failedAttempts == 1;
            [dummyWindow orderOut:nil];
            [cover recoverFocusAfterSystemTransition];
            focusRecovered = NSApp.keyWindow != nil &&
                             NSApp.keyWindow.level == CGShieldingWindowLevel();
            printf("focusStolen=%d pinWithoutFocus=%d focusRecovered=%d\n",
                   focusStolen, pinEnteredWithoutFocus, focusRecovered);
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            printf("after wrong: covering=%d unlocked=%d failedAttempts=%ld submissions=%ld\n",
                   cover.isCovering,
                   delegate.unlocked,
                   (long)store.failedAttempts,
                   (long)delegate.submissions);
            SendPINThroughCover(cover, @"1234");
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            BOOL pass = started && !cover.isCovering && delegate.unlocked &&
                        store.failedAttempts == 0 && delegate.submissions == 2 &&
                        windowLevelCycleOK && keyTriggerOK &&
                        clickBiometricOK && clickPINOK && firstMouseOK &&
                        focusStolen && pinEnteredWithoutFocus && focusRecovered &&
                        initialPINModeOK && readyModeOK && activeModeOK &&
                        readyModeRestoredOK && readyLabelFits && activeLabelFits &&
                        hitAreaCoversCard && hitTestReachesButton;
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
