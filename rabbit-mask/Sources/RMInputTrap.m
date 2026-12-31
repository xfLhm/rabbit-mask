#import "RMInputTrap.h"
#import "RMDiagnosticLog.h"
#import <ApplicationServices/ApplicationServices.h>

@interface RMInputTrap ()
- (void)reenableTap;
@end

static CGEventRef RMInputTrapCallback(CGEventTapProxy proxy,
                                      CGEventType type,
                                      CGEventRef event,
                                      void *refcon);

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
        RMDiagnosticLogEvent(@"event tap re-enabled");
    }
}

- (void)reassertEnabled {
    if (_tap && !CGEventTapIsEnabled(_tap)) {
        CGEventTapEnable(_tap, true);
        RMDiagnosticLogEvent(@"event tap re-enabled after system transition");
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
    self.inputMode = RMCoverInputModeBlocked;
    RMDiagnosticLogEvent(@"event tap started mode=blocked");
    return YES;
}

- (void)stop {
    self.inputMode = RMCoverInputModeBlocked;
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
    RMDiagnosticLogEvent(@"event tap stopped");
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
        RMDiagnosticLogEvent(@"event tap disabled by system reason=%ld",
                             (long)type);
        [trap reenableTap];
        // Fail closed for the event that arrived while filtering was off.
        // Returning the original event here could deliver a PIN digit to the
        // application underneath the cover.
        return NULL;
    }

    RMCoverInputMode mode = trap.inputMode;
    CGKeyCode keycode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    RMInputDisposition disposition = RMInputDispositionForEvent(mode, type,
                                                                CGEventGetFlags(event),
                                                                keycode);
    if (disposition == RMInputDispositionPassThrough) {
        return event;
    }
    if (disposition == RMInputDispositionDeliverToCover) {
        NSEvent *keyEvent = [NSEvent eventWithCGEvent:event];
        void (^handler)(NSEvent *) = trap.keyEventHandler;
        if (!keyEvent || !handler) {
            return NULL;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            handler(keyEvent);
        });
        return NULL;
    }
    return NULL;
}

@end
