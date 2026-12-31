#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Appends a line to the private rolling diagnostic log. Callers must never
/// include PIN characters, typed key contents or biometric data.
FOUNDATION_EXPORT void RMDiagnosticLogEvent(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Location of the current diagnostic log file.
FOUNDATION_EXPORT NSString *RMDiagnosticLogFilePath(void);

/// Records gaps in a main-queue heartbeat using an independent queue. This
/// detects a stalled main thread; it never terminates or restarts the app.
FOUNDATION_EXPORT void RMDiagnosticLogStartWatchdog(void);
FOUNDATION_EXPORT void RMDiagnosticLogStopWatchdog(void);

/// Suppresses sleep gaps in the heartbeat without hiding an awake hang.
FOUNDATION_EXPORT void RMDiagnosticLogSetSystemSleeping(BOOL sleeping);

NS_ASSUME_NONNULL_END
