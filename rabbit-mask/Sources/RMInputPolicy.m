#import "RMInputPolicy.h"

static BOOL RMInputKeycodeIsUnlockKey(CGKeyCode keycode) {
    switch (keycode) {
        // Main keyboard and numeric keypad digits.
        case 29: case 18: case 19: case 20: case 21: case 23:
        case 22: case 26: case 28: case 25:
        case 82: case 83: case 84: case 85: case 86: case 87:
        case 88: case 89: case 91: case 92:
        // Space, Return and keypad Enter.
        case 49: case 36: case 76:
        // Backspace, forward delete and Escape.
        case 51: case 117: case 53:
            return YES;
        default:
            return NO;
    }
}

BOOL RMInputModeAllowsPointer(RMCoverInputMode mode) {
    switch (mode) {
        case RMCoverInputModePINOnly:
        case RMCoverInputModeBiometricReady:
        case RMCoverInputModeBiometricActive:
            return YES;
        case RMCoverInputModeBlocked:
        default:
            return NO;
    }
}

RMInputDisposition RMInputDispositionForEvent(RMCoverInputMode mode,
                                              CGEventType type,
                                              CGEventFlags flags,
                                              CGKeyCode keycode) {
    if (RMInputModeAllowsPointer(mode) &&
        (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp)) {
        // The cover is opaque and sits above ordinary applications. When the
        // system Touch ID sheet is up it is above the cover and receives the
        // click first; clicking outside it still lands on the cover.
        return RMInputDispositionPassThrough;
    }

    if (type != kCGEventKeyDown && type != kCGEventKeyUp) {
        return RMInputDispositionBlock;
    }

    CGEventFlags modifiers = flags &
        (kCGEventFlagMaskCommand | kCGEventFlagMaskControl |
         kCGEventFlagMaskAlternate | kCGEventFlagMaskShift);
    if (modifiers != 0 || !RMInputKeycodeIsUnlockKey(keycode)) {
        return RMInputDispositionBlock;
    }

    switch (mode) {
        case RMCoverInputModePINOnly:
        case RMCoverInputModeBiometricReady:
            // Deliver directly instead of relying on the cover window being
            // key. Returning NULL also prevents PIN digits from leaking into
            // another application if the cover loses focus.
            return RMInputDispositionDeliverToCover;
        case RMCoverInputModeBiometricActive:
            // The system biometric sheet needs the sensor and pointer input,
            // not PIN digit keys. Escape is consumed here so returning to PIN
            // works even when the sheet has already disappeared.
            return keycode == 53
                ? RMInputDispositionDeliverToCover
                : RMInputDispositionBlock;
        case RMCoverInputModeBlocked:
        default:
            return RMInputDispositionBlock;
    }
}
