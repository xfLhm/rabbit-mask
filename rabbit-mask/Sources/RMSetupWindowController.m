#import "RMSetupWindowController.h"
#import "RMBiometricAuthenticator.h"
#import "RMBiometricUnlockCoordinator.h"
#import <ApplicationServices/ApplicationServices.h>
#import <math.h>

@interface RMSetupWindowController () <NSWindowDelegate, NSTextFieldDelegate>
@property (nonatomic, strong) RMPinStore *pinStore;
@property (nonatomic, strong) NSTextField *permissionStatusLabel;
@property (nonatomic, strong) NSButton *permissionButton;
@property (nonatomic, strong) NSButton *touchIDCheckbox;
@property (nonatomic, strong) NSTextField *touchIDStatusLabel;
@property (nonatomic, strong) RMBiometricAuthenticator *biometricAuthenticator;
@property (nonatomic, strong) NSTextField *oldPINLabel;
@property (nonatomic, strong) NSSecureTextField *oldPINField;
@property (nonatomic, strong) NSTextField *updatedPINLabel;
@property (nonatomic, strong) NSSecureTextField *updatedPINField;
@property (nonatomic, strong) NSTextField *confirmPINLabel;
@property (nonatomic, strong) NSSecureTextField *confirmPINField;
@property (nonatomic, strong) NSButton *saveButton;
@property (nonatomic, strong) NSTextField *messageLabel;
@property (nonatomic, strong) NSTimer *permissionTimer;
@end

@implementation RMSetupWindowController

- (instancetype)initWithPinStore:(RMPinStore *)pinStore {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 0.0, 520.0, 700.0)
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"兔子遮罩 设置";
    window.releasedWhenClosed = NO;
    window.delegate = self;
    [window center];

    self = [super initWithWindow:window];
    if (self) {
        _pinStore = pinStore;
        _biometricAuthenticator = [[RMBiometricAuthenticator alloc] init];
        [self buildContent];
        [self refreshState];
    }
    return self;
}

- (NSSecureTextField *)makePINFieldWithPlaceholder:(NSString *)placeholder {
    NSSecureTextField *field = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.placeholderString = placeholder;
    field.delegate = self;
    field.alignment = NSTextAlignmentCenter;
    field.font = [NSFont monospacedDigitSystemFontOfSize:18.0 weight:NSFontWeightRegular];
    [field.widthAnchor constraintEqualToConstant:240.0].active = YES;
    return field;
}

- (NSTextField *)makeFieldLabel:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    label.textColor = NSColor.labelColor;
    label.alignment = NSTextAlignmentCenter;
    return label;
}

- (void)buildContent {
    NSView *content = self.window.contentView;

    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 10.0;
    stack.detachesHiddenViews = YES;

    NSTextField *titleLabel = [NSTextField labelWithString:@"兔子遮罩"];
    titleLabel.font = [NSFont systemFontOfSize:28.0 weight:NSFontWeightBold];
    titleLabel.alignment = NSTextAlignmentCenter;

    NSTextField *subtitleLabel = [NSTextField labelWithString:@"遮挡屏幕，后台任务继续运行"];
    subtitleLabel.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightRegular];
    subtitleLabel.textColor = NSColor.secondaryLabelColor;
    subtitleLabel.alignment = NSTextAlignmentCenter;

    self.permissionStatusLabel = [NSTextField labelWithString:@"辅助功能权限：检查中…"];
    self.permissionStatusLabel.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    self.permissionStatusLabel.alignment = NSTextAlignmentCenter;

    self.permissionButton = [NSButton buttonWithTitle:@"请求辅助功能权限"
                                               target:self
                                               action:@selector(openPermissionSettings:)];
    self.permissionButton.bezelStyle = NSBezelStyleRounded;

    NSTextField *permissionHint = [NSTextField wrappingLabelWithString:
        @"打开辅助功能开关后，如仍显示未授权，请从左上角“兔子遮罩”菜单退出，再重新打开本应用。"];
    permissionHint.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    permissionHint.textColor = NSColor.secondaryLabelColor;
    permissionHint.alignment = NSTextAlignmentCenter;

    self.touchIDCheckbox = [NSButton checkboxWithTitle:@"允许用 Touch ID 解锁（点击或按空格开始）"
                                               target:self
                                               action:@selector(touchIDPreferenceChanged:)];
    self.touchIDCheckbox.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];

    self.touchIDStatusLabel = [NSTextField wrappingLabelWithString:@"Touch ID：检查中…"];
    self.touchIDStatusLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    self.touchIDStatusLabel.textColor = NSColor.secondaryLabelColor;
    self.touchIDStatusLabel.alignment = NSTextAlignmentCenter;

    self.oldPINLabel = [self makeFieldLabel:@"当前 PIN"];
    self.oldPINField = [self makePINFieldWithPlaceholder:@"输入当前 4 位 PIN"];
    self.updatedPINLabel = [self makeFieldLabel:@"设置 4 位数字 PIN"];
    self.updatedPINField = [self makePINFieldWithPlaceholder:@"4 位数字"];
    self.confirmPINLabel = [self makeFieldLabel:@"再次输入 PIN"];
    self.confirmPINField = [self makePINFieldWithPlaceholder:@"再次输入 4 位数字"];

    self.saveButton = [NSButton buttonWithTitle:@"保存 PIN"
                                         target:self
                                         action:@selector(savePIN:)];
    self.saveButton.bezelStyle = NSBezelStyleRounded;

    NSTextField *shortcutNote = [NSTextField wrappingLabelWithString:
        @"不占用快捷键：用聚焦搜索（⌘空格）打开“兔子遮罩”，或在左上角“兔子遮罩”菜单里点“立即遮挡”触发。"];
    shortcutNote.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    shortcutNote.textColor = NSColor.secondaryLabelColor;
    shortcutNote.alignment = NSTextAlignmentCenter;

    NSTextField *wallpaperNote = [NSTextField wrappingLabelWithString:
        @"当前使用内置暗色流动背景；暂不含视频壁纸和通知中心小组件。"];
    wallpaperNote.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    wallpaperNote.textColor = NSColor.secondaryLabelColor;
    wallpaperNote.alignment = NSTextAlignmentCenter;

    self.messageLabel = [NSTextField wrappingLabelWithString:@" "];
    self.messageLabel.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    self.messageLabel.alignment = NSTextAlignmentCenter;

    for (NSView *view in @[
        titleLabel, subtitleLabel,
        self.permissionStatusLabel, self.permissionButton,
        permissionHint,
        self.touchIDCheckbox, self.touchIDStatusLabel,
        self.oldPINLabel, self.oldPINField,
        self.updatedPINLabel, self.updatedPINField,
        self.confirmPINLabel, self.confirmPINField,
        self.saveButton,
        shortcutNote, wallpaperNote, self.messageLabel,
    ]) {
        [stack addArrangedSubview:view];
    }
    [content addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:22.0],
        [stack.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:24.0],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-24.0],
        [permissionHint.widthAnchor constraintEqualToConstant:440.0],
        [self.touchIDStatusLabel.widthAnchor constraintEqualToConstant:440.0],
        [shortcutNote.widthAnchor constraintEqualToConstant:440.0],
        [wallpaperNote.widthAnchor constraintEqualToConstant:440.0],
        [self.messageLabel.widthAnchor constraintEqualToConstant:440.0],
    ]];
}

- (void)refreshPermissionStatus {
    BOOL trusted = AXIsProcessTrusted();
    self.permissionStatusLabel.stringValue = trusted
        ? @"辅助功能权限：已授权"
        : @"辅助功能权限：未授权（遮挡前必须授权）";
    self.permissionStatusLabel.textColor = trusted ? NSColor.systemGreenColor : NSColor.systemOrangeColor;
    self.permissionButton.title = trusted ? @"打开系统设置" : @"请求辅助功能权限";
}

- (void)refreshState {
    BOOL hasPIN = self.pinStore.hasPIN;
    self.oldPINLabel.hidden = !hasPIN;
    self.oldPINField.hidden = !hasPIN;
    self.updatedPINLabel.stringValue = hasPIN ? @"新 PIN（4 位数字）" : @"设置 4 位数字 PIN";
    self.confirmPINLabel.stringValue = hasPIN ? @"确认新 PIN" : @"再次输入 PIN";
    self.saveButton.title = hasPIN ? @"修改 PIN" : @"保存 PIN";
    [self refreshPermissionStatus];
    [self refreshTouchIDState];
}

- (void)refreshTouchIDState {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id storedValue = [defaults objectForKey:RMBiometricUnlockEnabledDefaultsKey];
    BOOL enabled = storedValue ? [defaults boolForKey:RMBiometricUnlockEnabledDefaultsKey] : YES;
    self.touchIDCheckbox.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;

    switch ([self.biometricAuthenticator availability]) {
        case RMBiometricAvailabilityAvailable:
            self.touchIDStatusLabel.stringValue = @"Touch ID：可用，遮挡后点击指纹区域或按空格，再轻触指纹";
            self.touchIDStatusLabel.textColor = NSColor.systemGreenColor;
            break;
        case RMBiometricAvailabilityNotEnrolled:
            self.touchIDStatusLabel.stringValue = @"Touch ID：尚未录入指纹，请先在系统设置中录入";
            self.touchIDStatusLabel.textColor = NSColor.systemOrangeColor;
            break;
        case RMBiometricAvailabilityLockedOut:
            self.touchIDStatusLabel.stringValue = @"Touch ID：暂时被系统锁定，仍可使用 PIN";
            self.touchIDStatusLabel.textColor = NSColor.systemOrangeColor;
            break;
        case RMBiometricAvailabilityUnavailable:
        default:
            self.touchIDStatusLabel.stringValue = @"Touch ID：当前不可用，将使用 PIN 解锁";
            self.touchIDStatusLabel.textColor = NSColor.secondaryLabelColor;
            break;
    }
}

- (void)touchIDPreferenceChanged:(NSButton *)sender {
    [[NSUserDefaults standardUserDefaults] setBool:(sender.state == NSControlStateValueOn)
                                            forKey:RMBiometricUnlockEnabledDefaultsKey];
}

- (void)showMessage:(NSString *)message isError:(BOOL)isError {
    self.messageLabel.stringValue = message.length > 0 ? message : @" ";
    self.messageLabel.textColor = isError ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
}

- (void)startPermissionTimer {
    if (self.permissionTimer) {
        return;
    }
    self.permissionTimer = [NSTimer timerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(refreshPermissionStatus)
                                                 userInfo:nil
                                                  repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.permissionTimer forMode:NSRunLoopCommonModes];
}

- (void)showWindowWithMessage:(NSString *)message isError:(BOOL)isError {
    [self refreshState];
    [self showMessage:message isError:isError];
    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];
    [self startPermissionTimer];
}

- (void)openPermissionSettings:(id)sender {
    (void)sender;
    if (!AXIsProcessTrusted()) {
        NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    }
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
    [self refreshPermissionStatus];
}

- (void)savePIN:(id)sender {
    (void)sender;
    [self showMessage:@"" isError:NO];

    if (self.pinStore.hasPIN) {
        NSString *oldPIN = self.oldPINField.stringValue;
        if (![RMPinStore isValidPIN:oldPIN]) {
            [self showMessage:@"请输入当前 4 位 PIN。" isError:YES];
            return;
        }
        NSTimeInterval remaining = 0;
        RMVerifyResult result = [self.pinStore verifyPIN:oldPIN remainingSeconds:&remaining];
        if (result == RMVerifyResultLocked ||
            (result == RMVerifyResultWrong && [self.pinStore remainingCooldown] > 0)) {
            [self showMessage:[NSString stringWithFormat:@"验证过于频繁，请 %ld 秒后重试。",
                               (long)ceil([self.pinStore remainingCooldown])]
                      isError:YES];
            return;
        }
        if (result != RMVerifyResultOK) {
            [self showMessage:@"当前 PIN 不正确。" isError:YES];
            return;
        }
    }

    NSString *newPIN = self.updatedPINField.stringValue;
    if (![RMPinStore isValidPIN:newPIN]) {
        [self showMessage:@"新 PIN 必须是 4 位数字。" isError:YES];
        return;
    }
    if (![newPIN isEqualToString:self.confirmPINField.stringValue]) {
        [self showMessage:@"两次输入的 PIN 不一致。" isError:YES];
        return;
    }

    NSError *error = nil;
    if (![self.pinStore savePIN:newPIN error:&error]) {
        [self showMessage:[NSString stringWithFormat:@"保存失败：%@",
                           error.localizedDescription ?: @"未知错误"]
                  isError:YES];
        return;
    }
    self.oldPINField.stringValue = @"";
    self.updatedPINField.stringValue = @"";
    self.confirmPINField.stringValue = @"";
    [self refreshState];
    [self showMessage:@"PIN 已保存。" isError:NO];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    id object = notification.object;
    if (![object isKindOfClass:[NSSecureTextField class]]) {
        return;
    }
    NSSecureTextField *field = (NSSecureTextField *)object;
    NSString *filtered = [RMPinStore digitsOnly:field.stringValue maxLength:4];
    if (![filtered isEqualToString:field.stringValue]) {
        field.stringValue = filtered;
    }
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    (void)notification;
    [self refreshState];
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [self.permissionTimer invalidate];
    self.permissionTimer = nil;
    self.oldPINField.stringValue = @"";
    self.updatedPINField.stringValue = @"";
    self.confirmPINField.stringValue = @"";
}

@end
