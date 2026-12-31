#import "RMAppDelegate.h"
#import "RMInputTrap.h"
#import "RMKeepAwake.h"
#import "RMCoverController.h"
#import "RMBiometricUnlockCoordinator.h"
#import "RMPinStore.h"
#import "RMSetupWindowController.h"
#import "RMUpdateController.h"
#import "RMDiagnosticLog.h"
#import <ApplicationServices/ApplicationServices.h>
#import <unistd.h>

static NSString * const RMCoverRequestNotification = @"local.rabbitmask.coverRequest";

@interface RMAppDelegate () <RMCoverControllerDelegate, RMUpdateControllerDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) NSMenuItem *updateStatusItem;
@property (nonatomic, strong) RMPinStore *pinStore;
@property (nonatomic, strong) RMCoverController *coverController;
@property (nonatomic, strong) RMSetupWindowController *setupWindowController;
@property (nonatomic, strong) RMInputTrap *inputTrap;
@property (nonatomic, strong) RMKeepAwake *keepAwake;
@property (nonatomic, strong) RMBiometricUnlockCoordinator *biometricCoordinator;
@property (nonatomic, strong) RMUpdateController *updateController;
@property (nonatomic, assign) BOOL covering;
@property (nonatomic, assign) BOOL biometricPromptActive;
@property (nonatomic, assign) BOOL launched;
@property (nonatomic, assign) BOOL pendingCoverRequest;
@property (nonatomic, assign) BOOL shouldExitForSingleInstance;
@property (nonatomic, assign) BOOL handoffLaunch;
@property (nonatomic, copy) NSString *pendingHandoffToken;
@property (nonatomic, strong, nullable) NSMutableArray<id> *systemTransitionObservers;
@end

@implementation RMAppDelegate

- (BOOL)hasAnotherRunningInstance {
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    if (bundleID.length == 0) {
        return NO;
    }
    for (NSRunningApplication *app in [NSWorkspace sharedWorkspace].runningApplications) {
        if (app.processIdentifier != getpid() && [app.bundleIdentifier isEqualToString:bundleID]) {
            return YES;
        }
    }
    return NO;
}

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.pendingHandoffToken = [RMUpdateController validatedHandoffTokenForCurrentProcess];
    self.handoffLaunch = self.pendingHandoffToken.length > 0;
    if (!self.handoffLaunch && [self hasAnotherRunningInstance]) {
        self.shouldExitForSingleInstance = YES;
        [[NSDistributedNotificationCenter defaultCenter]
            postNotificationName:RMCoverRequestNotification
                          object:nil
                        userInfo:nil
              deliverImmediately:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSApp terminate:nil];
        });
        return;
    }
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                       selector:@selector(distributedCoverRequest:)
                                                           name:RMCoverRequestNotification
                                                         object:nil];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    if (self.shouldExitForSingleInstance) {
        return;
    }

    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        RMBiometricUnlockEnabledDefaultsKey: @YES,
    }];
    self.pinStore = [[RMPinStore alloc] init];
    self.coverController = [[RMCoverController alloc] init];
    self.coverController.delegate = self;
    __weak typeof(self) weakSelf = self;
    self.coverController.inputModeDidChangeHandler = ^(RMCoverInputMode mode) {
        weakSelf.inputTrap.inputMode = mode;
    };
    self.biometricCoordinator = [[RMBiometricUnlockCoordinator alloc] init];
    self.biometricCoordinator.eventHandler = ^(RMBiometricUnlockEvent event) {
        [weakSelf handleBiometricUnlockEvent:event];
    };
    self.inputTrap = [[RMInputTrap alloc] init];
    self.inputTrap.keyEventHandler = ^(NSEvent *event) {
        [weakSelf.coverController handleInputEvent:event];
    };
    self.keepAwake = [[RMKeepAwake alloc] init];
    self.updateController = [[RMUpdateController alloc] init];
    self.updateController.delegate = self;
    [self setupMainMenu];
    [self setupStatusItem];
    self.launched = YES;
    RMDiagnosticLogStartWatchdog();
    RMDiagnosticLogEvent(@"RabbitMask launched version=%@ build=%ld pid=%d",
                         self.updateController.currentVersion,
                         (long)self.updateController.currentBuild,
                         getpid());
    [self installSystemTransitionObservers];

    if (self.handoffLaunch) {
        NSString *token = self.pendingHandoffToken;
        self.pendingHandoffToken = nil;
        [self.updateController startWithHandoffToken:token];
        return;
    }
    [self.updateController start];
    if (self.pendingCoverRequest) {
        self.pendingCoverRequest = NO;
    }
    [self handleOpenRequest];
}

- (void)installSystemTransitionObservers {
    if (self.systemTransitionObservers) {
        return;
    }
    NSMutableArray<id> *observers = [NSMutableArray array];
    NSNotificationCenter *workspaceCenter = [NSWorkspace sharedWorkspace].notificationCenter;
    NSNotificationCenter *applicationCenter = [NSNotificationCenter defaultCenter];
    __weak typeof(self) weakSelf = self;
    void (^willSleep)(NSNotification *) = ^(NSNotification *note) {
        (void)note;
        [weakSelf handleSystemWillSleep];
    };
    void (^screensWillSleep)(NSNotification *) = ^(NSNotification *note) {
        (void)note;
        [weakSelf interruptBiometricAttemptForSystemChangeWithReason:@"display-sleep"
                                                              message:@"验证已中断，请重新点击或按空格使用 Touch ID"];
    };
    void (^didWake)(NSNotification *) = ^(NSNotification *note) {
        (void)note;
        [weakSelf handleSystemDidWake];
    };
    void (^sessionResigned)(NSNotification *) = ^(NSNotification *note) {
        (void)note;
        [weakSelf interruptBiometricAttemptForSystemChangeWithReason:@"session-inactive"
                                                              message:@"验证已中断，请重新点击或按空格使用 Touch ID"];
    };
    [observers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceWillSleepNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:willSleep]];
    [observers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceScreensDidSleepNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:screensWillSleep]];
    [observers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceSessionDidResignActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:sessionResigned]];
    [observers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceDidWakeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:didWake]];
    [observers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceScreensDidWakeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:didWake]];
    [observers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceSessionDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:didWake]];
    [observers addObject:[applicationCenter
        addObserverForName:NSApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        [weakSelf.coverController recoverFocusAfterSystemTransition];
    }]];
    self.systemTransitionObservers = observers;
}

- (void)handleSystemWillSleep {
    if (!self.launched) {
        return;
    }
    RMDiagnosticLogSetSystemSleeping(YES);
    RMDiagnosticLogEvent(@"system/display will sleep covering=%d biometric=%d",
                         self.covering ? 1 : 0,
                         self.biometricPromptActive ? 1 : 0);
    [self interruptBiometricAttemptForSystemChangeWithReason:@"sleep"
                                                      message:@"验证已中断，请重新点击或按空格使用 Touch ID"];
}

- (void)handleSystemDidWake {
    RMDiagnosticLogSetSystemSleeping(NO);
    if (!self.launched) {
        return;
    }
    RMDiagnosticLogEvent(@"system/display did wake covering=%d biometric=%d",
                         self.covering ? 1 : 0,
                         self.biometricPromptActive ? 1 : 0);
    [self interruptBiometricAttemptForSystemChangeWithReason:@"wake"
                                                      message:@"验证已中断，请重新点击或按空格使用 Touch ID"];
    if (self.covering) {
        [self.inputTrap reassertEnabled];
    }
    [self.coverController recoverFocusAfterSystemTransition];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf.coverController recoverFocusAfterSystemTransition];
    });
}

- (void)interruptBiometricAttemptForSystemChangeWithReason:(NSString *)reason
                                                    message:(NSString *)message {
    if (!self.covering) {
        return;
    }
    BOOL hadAttempt = self.biometricPromptActive ||
        self.biometricCoordinator.isSessionActive ||
        self.coverController.inputMode == RMCoverInputModeBiometricActive;
    if (!hadAttempt) {
        return;
    }
    RMDiagnosticLogEvent(@"interrupting biometric attempt reason=%@", reason);
    [self.biometricCoordinator endSession];
    [self endBiometricUnlockPresentation];
    self.biometricCoordinator.enabled =
        [[NSUserDefaults standardUserDefaults] boolForKey:RMBiometricUnlockEnabledDefaultsKey];
    if (self.biometricCoordinator.enabled) {
        [self.coverController showBiometricReadyWithMessage:message];
    } else {
        [self showPINFallbackWithMessage:@"Touch ID 已关闭，请输入 4 位 PIN"];
    }
}

- (void)setupStatusItem {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.toolTip = @"兔子遮罩";
    NSImage *icon = [NSImage imageWithSystemSymbolName:@"hare.fill" accessibilityDescription:@"兔子遮罩"];
    if (icon) {
        icon.template = YES;
        self.statusItem.button.image = icon;
    } else {
        self.statusItem.button.title = @"兔";
    }

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"兔子遮罩"];
    NSMenuItem *coverItem = [[NSMenuItem alloc] initWithTitle:@"立即遮挡"
                                                       action:@selector(coverAction:)
                                                keyEquivalent:@""];
    coverItem.target = self;
    [menu addItem:coverItem];

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"设置…"
                                                         action:@selector(settingsAction:)
                                                  keyEquivalent:@""];
    settingsItem.target = self;
    [menu addItem:settingsItem];

    self.updateStatusItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    self.updateStatusItem.enabled = NO;
    self.updateStatusItem.toolTip = @"自动更新只接受本机更新目录中、由同一固定证书签名的应用";
    [menu addItem:self.updateStatusItem];
    [self refreshUpdateStatus];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出"
                                                     action:@selector(quitAction:)
                                              keyEquivalent:@""];
    quitItem.target = self;
    [menu addItem:quitItem];
    self.statusItem.menu = menu;
}

- (void)refreshUpdateStatus {
    if (!self.updateStatusItem) {
        return;
    }
    NSString *text = self.updateController.statusText;
    self.updateStatusItem.title = text.length > 0
        ? text
        : [NSString stringWithFormat:@"版本 %@", self.updateController.currentVersion];
}

- (void)setupMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"主菜单"];
    NSMenuItem *appMenuItem = [[NSMenuItem alloc] initWithTitle:@"兔子遮罩" action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"兔子遮罩"];

    NSMenuItem *coverItem = [[NSMenuItem alloc] initWithTitle:@"立即遮挡"
                                                       action:@selector(coverAction:)
                                                keyEquivalent:@""];
    coverItem.target = self;
    [appMenu addItem:coverItem];

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"设置…"
                                                         action:@selector(settingsAction:)
                                                  keyEquivalent:@""];
    settingsItem.target = self;
    [appMenu addItem:settingsItem];
    [appMenu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出兔子遮罩"
                                                     action:@selector(quitAction:)
                                              keyEquivalent:@""];
    quitItem.target = self;
    [appMenu addItem:quitItem];

    appMenuItem.submenu = appMenu;
    [mainMenu addItem:appMenuItem];
    [NSApp setMainMenu:mainMenu];
}

- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
    (void)sender;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"兔子遮罩"];

    NSMenuItem *coverItem = [[NSMenuItem alloc] initWithTitle:@"立即遮挡"
                                                       action:@selector(coverAction:)
                                                keyEquivalent:@""];
    coverItem.target = self;
    [menu addItem:coverItem];

    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"设置…"
                                                         action:@selector(settingsAction:)
                                                  keyEquivalent:@""];
    settingsItem.target = self;
    [menu addItem:settingsItem];
    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出兔子遮罩"
                                                     action:@selector(quitAction:)
                                              keyEquivalent:@""];
    quitItem.target = self;
    [menu addItem:quitItem];
    return menu;
}

- (void)showSetupWindowWithMessage:(NSString *)message isError:(BOOL)isError {
    if (!self.setupWindowController) {
        self.setupWindowController = [[RMSetupWindowController alloc] initWithPinStore:self.pinStore];
    }
    [self.setupWindowController showWindowWithMessage:message isError:isError];
}

- (void)handleOpenRequest {
    if (self.updateController.transitionActive) {
        self.pendingCoverRequest = YES;
        return;
    }
    if (self.covering || self.coverController.isCovering) {
        [self.coverController reassertCover];
        return;
    }
    if (!self.pinStore.hasPIN) {
        [self showSetupWindowWithMessage:@"请先设置 4 位数字 PIN；遮挡前还需要在“系统设置 → 隐私与安全性 → 辅助功能”中允许“兔子遮罩”。授权后请退出并重新打开本应用。"
                                 isError:NO];
        return;
    }
    if (!AXIsProcessTrusted()) {
        [self showSetupWindowWithMessage:@"遮挡前需要允许“兔子遮罩”使用辅助功能。如果开关已经打开，请从左上角“兔子遮罩”菜单退出，再重新打开本应用。"
                                 isError:YES];
        return;
    }
    [self beginCovering];
}

- (BOOL)beginCovering {
    if (self.updateController.transitionActive) {
        self.pendingCoverRequest = YES;
        return NO;
    }
    if (self.covering) {
        [self.coverController reassertCover];
        return YES;
    }
    if (!self.pinStore.hasPIN || !AXIsProcessTrusted()) {
        [self handleOpenRequest];
        return NO;
    }
    if (self.setupWindowController.window.isVisible) {
        [self.setupWindowController close];
    }
    if (![self.keepAwake start]) {
        [self showSetupWindowWithMessage:@"无法保持系统唤醒，未进入遮挡。" isError:YES];
        return NO;
    }
    if (![self.inputTrap start]) {
        [self.keepAwake stop];
        [self showSetupWindowWithMessage:@"无法拦截输入，未进入遮挡。请在“系统设置 → 隐私与安全性 → 辅助功能”中允许“兔子遮罩”；若已开启，请退出并重新打开本应用。"
                                 isError:YES];
        return NO;
    }
    if (![self.coverController beginCovering]) {
        [self.inputTrap stop];
        [self.keepAwake stop];
        [self showSetupWindowWithMessage:@"无法创建遮罩窗口，未进入遮挡。" isError:YES];
        return NO;
    }
    self.covering = YES;
    RMDiagnosticLogEvent(@"covering started");
    [self prepareBiometricUnlock];
    return YES;
}

- (void)stopCovering {
    if (!self.covering) {
        return;
    }
    self.covering = NO;
    RMDiagnosticLogEvent(@"covering ended");
    [self.biometricCoordinator endSession];
    self.biometricPromptActive = NO;
    [self.inputTrap stop];
    [self.coverController endCovering];
    [self.keepAwake stop];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RMAppDelegate *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.launched) {
            return;
        }
        [strongSelf.updateController reevaluateNow];
    });
}

- (void)prepareBiometricUnlock {
    if (!self.covering) {
        return;
    }
    self.biometricCoordinator.enabled =
        [[NSUserDefaults standardUserDefaults] boolForKey:RMBiometricUnlockEnabledDefaultsKey];
    if (!self.biometricCoordinator.enabled) {
        return;
    }
    RMBiometricAvailability availability = [self.biometricCoordinator availability];
    if (availability == RMBiometricAvailabilityAvailable) {
        [self.coverController showBiometricReadyPrompt];
    } else {
        [self showPINFallbackWithMessage:[self messageForBiometricAvailability:availability]];
    }
}

- (NSString *)messageForBiometricAvailability:(RMBiometricAvailability)availability {
    switch (availability) {
        case RMBiometricAvailabilityNotEnrolled:
            return @"尚未录入指纹，请输入 PIN";
        case RMBiometricAvailabilityLockedOut:
            return @"Touch ID 已暂时锁定，请输入 PIN";
        case RMBiometricAvailabilityUnavailable:
        default:
            return @"Touch ID 不可用，请输入 PIN";
    }
}

- (NSString *)messageForBiometricStartResult:(RMBiometricStartResult)result {
    switch (result) {
        case RMBiometricStartResultNotEnrolled:
            return @"尚未录入指纹，请输入 PIN";
        case RMBiometricStartResultLockedOut:
            return @"Touch ID 已暂时锁定，请输入 PIN";
        case RMBiometricStartResultDisabled:
            return @"Touch ID 已关闭，请输入 PIN";
        case RMBiometricStartResultUnavailable:
        default:
            return @"Touch ID 不可用，请输入 PIN";
    }
}

- (void)coverControllerDidRequestBiometricUnlock:(RMCoverController *)controller {
    if (!self.covering || self.biometricPromptActive) {
        return;
    }
    self.biometricCoordinator.enabled =
        [[NSUserDefaults standardUserDefaults] boolForKey:RMBiometricUnlockEnabledDefaultsKey];
    if (!self.biometricCoordinator.enabled) {
        [self showPINFallbackWithMessage:@"Touch ID 已关闭，请输入 PIN"];
        return;
    }
    RMBiometricAvailability availability = [self.biometricCoordinator availability];
    if (availability != RMBiometricAvailabilityAvailable) {
        [self showPINFallbackWithMessage:[self messageForBiometricAvailability:availability]];
        return;
    }

    [self beginBiometricUnlockPresentation];
    [controller showBiometricPrompt];
    RMBiometricStartResult result = [self.biometricCoordinator beginSession];
    if (result != RMBiometricStartResultStarted) {
        [self endBiometricUnlockPresentation];
        [self showPINFallbackWithMessage:[self messageForBiometricStartResult:result]];
    }
}

- (void)beginBiometricUnlockPresentation {
    if (self.biometricPromptActive) {
        return;
    }
    self.biometricPromptActive = YES;
    [self.coverController setBiometricPromptActive:YES];
}

- (void)endBiometricUnlockPresentation {
    if (!self.biometricPromptActive) {
        return;
    }
    self.biometricPromptActive = NO;
    [self.coverController setBiometricPromptActive:NO];
}

- (void)showPINFallbackWithMessage:(NSString *)message {
    [self endBiometricUnlockPresentation];
    [self.coverController showPINFallbackWithMessage:message];
    [self.coverController reassertCover];
}

- (void)finishBiometricAttemptWithRetryMessage:(NSString *)retryMessage
                                fallbackMessage:(NSString *)fallbackMessage {
    [self.biometricCoordinator endSession];
    [self endBiometricUnlockPresentation];
    self.biometricCoordinator.enabled =
        [[NSUserDefaults standardUserDefaults] boolForKey:RMBiometricUnlockEnabledDefaultsKey];
    if (self.biometricCoordinator.enabled &&
        [self.biometricCoordinator availability] == RMBiometricAvailabilityAvailable) {
        [self.coverController showBiometricReadyWithMessage:retryMessage];
        [self.coverController reassertCover];
    } else {
        [self showPINFallbackWithMessage:fallbackMessage];
    }
}

- (void)handleBiometricUnlockEvent:(RMBiometricUnlockEvent)event {
    if (!self.covering) {
        return;
    }
    switch (event) {
        case RMBiometricUnlockEventAuthenticated:
            [self.pinStore noteSuccessfulUnlock];
            [self stopCovering];
            break;
        case RMBiometricUnlockEventCancelled:
            [self finishBiometricAttemptWithRetryMessage:@"已取消 Touch ID，按空格重试，或输入 PIN"
                                          fallbackMessage:@"Touch ID 当前不可用，请输入 PIN"];
            break;
        case RMBiometricUnlockEventFailed:
            [self finishBiometricAttemptWithRetryMessage:@"Touch ID 未通过，按空格重试，或输入 PIN"
                                          fallbackMessage:@"Touch ID 当前不可用，请输入 PIN"];
            break;
        case RMBiometricUnlockEventLockedOut:
            [self finishBiometricAttemptWithRetryMessage:@"Touch ID 已暂时锁定，按空格重试，或输入 PIN"
                                          fallbackMessage:@"Touch ID 已暂时锁定，请输入 PIN"];
            break;
        case RMBiometricUnlockEventUnavailable:
        default:
            [self finishBiometricAttemptWithRetryMessage:@"Touch ID 暂不可用，按空格重试，或输入 PIN"
                                          fallbackMessage:@"Touch ID 暂不可用，请输入 PIN"];
            break;
    }
}

- (void)coverControllerDidRequestPINEntry:(RMCoverController *)controller {
    (void)controller;
    if (!self.covering) {
        return;
    }
    [self.biometricCoordinator endSession];
    [self endBiometricUnlockPresentation];
    [self.coverController showPINFallbackWithMessage:@"已取消 Touch ID，请输入 4 位 PIN"];
    [self.coverController reassertCover];
}

- (void)coverController:(RMCoverController *)controller didSubmitPIN:(NSString *)pin {
    if (!self.covering) {
        return;
    }
    // The user chose the PIN path. Dismiss any outstanding biometric prompt
    // and ignore its late callback before validating the digits.
    [self.biometricCoordinator endSession];
    [self endBiometricUnlockPresentation];
    NSTimeInterval remaining = 0;
    RMVerifyResult result = [self.pinStore verifyPIN:pin remainingSeconds:&remaining];
    RMDiagnosticLogEvent(@"PIN verification result=%ld",
                         (long)result);
    if (result == RMVerifyResultOK) {
        [self stopCovering];
        return;
    }
    // A wrong PIN never removes the Touch ID option or forces another round
    // of PIN entry. Re-evaluate availability and show the ready prompt again.
    [self prepareBiometricUnlock];
    if (result == RMVerifyResultLocked || [self.pinStore remainingCooldown] > 0) {
        [controller showPINErrorWithCooldownUntil:self.pinStore.nextAllowedAt];
    } else {
        [controller showPINError];
    }
}

- (void)coverAction:(id)sender {
    (void)sender;
    if (!self.launched) {
        return;
    }
    [self handleOpenRequest];
}

- (void)settingsAction:(id)sender {
    (void)sender;
    if (self.covering || self.updateController.transitionActive) {
        return;
    }
    [self showSetupWindowWithMessage:@"" isError:NO];
}

- (void)quitAction:(id)sender {
    (void)sender;
    if (self.covering || self.updateController.transitionActive) {
        return;
    }
    [NSApp terminate:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender;
    (void)flag;
    if (self.updateController.transitionActive) {
        self.pendingCoverRequest = YES;
        return NO;
    }
    if (self.covering) {
        [self.coverController reassertCover];
        return NO;
    }
    if (self.launched) {
        [self handleOpenRequest];
    }
    return NO;
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    (void)application;
    for (NSURL *url in urls) {
        BOOL schemeMatches = [[url.scheme lowercaseString] isEqualToString:@"rabbitmask"];
        BOOL hostMatches = [[url.host lowercaseString] isEqualToString:@"cover"];
        BOOL pathMatches = [[url.path lowercaseString] isEqualToString:@"/cover"];
        if (!schemeMatches || (!hostMatches && !pathMatches)) {
            continue;
        }
        self.pendingCoverRequest = YES;
        if (self.launched) {
            self.pendingCoverRequest = NO;
            [self handleOpenRequest];
        }
    }
}

- (void)distributedCoverRequest:(NSNotification *)notification {
    (void)notification;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.covering) {
            [self.coverController reassertCover];
        } else if (self.launched) {
            [self handleOpenRequest];
        }
    });
}

#pragma mark - RMUpdateControllerDelegate

- (BOOL)updateControllerCanApplyUpdate:(RMUpdateController *)controller {
    (void)controller;
    if (!self.launched || self.covering || self.coverController.isCovering ||
        self.biometricPromptActive || self.inputTrap.running || self.keepAwake.isActive) {
        return NO;
    }
    if (self.setupWindowController.window.isVisible || NSApp.modalWindow != nil) {
        return NO;
    }
    return !self.updateController.transitionActive;
}

- (void)updateControllerWillBeginUpdateTransition:(RMUpdateController *)controller {
    (void)controller;
    [self refreshUpdateStatus];
}

- (void)updateController:(RMUpdateController *)controller didEndUpdateAttemptWithError:(NSError *)error {
    (void)controller;
    (void)error;
    [self refreshUpdateStatus];
    if (self.pendingCoverRequest && self.launched) {
        self.pendingCoverRequest = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleOpenRequest];
        });
    }
}

- (void)updateControllerDidHandOffToNewVersion:(RMUpdateController *)controller {
    (void)controller;
    [self refreshUpdateStatus];
    if (self.pendingCoverRequest) {
        self.pendingCoverRequest = NO;
        [[NSDistributedNotificationCenter defaultCenter]
            postNotificationName:RMCoverRequestNotification
                          object:nil
                        userInfo:nil
              deliverImmediately:YES];
    }
    [NSApp terminate:nil];
}

- (void)updateControllerDidCompleteHandoffLaunch:(RMUpdateController *)controller {
    (void)controller;
    [self refreshUpdateStatus];
    if (self.pendingCoverRequest && self.launched) {
        self.pendingCoverRequest = NO;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self handleOpenRequest];
        });
    }
}

- (void)updateControllerDidChangeStatus:(RMUpdateController *)controller {
    (void)controller;
    [self refreshUpdateStatus];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.updateController stop];
    if (self.covering) {
        [self stopCovering];
    }
    for (id observer in self.systemTransitionObservers) {
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:observer];
    }
    [self.systemTransitionObservers removeAllObjects];
    self.systemTransitionObservers = nil;
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    RMDiagnosticLogEvent(@"application terminating");
    RMDiagnosticLogStopWatchdog();
}

- (void)dealloc {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

@end
