#import <Foundation/Foundation.h>
#import <ApplicationServices/ApplicationServices.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, RMCoverInputMode) {
    RMCoverInputModeBlocked = 0,
    RMCoverInputModePINOnly,
    RMCoverInputModeBiometricReady,
    RMCoverInputModeBiometricActive,
};

typedef NS_ENUM(NSInteger, RMInputDisposition) {
    RMInputDispositionBlock = 0,
    RMInputDispositionPassThrough,
    RMInputDispositionDeliverToCover,
};

/// Whether left-button pointer events may reach the cover or the system
/// Touch ID sheet above it. Other mouse buttons, scrolling and tablet events
/// remain blocked in every mode.
FOUNDATION_EXPORT BOOL RMInputModeAllowsPointer(RMCoverInputMode mode);

/// Decides whether a single global input event is dropped, passed through to
/// the topmost window, or consumed and delivered directly to the cover.
FOUNDATION_EXPORT RMInputDisposition RMInputDispositionForEvent(RMCoverInputMode mode,
                                                                CGEventType type,
                                                                CGEventFlags flags,
                                                                CGKeyCode keycode);

NS_ASSUME_NONNULL_END
