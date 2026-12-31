#import "RMInputTrap.h"
#import <ApplicationServices/ApplicationServices.h>

@interface RMInputTrap ()
- (void)reenableTap;
@end

static CGEventRef RMInputTrapCallback(CGEventTapProxy proxy,
                                      CGEventType type,
                                      CGEventRef event,
                                      void *refcon);

static BOOL RMKeycodeIsAllowedKey(CGKeyCode keycode) {
    switch (keycode) {
        // 主键盘数字 0–9
        case 29: case 18: case 19: case 20: case 21: case 23:
        case 22: case 26: case 28: case 25:
        // 数字小键盘 0–9
        case 82: case 83: case 84: case 85: case 86: case 87:
        case 88: case 89: case 91: case 92:
        // 空格、回车、小键盘回车：在指纹待命界面用于开始 Touch ID
        case 49: case 36: case 76:
        // 退格、向前删除、Esc（Esc 只在遮罩里清空当前输入）
        case 51: case 117: case 53:
            return YES;
        default:
            return NO;
    }
}

@implementation RMInputTrap {
    CFMachPortRef _tap;
    CFRunLoopSourceRef _source;
}

- (BOOL)isRunning {
    return _tap != NULL;
}

- (void)reenableTap {
    if (_tap) {
        CGEventTapEnable(_tap, true);
    }
}

- (BOOL)start {
    if (_tap) {
        return YES;
    }

    CGEventMask mask = 0;
    const CGEventType eventTypes[] = {
        kCGEventKeyDown,
        kCGEventKeyUp,
        kCGEventFlagsChanged,
        kCGEventLeftMouseDown,
        kCGEventLeftMouseUp,
        kCGEventRightMouseDown,
        kCGEventRightMouseUp,
        kCGEventOtherMouseDown,
        kCGEventOtherMouseUp,
        kCGEventLeftMouseDragged,
        kCGEventRightMouseDragged,
        kCGEventOtherMouseDragged,
        kCGEventScrollWheel,
        kCGEventTabletPointer,
        kCGEventTabletProximity,
    };
    for (size_t i = 0; i < sizeof(eventTypes) / sizeof(eventTypes[0]); i++) {
        mask |= CGEventMaskBit(eventTypes[i]);
    }

    _tap = CGEventTapCreate(kCGSessionEventTap,
                            kCGHeadInsertEventTap,
                            kCGEventTapOptionDefault,
                            mask,
                            RMInputTrapCallback,
                            (__bridge void *)self);
    if (!_tap) {
        return NO;
    }

    _source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, _tap, 0);
    if (!_source) {
        CFRelease(_tap);
        _tap = NULL;
        return NO;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
    CGEventTapEnable(_tap, true);
    self.mouseEventsAllowed = NO;
    return YES;
}

- (void)stop {
    self.mouseEventsAllowed = NO;
    if (_source) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _source, kCFRunLoopCommonModes);
        CFRelease(_source);
        _source = NULL;
    }
    if (_tap) {
        CGEventTapEnable(_tap, false);
        CFRelease(_tap);
        _tap = NULL;
    }
}

- (void)dealloc {
    [self stop];
}

static CGEventRef RMInputTrapCallback(CGEventTapProxy proxy,
                                      CGEventType type,
                                      CGEventRef event,
                                      void *refcon) {
    (void)proxy;
    RMInputTrap *trap = (__bridge RMInputTrap *)refcon;

    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        [trap reenableTap];
        return event;
    }

    if (trap.mouseEventsAllowed &&
        (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp ||
         type == kCGEventLeftMouseDragged)) {
        return event;
    }

    if (type == kCGEventKeyDown || type == kCGEventKeyUp) {
        CGKeyCode keycode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        CGEventFlags flags = CGEventGetFlags(event) &
            (kCGEventFlagMaskCommand | kCGEventFlagMaskControl |
             kCGEventFlagMaskAlternate | kCGEventFlagMaskShift);
        if (flags == 0 && RMKeycodeIsAllowedKey(keycode)) {
            return event;
        }
        return NULL;
    }

    if (type == kCGEventFlagsChanged) {
        return NULL;
    }

    // 鼠标按键、拖动、滚轮、平板/触控板指针事件一律拦截；纯移动事件不在 mask 中，光标可移动。
    return NULL;
}

@end
