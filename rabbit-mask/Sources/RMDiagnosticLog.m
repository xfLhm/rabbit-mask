#import "RMDiagnosticLog.h"
#import <fcntl.h>
#import <stdatomic.h>
#import <stdio.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

static const off_t RMDiagnosticLogMaximumBytes = 1024 * 1024;
static const NSUInteger RMDiagnosticLogRetainedFiles = 2;

static uint64_t RMNowNanoseconds(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC_RAW, &now);
    return (uint64_t)now.tv_sec * 1000000000ULL + (uint64_t)now.tv_nsec;
}

@interface RMDiagnosticLogger : NSObject
@property (nonatomic, copy, readonly) NSString *filePath;
- (void)writeMessage:(NSString *)message;
@end

@implementation RMDiagnosticLogger {
    NSLock *_lock;
    NSDateFormatter *_formatter;
    int _descriptor;
}

+ (instancetype)sharedLogger {
    static RMDiagnosticLogger *logger;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        logger = [[RMDiagnosticLogger alloc] init];
    });
    return logger;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = [[NSLock alloc] init];
        _descriptor = -1;
        _formatter = [[NSDateFormatter alloc] init];
        _formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS Z";

        NSString *override = NSProcessInfo.processInfo.environment[@"RABBITMASK_DIAGNOSTIC_DIRECTORY"];
        NSString *directory = override.length > 0
            ? override
            : [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs"]
                stringByAppendingPathComponent:@"RabbitMask"];
        NSError *error = nil;
        BOOL created = [[NSFileManager defaultManager]
            createDirectoryAtPath:directory
       withIntermediateDirectories:YES
                        attributes:@{NSFilePosixPermissions: @(0700)}
                             error:&error];
        if (!created) {
            fprintf(stderr, "兔子遮罩：无法创建诊断日志目录：%s\n",
                    error.localizedDescription.UTF8String ?: "unknown");
        }
        chmod(directory.fileSystemRepresentation, 0700);
        _filePath = [[directory stringByAppendingPathComponent:@"rabbitmask.log"] copy];
    }
    return self;
}

- (BOOL)openLogFileLocked {
    if (_descriptor >= 0) {
        return YES;
    }
    _descriptor = open(self.filePath.fileSystemRepresentation,
                       O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    if (_descriptor < 0) {
        return NO;
    }
    fchmod(_descriptor, 0600);
    return YES;
}

- (void)rotateLocked {
    if (_descriptor >= 0) {
        close(_descriptor);
        _descriptor = -1;
    }
    NSFileManager *fileManager = [NSFileManager defaultManager];
    for (NSInteger index = (NSInteger)RMDiagnosticLogRetainedFiles; index >= 1; index--) {
        NSString *destination = [NSString stringWithFormat:@"%@.%ld", self.filePath, (long)index];
        NSString *source = index == 1
            ? self.filePath
            : [NSString stringWithFormat:@"%@.%ld", self.filePath, (long)(index - 1)];
        [fileManager removeItemAtPath:destination error:NULL];
        if ([fileManager fileExistsAtPath:source]) {
            [fileManager moveItemAtPath:source toPath:destination error:NULL];
        }
    }
}

- (void)writeMessage:(NSString *)message {
    [_lock lock];
    @try {
        [self openLogFileLocked];
        if (_descriptor >= 0) {
            off_t size = lseek(_descriptor, 0, SEEK_END);
            if (size >= RMDiagnosticLogMaximumBytes) {
                [self rotateLocked];
                [self openLogFileLocked];
            }
        }
        if (_descriptor < 0) {
            return;
        }
        NSString *line = [NSString stringWithFormat:@"%@ [%d] %@\n",
                          [_formatter stringFromDate:[NSDate date]], getpid(), message];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        const uint8_t *bytes = data.bytes;
        size_t remaining = data.length;
        while (remaining > 0) {
            ssize_t written = write(_descriptor, bytes, remaining);
            if (written <= 0) {
                break;
            }
            bytes += written;
            remaining -= (size_t)written;
        }
    } @finally {
        [_lock unlock];
    }
}

- (void)dealloc {
    if (_descriptor >= 0) {
        close(_descriptor);
    }
}

@end

void RMDiagnosticLogEvent(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    [[RMDiagnosticLogger sharedLogger] writeMessage:message];
}

NSString *RMDiagnosticLogFilePath(void) {
    return [RMDiagnosticLogger sharedLogger].filePath;
}

static _Atomic uint64_t RMHeartbeatNanoseconds;
static _Atomic BOOL RMSystemSleeping;
static _Atomic BOOL RMWatchdogActive;
static dispatch_source_t RMHeartbeatTimer;
static dispatch_source_t RMMonitorTimer;

void RMDiagnosticLogStartWatchdog(void) {
    @synchronized ([RMDiagnosticLogger class]) {
        if (atomic_load(&RMWatchdogActive)) {
            return;
        }
        atomic_store(&RMWatchdogActive, YES);
        atomic_store(&RMSystemSleeping, NO);
        atomic_store(&RMHeartbeatNanoseconds, RMNowNanoseconds());

        RMHeartbeatTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                   dispatch_get_main_queue());
        dispatch_source_set_timer(RMHeartbeatTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 0),
                                  250 * NSEC_PER_MSEC,
                                  50 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(RMHeartbeatTimer, ^{
            atomic_store(&RMHeartbeatNanoseconds, RMNowNanoseconds());
        });
        dispatch_resume(RMHeartbeatTimer);

        dispatch_queue_t monitorQueue = dispatch_queue_create(
            "local.rabbitmask.main-thread-watchdog", DISPATCH_QUEUE_SERIAL);
        __block BOOL reportedStall = NO;
        __block uint64_t stallBegan = 0;
        RMMonitorTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, monitorQueue);
        dispatch_source_set_timer(RMMonitorTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                                  500 * NSEC_PER_MSEC,
                                  100 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(RMMonitorTimer, ^{
            if (!atomic_load(&RMWatchdogActive) || atomic_load(&RMSystemSleeping)) {
                return;
            }
            uint64_t now = RMNowNanoseconds();
            uint64_t heartbeat = atomic_load(&RMHeartbeatNanoseconds);
            double gap = (double)(now > heartbeat ? now - heartbeat : 0) / 1000000000.0;
            if (gap >= 3.0 && !reportedStall) {
                reportedStall = YES;
                stallBegan = heartbeat;
                RMDiagnosticLogEvent(@"main-thread heartbeat missing for %.1f seconds",
                                     gap);
            } else if (gap < 1.0 && reportedStall) {
                RMDiagnosticLogEvent(@"main-thread heartbeat recovered after %.1f seconds",
                                     (double)(now > stallBegan ? now - stallBegan : 0) /
                                         1000000000.0);
                reportedStall = NO;
                stallBegan = 0;
            }
        });
        dispatch_resume(RMMonitorTimer);
    }
}

void RMDiagnosticLogStopWatchdog(void) {
    @synchronized ([RMDiagnosticLogger class]) {
        if (!atomic_load(&RMWatchdogActive)) {
            return;
        }
        atomic_store(&RMWatchdogActive, NO);
        if (RMHeartbeatTimer) {
            dispatch_source_cancel(RMHeartbeatTimer);
            RMHeartbeatTimer = nil;
        }
        if (RMMonitorTimer) {
            dispatch_source_cancel(RMMonitorTimer);
            RMMonitorTimer = nil;
        }
    }
}

void RMDiagnosticLogSetSystemSleeping(BOOL sleeping) {
    atomic_store(&RMSystemSleeping, sleeping);
    if (!sleeping) {
        atomic_store(&RMHeartbeatNanoseconds, RMNowNanoseconds());
    }
}
