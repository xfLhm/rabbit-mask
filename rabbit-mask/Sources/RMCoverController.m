#import "RMCoverController.h"
#import "RMAmbientBackgroundView.h"
#import "RMDiagnosticLog.h"
#import <QuartzCore/QuartzCore.h>
#import <ApplicationServices/ApplicationServices.h>
#import <math.h>

static NSColor *RMCoverIvory(CGFloat alpha) {
    return [NSColor colorWithSRGBRed:0.965 green:0.943 blue:0.882 alpha:alpha];
}

static NSColor *RMCoverAmber(CGFloat alpha) {
    return [NSColor colorWithSRGBRed:1.0 green:0.84 blue:0.67 alpha:alpha];
}

static NSAttributedString *RMCoverButtonTitle(NSString *title, CGFloat pointSize) {
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.alignment = NSTextAlignmentCenter;
    return [[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: [NSFont systemFontOfSize:pointSize weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: RMCoverIvory(0.96),
        NSParagraphStyleAttributeName: paragraph,
    }];
}

@interface RMCoverWindow : NSWindow
@end

@implementation RMCoverWindow
- (BOOL)canBecomeKeyWindow {
    return YES;
}

- (BOOL)canBecomeMainWindow {
    return YES;
}
@end

@interface RMCoverActionButton : NSButton
@end

@implementation RMCoverActionButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}
@end

@interface RMPinDotsView : NSView
@property (nonatomic, assign) NSUInteger filledCount;
@end

@implementation RMPinDotsView

- (BOOL)isOpaque {
    return NO;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(118.0, 24.0);
}

- (void)setFilledCount:(NSUInteger)filledCount {
    if (_filledCount == filledCount) {
        return;
    }
    _filledCount = filledCount;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    const CGFloat diameter = 16.0;
    const CGFloat gap = 18.0;
    const NSUInteger count = 4;
    const CGFloat totalWidth = count * diameter + (count - 1) * gap;
    CGFloat startX = floor((self.bounds.size.width - totalWidth) / 2.0);
    CGFloat y = floor((self.bounds.size.height - diameter) / 2.0);
    for (NSUInteger i = 0; i < count; i++) {
        NSRect dotRect = NSMakeRect(startX + i * (diameter + gap), y, diameter, diameter);
        NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(dotRect, 1.0, 1.0)];
        if (i < self.filledCount) {
            [RMCoverIvory(0.97) setFill];
            [path fill];
        } else {
            [RMCoverIvory(0.48) setStroke];
            [path setLineWidth:2.0];
            [path stroke];
        }
    }
}

@end

@interface RMCoverView : NSView
@property (nonatomic, copy) void (^onKeyDown)(NSEvent *event);
@property (nonatomic, copy) void (^onKeyUp)(NSEvent *event);
@property (nonatomic, copy, nullable) void (^onBiometricClick)(void);
@property (nonatomic, copy, nullable) void (^onPINFallbackClick)(void);
@property (nonatomic, strong) RMAmbientBackgroundView *backgroundView;
@property (nonatomic, strong) RMPinDotsView *dotsView;
@property (nonatomic, strong) NSTextField *messageLabel;
@property (nonatomic, strong) NSTextField *promptLabel;
@property (nonatomic, strong) NSView *biometricCard;
@property (nonatomic, strong) NSTextField *biometricLabel;
@property (nonatomic, strong) NSButton *biometricButton;
@property (nonatomic, strong) NSButton *pinFallbackButton;
- (void)setPINCount:(NSUInteger)count;
- (void)setStatusMessage:(NSString *)message;
- (void)showBiometricReady;
- (void)showBiometricPrompt;
- (void)showPINEntry;
@end

@implementation RMCoverView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.backgroundView = [[RMAmbientBackgroundView alloc] initWithFrame:self.bounds];
        self.backgroundView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:self.backgroundView];
        [self buildContent];
    }
    return self;
}

- (BOOL)isOpaque {
    return YES;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (void)buildContent {
    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 12.0;
    stack.detachesHiddenViews = YES;

    NSImage *rabbitImage = [[NSBundle mainBundle] imageForResource:@"RabbitMark"];
    NSImageView *rabbitView = nil;
    if (rabbitImage) {
        rabbitImage.template = YES;
        rabbitView = [NSImageView imageViewWithImage:rabbitImage];
        rabbitView.translatesAutoresizingMaskIntoConstraints = NO;
        rabbitView.imageScaling = NSImageScaleProportionallyUpOrDown;
        rabbitView.contentTintColor = RMCoverIvory(0.95);
        rabbitView.accessibilityLabel = @"兔子图标";
    }

    NSTextField *nameLabel = [NSTextField labelWithString:@"兔子遮罩"];
    nameLabel.font = [NSFont systemFontOfSize:18.0 weight:NSFontWeightSemibold];
    nameLabel.textColor = RMCoverIvory(0.78);
    nameLabel.alignment = NSTextAlignmentCenter;

    NSTextField *headlineLabel = [NSTextField labelWithString:@"屏幕已遮住"];
    headlineLabel.font = [NSFont systemFontOfSize:46.0 weight:NSFontWeightBold];
    headlineLabel.textColor = RMCoverIvory(0.98);
    headlineLabel.alignment = NSTextAlignmentCenter;

    NSTextField *subLabel = [NSTextField labelWithString:@"后台任务和网络会继续运行"];
    subLabel.font = [NSFont systemFontOfSize:15.0 weight:NSFontWeightRegular];
    subLabel.textColor = RMCoverIvory(0.64);
    subLabel.alignment = NSTextAlignmentCenter;

    NSImage *touchIDImage = [NSImage imageWithSystemSymbolName:@"touchid" accessibilityDescription:@"Touch ID"];
    touchIDImage = [touchIDImage imageWithSymbolConfiguration:
        [NSImageSymbolConfiguration configurationWithPointSize:44.0 weight:NSFontWeightRegular]];
    NSImageView *biometricIcon = [NSImageView imageViewWithImage:touchIDImage];
    biometricIcon.translatesAutoresizingMaskIntoConstraints = NO;
    biometricIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
    biometricIcon.contentTintColor = RMCoverIvory(0.93);
    biometricIcon.accessibilityLabel = @"Touch ID";

    NSTextField *biometricLabel = [NSTextField labelWithString:@"点这里，或按空格键使用 Touch ID"];
    biometricLabel.translatesAutoresizingMaskIntoConstraints = NO;
    biometricLabel.font = [NSFont systemFontOfSize:16.0 weight:NSFontWeightMedium];
    biometricLabel.textColor = RMCoverIvory(0.96);
    biometricLabel.alignment = NSTextAlignmentCenter;
    self.biometricLabel = biometricLabel;

    NSView *biometricCard = [[NSView alloc] initWithFrame:NSZeroRect];
    biometricCard.translatesAutoresizingMaskIntoConstraints = NO;
    biometricCard.wantsLayer = YES;
    biometricCard.layer.cornerRadius = 16.0;
    biometricCard.layer.backgroundColor = RMCoverIvory(0.10).CGColor;
    biometricCard.hidden = YES;
    self.biometricCard = biometricCard;

    NSStackView *biometricContent = [[NSStackView alloc] initWithFrame:NSZeroRect];
    biometricContent.translatesAutoresizingMaskIntoConstraints = NO;
    biometricContent.orientation = NSUserInterfaceLayoutOrientationVertical;
    biometricContent.alignment = NSLayoutAttributeCenterX;
    biometricContent.spacing = 10.0;
    [biometricContent addArrangedSubview:biometricIcon];
    [biometricContent addArrangedSubview:biometricLabel];
    [biometricCard addSubview:biometricContent];

    RMCoverActionButton *biometricButton = [[RMCoverActionButton alloc] initWithFrame:NSZeroRect];
    biometricButton.translatesAutoresizingMaskIntoConstraints = NO;
    biometricButton.bordered = NO;
    biometricButton.transparent = YES;
    biometricButton.title = @"";
    biometricButton.refusesFirstResponder = YES;
    biometricButton.target = self;
    biometricButton.action = @selector(biometricButtonClicked:);
    biometricButton.imagePosition = NSNoImage;
    biometricButton.accessibilityLabel = @"使用 Touch ID 解锁";
    [biometricCard addSubview:biometricButton];
    self.biometricButton = biometricButton;
    [NSLayoutConstraint activateConstraints:@[
        [biometricIcon.widthAnchor constraintEqualToConstant:54.0],
        [biometricIcon.heightAnchor constraintEqualToConstant:48.0],
        [biometricContent.centerXAnchor constraintEqualToAnchor:biometricCard.centerXAnchor],
        [biometricContent.centerYAnchor constraintEqualToAnchor:biometricCard.centerYAnchor],
        [biometricContent.leadingAnchor constraintGreaterThanOrEqualToAnchor:biometricCard.leadingAnchor constant:16.0],
        [biometricContent.trailingAnchor constraintLessThanOrEqualToAnchor:biometricCard.trailingAnchor constant:-16.0],
        [biometricContent.topAnchor constraintGreaterThanOrEqualToAnchor:biometricCard.topAnchor constant:10.0],
        [biometricContent.bottomAnchor constraintLessThanOrEqualToAnchor:biometricCard.bottomAnchor constant:-10.0],
        [biometricButton.leadingAnchor constraintEqualToAnchor:biometricCard.leadingAnchor],
        [biometricButton.trailingAnchor constraintEqualToAnchor:biometricCard.trailingAnchor],
        [biometricButton.topAnchor constraintEqualToAnchor:biometricCard.topAnchor],
        [biometricButton.bottomAnchor constraintEqualToAnchor:biometricCard.bottomAnchor],
    ]];

    self.promptLabel = [NSTextField labelWithString:@"输入 4 位 PIN 解锁"];
    self.promptLabel.font = [NSFont systemFontOfSize:16.0 weight:NSFontWeightMedium];
    self.promptLabel.textColor = RMCoverIvory(0.96);
    self.promptLabel.alignment = NSTextAlignmentCenter;

    self.dotsView = [[RMPinDotsView alloc] initWithFrame:NSZeroRect];
    self.dotsView.translatesAutoresizingMaskIntoConstraints = NO;

    RMCoverActionButton *pinFallbackButton = [[RMCoverActionButton alloc] initWithFrame:NSZeroRect];
    pinFallbackButton.translatesAutoresizingMaskIntoConstraints = NO;
    pinFallbackButton.bordered = NO;
    pinFallbackButton.refusesFirstResponder = YES;
    pinFallbackButton.target = self;
    pinFallbackButton.action = @selector(pinFallbackButtonClicked:);
    pinFallbackButton.imagePosition = NSNoImage;
    pinFallbackButton.attributedTitle = RMCoverButtonTitle(@"改用 4 位 PIN", 13.0);
    pinFallbackButton.accessibilityLabel = @"改用 4 位 PIN 解锁";
    pinFallbackButton.wantsLayer = YES;
    pinFallbackButton.layer.cornerRadius = 8.0;
    pinFallbackButton.layer.backgroundColor = RMCoverIvory(0.08).CGColor;
    pinFallbackButton.hidden = YES;
    self.pinFallbackButton = pinFallbackButton;

    self.messageLabel = [NSTextField labelWithString:@" "];
    self.messageLabel.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    self.messageLabel.textColor = RMCoverAmber(1.0);
    self.messageLabel.alignment = NSTextAlignmentCenter;

    if (rabbitView) {
        [stack addArrangedSubview:rabbitView];
    }
    [stack addArrangedSubview:nameLabel];
    [stack addArrangedSubview:headlineLabel];
    [stack addArrangedSubview:subLabel];
    [stack addArrangedSubview:self.biometricCard];
    [stack addArrangedSubview:self.promptLabel];
    [stack addArrangedSubview:self.dotsView];
    [stack addArrangedSubview:self.pinFallbackButton];
    [stack addArrangedSubview:self.messageLabel];

    [self addSubview:stack positioned:NSWindowAbove relativeTo:self.backgroundView];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:24.0],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-24.0],
        [self.dotsView.widthAnchor constraintEqualToConstant:118.0],
        [self.dotsView.heightAnchor constraintEqualToConstant:24.0],
        [self.biometricCard.widthAnchor constraintEqualToConstant:360.0],
        [self.biometricCard.heightAnchor constraintEqualToConstant:112.0],
        [self.pinFallbackButton.widthAnchor constraintGreaterThanOrEqualToConstant:176.0],
        [self.pinFallbackButton.heightAnchor constraintEqualToConstant:36.0],
    ]];
    if (rabbitView) {
        [NSLayoutConstraint activateConstraints:@[
            [rabbitView.widthAnchor constraintEqualToConstant:78.0],
            [rabbitView.heightAnchor constraintEqualToConstant:78.0],
        ]];
    }
}

- (void)setPINCount:(NSUInteger)count {
    self.dotsView.filledCount = count;
}

- (void)setStatusMessage:(NSString *)message {
    self.messageLabel.stringValue = message.length > 0 ? message : @" ";
}

- (void)showBiometricReady {
    self.biometricCard.hidden = NO;
    self.biometricLabel.stringValue = @"点这里，或按空格键使用 Touch ID";
    self.biometricButton.accessibilityLabel = @"使用 Touch ID 解锁";
    self.promptLabel.hidden = YES;
    self.pinFallbackButton.hidden = NO;
    self.pinFallbackButton.attributedTitle = RMCoverButtonTitle(@"改用 4 位 PIN", 13.0);
}

- (void)showBiometricPrompt {
    self.biometricCard.hidden = NO;
    self.biometricLabel.stringValue = @"请按系统提示验证指纹";
    self.biometricButton.accessibilityLabel = @"Touch ID 验证进行中";
    self.promptLabel.hidden = YES;
    self.pinFallbackButton.hidden = NO;
    self.pinFallbackButton.attributedTitle = RMCoverButtonTitle(@"改用 4 位 PIN", 13.0);
}

- (void)showPINEntry {
    self.biometricCard.hidden = YES;
    self.promptLabel.stringValue = @"输入 4 位 PIN 解锁";
    self.promptLabel.hidden = NO;
    self.pinFallbackButton.hidden = YES;
}

- (void)biometricButtonClicked:(id)sender {
    (void)sender;
    if (self.onBiometricClick) {
        self.onBiometricClick();
    }
}

- (void)pinFallbackButtonClicked:(id)sender {
    (void)sender;
    if (self.onPINFallbackClick) {
        self.onPINFallbackClick();
    }
}

- (void)keyDown:(NSEvent *)event {
    if (self.onKeyDown) {
        self.onKeyDown(event);
    } else {
        [super keyDown:event];
    }
}

- (void)keyUp:(NSEvent *)event {
    if (self.onKeyUp) {
        self.onKeyUp(event);
    } else {
        [super keyUp:event];
    }
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.onKeyDown) {
        self.onKeyDown(event);
        return YES;
    }
    return [super performKeyEquivalent:event];
}

@end

@implementation RMCoverController {
    NSMutableDictionary<NSNumber *, RMCoverWindow *> *_windowsByDisplay;
    NSMutableString *_pinInput;
    NSString *_statusMessage;
    NSTimeInterval _cooldownUntil;
    NSTimer *_tickTimer;
    NSTimer *_healthTimer;
    id _screenObserver;
    NSMutableArray<id> *_lifecycleObservers;
    NSApplicationPresentationOptions _previousPresentationOptions;
    NSRunningApplication *_previousApplication;
    RMCoverInputMode _inputMode;
    NSWindowLevel _coverWindowLevel;
    BOOL _biometricPromptActive;
    BOOL _covering;
    BOOL _focusRepairPending;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _windowsByDisplay = [NSMutableDictionary dictionary];
        _pinInput = [NSMutableString string];
        _statusMessage = @"";
        _coverWindowLevel = CGShieldingWindowLevel();
    }
    return self;
}

- (BOOL)isCovering {
    return _covering;
}

- (RMCoverInputMode)inputMode {
    return _inputMode;
}

- (NSNumber *)displayIDForScreen:(NSScreen *)screen {
    id number = screen.deviceDescription[@"NSScreenNumber"];
    return [number isKindOfClass:[NSNumber class]] ? (NSNumber *)number : nil;
}

- (BOOL)anyDisplayAwake {
    for (NSScreen *screen in [NSScreen screens]) {
        NSNumber *displayID = [self displayIDForScreen:screen];
        if (displayID && !CGDisplayIsAsleep((CGDirectDisplayID)displayID.unsignedIntValue)) {
            return YES;
        }
    }
    return NO;
}

- (NSApplicationPresentationOptions)coverPresentationOptions {
    return
        NSApplicationPresentationHideDock |
        NSApplicationPresentationHideMenuBar |
        NSApplicationPresentationDisableAppleMenu |
        NSApplicationPresentationDisableProcessSwitching |
        NSApplicationPresentationDisableForceQuit |
        NSApplicationPresentationDisableSessionTermination |
        NSApplicationPresentationDisableHideApplication;
}

- (void)applyCoverPresentationOptions {
    NSApplicationPresentationOptions options = [self coverPresentationOptions];
    [NSApp setPresentationOptions:options];
}

- (void)ensureCoverPresentationOptions {
    NSApplicationPresentationOptions required = [self coverPresentationOptions];
    if (([NSApp presentationOptions] & required) != required) {
        RMDiagnosticLogEvent(@"reapplying cover presentation options");
        [NSApp setPresentationOptions:required];
    }
}

- (void)restorePresentationOptions {
    [NSApp setPresentationOptions:_previousPresentationOptions];
}

- (RMCoverWindow *)makeWindowForScreen:(NSScreen *)screen {
    RMCoverWindow *window = [[RMCoverWindow alloc] initWithContentRect:screen.frame
                                                             styleMask:NSWindowStyleMaskBorderless
                                                               backing:NSBackingStoreBuffered
                                                                 defer:NO
                                                                screen:screen];
    [window setFrame:screen.frame display:NO];
    window.level = _coverWindowLevel;
    window.opaque = YES;
    window.backgroundColor = NSColor.blackColor;
    window.hasShadow = NO;
    window.movable = NO;
    window.releasedWhenClosed = NO;
    window.hidesOnDeactivate = NO;
    window.canHide = NO;
    window.animationBehavior = NSWindowAnimationBehaviorNone;
    window.collectionBehavior =
        NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary |
        NSWindowCollectionBehaviorStationary |
        NSWindowCollectionBehaviorIgnoresCycle;

    RMCoverView *view = [[RMCoverView alloc] initWithFrame:NSMakeRect(0.0, 0.0,
                                                                      screen.frame.size.width,
                                                                      screen.frame.size.height)];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    __weak typeof(self) weakSelf = self;
    view.onKeyDown = ^(NSEvent *event) {
        [weakSelf handleKeyDown:event];
    };
    view.onKeyUp = ^(NSEvent *event) {
        [weakSelf handleKeyUp:event];
    };
    view.onBiometricClick = ^{
        [weakSelf handleBiometricButtonClicked];
    };
    view.onPINFallbackClick = ^{
        [weakSelf handlePINFallbackButtonClicked];
    };
    window.contentView = view;
    [window makeFirstResponder:view];
    [window orderFrontRegardless];
    return window;
}

- (RMCoverWindow *)preferredWindow {
    NSPoint mouseLocation = NSEvent.mouseLocation;
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        if (NSPointInRect(mouseLocation, window.frame)) {
            return window;
        }
    }
    return _windowsByDisplay.allValues.firstObject;
}

- (void)reassertCover {
    if (!_covering || ![self anyDisplayAwake]) {
        return;
    }
    // The system Touch ID sheet must keep keyboard focus while it is up.
    // Re-activating the cover at that point makes macOS dismiss the sheet.
    if (_biometricPromptActive) {
        return;
    }
    [self ensureCoverPresentationOptions];
    [NSApp activateIgnoringOtherApps:YES];
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        [window orderFrontRegardless];
    }
    NSWindow *keyWindow = NSApp.keyWindow;
    if (!keyWindow || ![_windowsByDisplay.allValues containsObject:(id)keyWindow]) {
        RMCoverWindow *preferred = [self preferredWindow];
        if (preferred) {
            [preferred makeKeyAndOrderFront:nil];
            keyWindow = preferred;
        }
    }
    if (keyWindow && [keyWindow isKindOfClass:[RMCoverWindow class]]) {
        [keyWindow makeFirstResponder:keyWindow.contentView];
    }
}

- (void)setBiometricPromptActive:(BOOL)active {
    if (_biometricPromptActive == active) {
        return;
    }
    _biometricPromptActive = active;
    RMDiagnosticLogEvent(@"biometric prompt active=%d", active ? 1 : 0);
    if (active) {
        // coreautha displays the system Touch ID sheet at level 1000. Stay
        // above ordinary apps, the Dock and the menu bar, but below that one
        // system window so its prompt can receive focus and the fingerprint.
        _coverWindowLevel = (NSWindowLevel)(CGWindowLevelForKey(kCGScreenSaverWindowLevelKey) - 1);
    } else {
        _coverWindowLevel = CGShieldingWindowLevel();
    }
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        window.level = _coverWindowLevel;
        if (active) {
            [window orderFrontRegardless];
        }
    }
    if (!active && _covering) {
        [self reassertCover];
    }
}

- (void)setInputMode:(RMCoverInputMode)mode notifyEvenIfUnchanged:(BOOL)forceNotify {
    BOOL changed = _inputMode != mode;
    if (changed) {
        _inputMode = mode;
        for (RMCoverWindow *window in _windowsByDisplay.allValues) {
            [self applyInputModeToView:(RMCoverView *)window.contentView];
        }
        NSString *name = @"blocked";
        switch (mode) {
            case RMCoverInputModePINOnly: name = @"pin-only"; break;
            case RMCoverInputModeBiometricReady: name = @"biometric-ready"; break;
            case RMCoverInputModeBiometricActive: name = @"biometric-active"; break;
            case RMCoverInputModeBlocked:
            default: break;
        }
        RMDiagnosticLogEvent(@"cover input mode=%@", name);
    }
    if ((changed || forceNotify) && self.inputModeDidChangeHandler) {
        self.inputModeDidChangeHandler(mode);
    }
}

- (BOOL)coverOwnsKeyboardFocus {
    NSWindow *keyWindow = NSApp.keyWindow;
    if (!keyWindow || ![_windowsByDisplay.allValues containsObject:(id)keyWindow] ||
        !keyWindow.isVisible) {
        return NO;
    }
    return keyWindow.firstResponder == keyWindow.contentView;
}

- (BOOL)coverWindowsAreReady {
    if (_windowsByDisplay.count == 0) {
        return NO;
    }
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        if (!window.isVisible || window.level != _coverWindowLevel) {
            return NO;
        }
    }
    return YES;
}

- (void)healthCheck {
    if (!_covering || _biometricPromptActive || ![self anyDisplayAwake]) {
        return;
    }
    NSApplicationPresentationOptions required = [self coverPresentationOptions];
    BOOL presentationOK = ([NSApp presentationOptions] & required) == required;
    if ([self coverWindowsAreReady] && [self coverOwnsKeyboardFocus] && presentationOK) {
        if (_focusRepairPending) {
            RMDiagnosticLogEvent(@"cover focus recovered");
            _focusRepairPending = NO;
        }
        return;
    }
    if (!_focusRepairPending) {
        _focusRepairPending = YES;
        BOOL keyWindowIsCover = NSApp.keyWindow != nil &&
            [_windowsByDisplay.allValues containsObject:(id)NSApp.keyWindow];
        RMDiagnosticLogEvent(@"cover focus repair needed active=%d keyWindowCover=%d windowsReady=%d presentationOK=%d",
                             NSApp.isActive ? 1 : 0,
                             keyWindowIsCover ? 1 : 0,
                             [self coverWindowsAreReady] ? 1 : 0,
                             presentationOK ? 1 : 0);
    }
    [self reassertCover];
    if ([self coverWindowsAreReady] && [self coverOwnsKeyboardFocus]) {
        RMDiagnosticLogEvent(@"cover focus recovered");
        _focusRepairPending = NO;
    }
}

- (void)recoverFocusAfterSystemTransition {
    if (!_covering || _biometricPromptActive) {
        return;
    }
    [self reassertCover];
}

- (void)handleBiometricButtonClicked {
    if (!_covering || _inputMode != RMCoverInputModeBiometricReady || _biometricPromptActive) {
        return;
    }
    [NSApp activateIgnoringOtherApps:YES];
    if ([self.delegate respondsToSelector:@selector(coverControllerDidRequestBiometricUnlock:)]) {
        [self.delegate coverControllerDidRequestBiometricUnlock:self];
    }
}

- (void)handlePINFallbackButtonClicked {
    if (!_covering || _inputMode == RMCoverInputModePINOnly) {
        return;
    }
    [NSApp activateIgnoringOtherApps:YES];
    if ([self.delegate respondsToSelector:@selector(coverControllerDidRequestPINEntry:)]) {
        [self.delegate coverControllerDidRequestPINEntry:self];
    }
}

- (void)syncWindowsToScreens {
    if (!_covering) {
        return;
    }
    NSMutableSet<NSNumber *> *presentDisplayIDs = [NSMutableSet set];
    for (NSScreen *screen in [NSScreen screens]) {
        NSNumber *displayID = [self displayIDForScreen:screen];
        if (!displayID) {
            continue;
        }
        [presentDisplayIDs addObject:displayID];
        RMCoverWindow *window = _windowsByDisplay[displayID];
        if (window) {
            [window setFrame:screen.frame display:YES];
        } else {
            window = [self makeWindowForScreen:screen];
            RMCoverView *view = (RMCoverView *)window.contentView;
            [view setPINCount:_pinInput.length];
            [view setStatusMessage:_statusMessage];
            [self applyInputModeToView:view];
            _windowsByDisplay[displayID] = window;
        }
    }

    for (NSNumber *displayID in _windowsByDisplay.allKeys) {
        if ([presentDisplayIDs containsObject:displayID]) {
            continue;
        }
        RMCoverWindow *window = _windowsByDisplay[displayID];
        RMCoverView *view = (RMCoverView *)window.contentView;
        view.onKeyDown = nil;
        view.onKeyUp = nil;
        view.onBiometricClick = nil;
        view.onPINFallbackClick = nil;
        [window orderOut:nil];
        [window close];
        [_windowsByDisplay removeObjectForKey:displayID];
    }
    [self reassertCover];
}

- (BOOL)beginCovering {
    if (_covering) {
        [self reassertCover];
        return YES;
    }
    if ([NSScreen screens].count == 0) {
        return NO;
    }

    __weak typeof(self) weakSelf = self;
    _covering = YES;
    [_pinInput setString:@""];
    _statusMessage = @"";
    _cooldownUntil = 0;
    _inputMode = RMCoverInputModePINOnly;
    _biometricPromptActive = NO;
    _focusRepairPending = NO;
    _coverWindowLevel = CGShieldingWindowLevel();
    _previousPresentationOptions = [NSApp presentationOptions];
    _previousApplication = [NSWorkspace sharedWorkspace].frontmostApplication;
    [self applyCoverPresentationOptions];
    [NSApp activateIgnoringOtherApps:YES];
    [self syncWindowsToScreens];

    if (_windowsByDisplay.count == 0) {
        _covering = NO;
        [self restorePresentationOptions];
        _previousApplication = nil;
        return NO;
    }

    _screenObserver = [[NSNotificationCenter defaultCenter]
        addObserverForName:NSApplicationDidChangeScreenParametersNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
                    (void)note;
                    [weakSelf syncWindowsToScreens];
                }];
    _lifecycleObservers = [NSMutableArray array];
    NSNotificationCenter *applicationCenter = [NSNotificationCenter defaultCenter];
    NSNotificationCenter *workspaceCenter = [NSWorkspace sharedWorkspace].notificationCenter;
    void (^focusRecovery)(NSNotification *) = ^(NSNotification *note) {
        (void)note;
        [weakSelf recoverFocusAfterSystemTransition];
    };
    [_lifecycleObservers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceDidWakeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:focusRecovery]];
    [_lifecycleObservers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceScreensDidWakeNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:focusRecovery]];
    [_lifecycleObservers addObject:[workspaceCenter
        addObserverForName:NSWorkspaceSessionDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:focusRecovery]];
    [_lifecycleObservers addObject:[applicationCenter
        addObserverForName:NSApplicationDidBecomeActiveNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:focusRecovery]];
    _tickTimer = [NSTimer timerWithTimeInterval:0.5
                                         target:self
                                       selector:@selector(tick)
                                       userInfo:nil
                                        repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_tickTimer forMode:NSRunLoopCommonModes];
    _healthTimer = [NSTimer timerWithTimeInterval:1.0
                                           target:self
                                         selector:@selector(healthCheck)
                                         userInfo:nil
                                          repeats:YES];
    _healthTimer.tolerance = 0.2;
    [[NSRunLoop mainRunLoop] addTimer:_healthTimer forMode:NSRunLoopCommonModes];
    [self setInputMode:_inputMode notifyEvenIfUnchanged:YES];
    [self reassertCover];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        RMCoverController *strongSelf = weakSelf;
        if (strongSelf && strongSelf.isCovering) {
            [strongSelf reassertCover];
        }
    });
    return YES;
}

- (void)endCovering {
    if (!_covering) {
        return;
    }
    _covering = NO;
    if (_screenObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_screenObserver];
        _screenObserver = nil;
    }
    for (id observer in _lifecycleObservers) {
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
        [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:observer];
    }
    [_lifecycleObservers removeAllObjects];
    _lifecycleObservers = nil;
    if (_tickTimer) {
        [_tickTimer invalidate];
        _tickTimer = nil;
    }
    if (_healthTimer) {
        [_healthTimer invalidate];
        _healthTimer = nil;
    }
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        RMCoverView *view = (RMCoverView *)window.contentView;
        view.onKeyDown = nil;
        view.onKeyUp = nil;
        view.onBiometricClick = nil;
        view.onPINFallbackClick = nil;
        [window orderOut:nil];
        [window close];
    }
    [_windowsByDisplay removeAllObjects];
    [self restorePresentationOptions];
    NSRunningApplication *previousApplication = _previousApplication;
    _previousApplication = nil;
    if (previousApplication && !previousApplication.terminated) {
        [previousApplication activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    }
    [_pinInput setString:@""];
    _statusMessage = @"";
    _cooldownUntil = 0;
    _inputMode = RMCoverInputModePINOnly;
    _biometricPromptActive = NO;
    _coverWindowLevel = CGShieldingWindowLevel();
    _focusRepairPending = NO;
    [self setInputMode:RMCoverInputModeBlocked notifyEvenIfUnchanged:NO];
}

- (void)refreshPINViews {
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        RMCoverView *view = (RMCoverView *)window.contentView;
        [view setPINCount:_pinInput.length];
    }
}

- (void)setStatusMessage:(NSString *)message {
    NSString *safeMessage = message ?: @"";
    if ([_statusMessage isEqualToString:safeMessage]) {
        return;
    }
    _statusMessage = [safeMessage copy];
    for (RMCoverWindow *window in _windowsByDisplay.allValues) {
        RMCoverView *view = (RMCoverView *)window.contentView;
        [view setStatusMessage:_statusMessage];
    }
}

- (void)applyInputModeToView:(RMCoverView *)view {
    switch (_inputMode) {
        case RMCoverInputModeBiometricReady:
            [view showBiometricReady];
            break;
        case RMCoverInputModeBiometricActive:
            [view showBiometricPrompt];
            break;
        case RMCoverInputModePINOnly:
        default:
            [view showPINEntry];
            break;
    }
}

- (void)showBiometricReadyWithMessage:(NSString *)message {
    if (!_covering) {
        return;
    }
    [self setInputMode:RMCoverInputModeBiometricReady notifyEvenIfUnchanged:NO];
    [self setStatusMessage:message];
}

- (void)showBiometricReadyPrompt {
    [self showBiometricReadyWithMessage:@""];
}

- (void)showBiometricPrompt {
    if (!_covering) {
        return;
    }
    [self setInputMode:RMCoverInputModeBiometricActive notifyEvenIfUnchanged:NO];
    [self setStatusMessage:@""];
}

- (void)showPINFallbackWithMessage:(NSString *)message {
    if (!_covering) {
        return;
    }
    [self setInputMode:RMCoverInputModePINOnly notifyEvenIfUnchanged:NO];
    [self setStatusMessage:message];
}

- (void)tick {
    if (!_covering || _cooldownUntil <= 0) {
        return;
    }
    NSTimeInterval remaining = _cooldownUntil - NSDate.date.timeIntervalSince1970;
    if (remaining > 0.05) {
        [self setStatusMessage:[NSString stringWithFormat:@"尝试次数过多，请 %ld 秒后重试",
                                (long)ceil(remaining)]];
    } else {
        _cooldownUntil = 0;
        [self setStatusMessage:@"PIN 错误，请重试"];
    }
}

- (void)showPINError {
    _cooldownUntil = 0;
    [self setStatusMessage:@"PIN 错误，请重试"];
}

- (void)showPINErrorWithCooldownUntil:(NSTimeInterval)until {
    _cooldownUntil = until;
    NSTimeInterval remaining = until - NSDate.date.timeIntervalSince1970;
    if (remaining > 0.05) {
        [self setStatusMessage:[NSString stringWithFormat:@"尝试次数过多，请 %ld 秒后重试",
                                (long)ceil(remaining)]];
    } else {
        _cooldownUntil = 0;
        [self setStatusMessage:@"PIN 错误，请重试"];
    }
}

- (void)handleInputEvent:(NSEvent *)event {
    if (!_covering) {
        return;
    }
    if (event.type == NSEventTypeKeyDown) {
        [self handleKeyDown:event];
    } else if (event.type == NSEventTypeKeyUp) {
        [self handleKeyUp:event];
    }
}

- (void)handleKeyDown:(NSEvent *)event {
    if (!_covering) {
        return;
    }
    NSEventModifierFlags modifiers = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagControl |
         NSEventModifierFlagOption | NSEventModifierFlagShift);
    if (modifiers != 0) {
        return;
    }
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (_cooldownUntil > now) {
        return;
    }
    if (_statusMessage.length > 0) {
        [self setStatusMessage:@""];
    }

    unsigned short keyCode = event.keyCode;
    if (keyCode == 53) {
        if (_inputMode == RMCoverInputModeBiometricActive) {
            [_pinInput setString:@""];
            [self refreshPINViews];
            if ([self.delegate respondsToSelector:@selector(coverControllerDidRequestPINEntry:)]) {
                [self.delegate coverControllerDidRequestPINEntry:self];
            }
            return;
        }
        [_pinInput setString:@""];
        [self refreshPINViews];
        return;
    }
    if (keyCode == 51 || keyCode == 117) {
        if (_pinInput.length > 0) {
            [_pinInput deleteCharactersInRange:NSMakeRange(_pinInput.length - 1, 1)];
        }
        [self refreshPINViews];
        return;
    }

    NSString *characters = event.charactersIgnoringModifiers;
    if (characters.length != 1) {
        return;
    }
    unichar c = [characters characterAtIndex:0];
    if (c < '0' || c > '9') {
        return;
    }
    if (_pinInput.length >= 4) {
        return;
    }
    [_pinInput appendFormat:@"%C", c];
    if (_pinInput.length < 4) {
        [self refreshPINViews];
        return;
    }

    NSString *pin = [_pinInput copy];
    [_pinInput setString:@""];
    [self refreshPINViews];
    [self.delegate coverController:self didSubmitPIN:pin];
}

- (void)handleKeyUp:(NSEvent *)event {
    if (!_covering || _inputMode != RMCoverInputModeBiometricReady) {
        return;
    }
    NSEventModifierFlags modifiers = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagControl |
         NSEventModifierFlagOption | NSEventModifierFlagShift);
    if (modifiers != 0) {
        return;
    }
    unsigned short keyCode = event.keyCode;
    if (keyCode != 49 && keyCode != 36 && keyCode != 76) {
        return;
    }
    if (![self.delegate respondsToSelector:@selector(coverControllerDidRequestBiometricUnlock:)]) {
        return;
    }
    // Trigger on key-up so the Space/Return used to request Touch ID cannot
    // activate a control in the system sheet that appears a moment later.
    [_pinInput setString:@""];
    [self refreshPINViews];
    [self.delegate coverControllerDidRequestBiometricUnlock:self];
}

- (void)dealloc {
    [self endCovering];
}

@end
