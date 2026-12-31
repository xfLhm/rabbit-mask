#import "RMUpdateController.h"
#import "RMUpdateManifest.h"
#import "RMUpdateVerifier.h"
#import "RMUpdateInstaller.h"
#import <CommonCrypto/CommonDigest.h>
#import <errno.h>
#import <signal.h>
#import <unistd.h>
#import <sys/stat.h>

static NSString * const RMUpdateTokenEnvironmentKey = @"RABBITMASK_UPDATE_HANDOFF_TOKEN";
static NSString * const RMUpdateStateFileName = @"handoff.json";
static NSString * const RMUpdateAckFileName = @"handoff-ack.json";
static NSString * const RMUpdateFailedManifestDefaultsKey = @"RMUpdateFailedManifestKey";
static const NSTimeInterval RMUpdatePollInterval = 5.0;
static const NSTimeInterval RMUpdateHandoffTimeout = 15.0;
static const unsigned long long RMUpdateMaximumArchiveBytes = 128ULL * 1024ULL * 1024ULL;

static NSError *RMUpdateControllerError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:RMUpdateErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSURL *RMDefaultUpdatesDirectoryURL(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    if (base.length == 0) {
        base = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    }
    return [NSURL fileURLWithPath:[base stringByAppendingPathComponent:@"RabbitMask/Updates"] isDirectory:YES];
}

static NSDictionary * _Nullable RMReadJSONDictionary(NSURL *url) {
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:NULL];
    if (!data) {
        return nil;
    }
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [object isKindOfClass:[NSDictionary class]] ? object : nil;
}

static void RMRemoveItemIfExists(NSURL *url) {
    if (url) {
        [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
    }
}

static NSString *RMRandomHandoffToken(void) {
    return [[[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""]
        stringByAppendingString:[[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""]];
}

static NSString * _Nullable RMStringFromPropertyListValue(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [value stringValue];
    }
    return nil;
}

static BOOL RMProcessIsAlive(pid_t processIdentifier) {
    if (processIdentifier <= 0) {
        return NO;
    }
    if (kill(processIdentifier, 0) == 0) {
        return YES;
    }
    return errno == EPERM;
}

@interface RMUpdateController ()

@property (nonatomic, assign, readwrite) NSInteger currentBuild;
@property (nonatomic, copy, readwrite) NSString *currentVersion;
@property (nonatomic, assign, readwrite, getter=isTransitionActive) BOOL transitionActive;
@property (nonatomic, assign, readwrite, getter=isHandoffLaunch) BOOL handoffLaunch;
@property (nonatomic, copy, readwrite) NSString *statusText;
@property (nonatomic, copy, readwrite, nullable) NSString *availableVersion;
@property (nonatomic, copy, readwrite) NSURL *feedDirectoryURL;
@property (nonatomic, copy, readwrite) NSURL *installedApplicationURL;

@property (nonatomic, copy) NSString *currentBundlePath;
@property (nonatomic, copy, nullable) NSString *stableRequirement;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL normalMonitoringEnabled;
@property (nonatomic, assign) BOOL waitingForHandoffChild;
@property (nonatomic, strong, nullable) NSTimer *pollTimer;
@property (nonatomic, strong, nullable) NSTimer *handoffTimer;
@property (nonatomic, strong, nullable) NSRunningApplication *handoffChild;
@property (nonatomic, assign) NSTimeInterval handoffDeadline;
@property (nonatomic, copy, nullable) NSString *handoffToken;
@property (nonatomic, assign) NSInteger handoffTargetBuild;
@property (nonatomic, copy, nullable) NSString *handoffTargetVersion;
@property (nonatomic, copy, nullable) NSURL *handoffCandidateURL;
@property (nonatomic, copy, nullable) NSURL *handoffStagingRootURL;
@property (nonatomic, copy) NSURL *handoffStateURL;
@property (nonatomic, copy) NSURL *handoffAckURL;
@property (nonatomic, copy, nullable) NSString *failedManifestKey;
@property (nonatomic, copy, nullable) NSString *lastInvalidManifestFingerprint;
@property (nonatomic, strong, nullable) RMUpdateManifest *availableManifest;

@end

@implementation RMUpdateController

- (instancetype)init {
    self = [super init];
    if (self) {
        NSBundle *bundle = [NSBundle mainBundle];
        _currentVersion = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0";
        _currentBuild = [[bundle objectForInfoDictionaryKey:@"CFBundleVersion"] integerValue];
        _currentBundlePath = [[bundle.bundleURL URLByStandardizingPath].path copy];
        _installedApplicationURL = [[NSURL fileURLWithPath:@"/Applications/兔子遮罩.app" isDirectory:YES] copy];
        _feedDirectoryURL = RMDefaultUpdatesDirectoryURL();
        _handoffStateURL = [_feedDirectoryURL URLByAppendingPathComponent:RMUpdateStateFileName];
        _handoffAckURL = [_feedDirectoryURL URLByAppendingPathComponent:RMUpdateAckFileName];
        _failedManifestKey = [[NSUserDefaults standardUserDefaults] stringForKey:RMUpdateFailedManifestDefaultsKey];
        _statusText = [[NSString alloc] initWithFormat:@"版本 %@（build %ld）", _currentVersion, (long)_currentBuild];
    }
    return self;
}

- (void)dealloc {
    [_pollTimer invalidate];
    [_handoffTimer invalidate];
}

+ (nullable NSString *)validatedHandoffTokenForCurrentProcess {
    NSString *token = NSProcessInfo.processInfo.environment[RMUpdateTokenEnvironmentKey];
    if (![token isKindOfClass:[NSString class]] || token.length < 32) {
        return nil;
    }
    NSDictionary *state = RMReadJSONDictionary([RMDefaultUpdatesDirectoryURL() URLByAppendingPathComponent:RMUpdateStateFileName]);
    NSBundle *bundle = [NSBundle mainBundle];
    NSString *expectedBundleID = bundle.bundleIdentifier;
    NSString *expectedPath = [bundle.bundleURL URLByStandardizingPath].path;
    NSNumber *targetBuild = state[@"toBuild"];
    NSNumber *currentBuild = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
    if (![state[@"token"] isKindOfClass:[NSString class]] ||
        ![state[@"token"] isEqualToString:token] ||
        ![state[@"bundleID"] isKindOfClass:[NSString class]] ||
        ![state[@"bundleID"] isEqualToString:expectedBundleID] ||
        ![targetBuild isKindOfClass:[NSNumber class]] ||
        targetBuild.integerValue != currentBuild.integerValue ||
        ![state[@"installedPath"] isKindOfClass:[NSString class]] ||
        ![[state[@"installedPath"] stringByStandardizingPath] isEqualToString:expectedPath]) {
        return nil;
    }
    return token;
}

- (void)start {
    if (self.started) {
        return;
    }
    self.started = YES;
    [self configureNormalMonitoring];
}

- (void)configureNormalMonitoring {
    self.normalMonitoringEnabled = NO;
    self.stableRequirement = nil;
    if (![self.currentBundlePath isEqualToString:self.installedApplicationURL.path]) {
        NSLog(@"兔子遮罩：当前不是安装在 /Applications 的正式副本，自动更新未启用");
        return;
    }
    NSError *error = nil;
    NSString *requirement = [RMUpdateVerifier stableDesignatedRequirementWithError:&error];
    if (!requirement) {
        NSLog(@"兔子遮罩：当前应用未使用稳定证书签名，自动更新未启用：%@", error.localizedDescription);
        return;
    }
    self.stableRequirement = requirement;
    [self cleanupStaleHandoffIfPossible];
    self.normalMonitoringEnabled = YES;
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:RMUpdatePollInterval repeats:YES block:^(NSTimer *unused) {
        (void)unused;
        [weakSelf reevaluateNow];
    }];
    timer.tolerance = 1.0;
    self.pollTimer = timer;
}

- (void)startWithHandoffToken:(NSString *)token {
    if (self.started) {
        return;
    }
    self.started = YES;
    self.handoffLaunch = YES;
    self.transitionActive = YES;
    self.handoffToken = token;
    [self updateStatusText:@"正在完成自动更新…"];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RMUpdateController *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf.started) {
            return;
        }
        NSDictionary *state = RMReadJSONDictionary(strongSelf.handoffStateURL);
        NSNumber *targetBuild = state[@"toBuild"];
        if (![state[@"token"] isKindOfClass:[NSString class]] ||
            ![state[@"token"] isEqualToString:token] ||
            ![targetBuild isKindOfClass:[NSNumber class]] ||
            targetBuild.integerValue != strongSelf.currentBuild) {
            NSLog(@"兔子遮罩：自动更新交接已失效，新的临时实例退出");
            [NSApp terminate:nil];
            return;
        }

        NSDictionary *acknowledgement = @{
            @"token": token,
            @"build": @(strongSelf.currentBuild),
            @"pid": @(getpid()),
        };
        NSError *writeError = nil;
        if (![strongSelf writeJSONObject:acknowledgement toURL:strongSelf.handoffAckURL error:&writeError]) {
            NSLog(@"兔子遮罩：无法确认新版本启动，退出并由旧版本回退：%@", writeError.localizedDescription);
            [NSApp terminate:nil];
            return;
        }

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            RMUpdateController *releaseSelf = weakSelf;
            if (!releaseSelf || !releaseSelf.started) {
                return;
            }
            releaseSelf.transitionActive = NO;
            releaseSelf.handoffLaunch = NO;
            releaseSelf.availableVersion = nil;
            releaseSelf.availableManifest = nil;
            [releaseSelf updateStatusText:[NSString stringWithFormat:@"版本 %@（build %ld）",
                                        releaseSelf.currentVersion, (long)releaseSelf.currentBuild]];
            [releaseSelf configureNormalMonitoring];
            if ([releaseSelf.delegate respondsToSelector:@selector(updateControllerDidCompleteHandoffLaunch:)]) {
                [releaseSelf.delegate updateControllerDidCompleteHandoffLaunch:releaseSelf];
            }
            [releaseSelf scheduleSuccessfulHandoffCleanupWithState:state attempts:6];
        });
    });
}

- (void)stop {
    self.started = NO;
    self.normalMonitoringEnabled = NO;
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    [self.handoffTimer invalidate];
    self.handoffTimer = nil;
}

- (void)reevaluateNow {
    if (!self.started || !self.normalMonitoringEnabled || self.transitionActive || self.handoffLaunch) {
        return;
    }
    [self checkForUpdate];
}

- (void)updateStatusText:(NSString *)statusText {
    if (statusText.length == 0 || [self.statusText isEqualToString:statusText]) {
        return;
    }
    self.statusText = [statusText copy];
    if ([self.delegate respondsToSelector:@selector(updateControllerDidChangeStatus:)]) {
        [self.delegate updateControllerDidChangeStatus:self];
    }
}

- (NSString *)idleStatusText {
    return [NSString stringWithFormat:@"版本 %@（build %ld）", self.currentVersion, (long)self.currentBuild];
}

- (void)clearFailureForDifferentManifest:(RMUpdateManifest *)manifest {
    if (self.failedManifestKey && ![self.failedManifestKey isEqualToString:manifest.identityKey]) {
        self.failedManifestKey = nil;
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:RMUpdateFailedManifestDefaultsKey];
    }
}

- (void)recordInvalidManifestData:(NSData *)data reason:(NSString *)reason {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *fingerprint = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA256_DIGEST_LENGTH; index++) {
        [fingerprint appendFormat:@"%02x", digest[index]];
    }
    if ([self.lastInvalidManifestFingerprint isEqualToString:fingerprint]) {
        return;
    }
    self.lastInvalidManifestFingerprint = fingerprint;
    NSLog(@"兔子遮罩：拒绝本地更新清单：%@", reason);
    [self updateStatusText:@"更新清单无效，仍使用当前版本"];
}

- (void)checkForUpdate {
    if (!self.normalMonitoringEnabled || self.transitionActive || self.stableRequirement.length == 0) {
        return;
    }
    NSURL *manifestURL = [self.feedDirectoryURL URLByAppendingPathComponent:@"manifest.json"];
    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfURL:manifestURL options:0 error:&readError];
    if (!data) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:manifestURL.path]) {
            self.availableVersion = nil;
            self.availableManifest = nil;
            if (!self.failedManifestKey) {
                [self updateStatusText:[self idleStatusText]];
            }
        } else {
            NSLog(@"兔子遮罩：无法读取更新清单：%@", readError.localizedDescription);
        }
        return;
    }

    NSError *manifestError = nil;
    RMUpdateManifest *manifest = [RMUpdateManifest manifestWithData:data error:&manifestError];
    if (!manifest) {
        [self recordInvalidManifestData:data reason:manifestError.localizedDescription ?: @"格式无效"];
        return;
    }
    self.lastInvalidManifestFingerprint = nil;
    [self clearFailureForDifferentManifest:manifest];
    if (![manifest.bundleID isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
        [self recordInvalidManifestData:data reason:@"Bundle ID 与当前应用不一致"];
        return;
    }
    if (![manifest supportsOperatingSystemVersion:NSProcessInfo.processInfo.operatingSystemVersion]) {
        [self recordInvalidManifestData:data reason:@"更新要求更高的 macOS 版本"];
        return;
    }

    if (![manifest isNewerThanBuild:self.currentBuild]) {
        self.availableVersion = nil;
        self.availableManifest = nil;
        [self updateStatusText:[self idleStatusText]];
        return;
    }

    self.availableManifest = manifest;
    self.availableVersion = manifest.version;
    if ([self.failedManifestKey isEqualToString:manifest.identityKey]) {
        [self updateStatusText:[NSString stringWithFormat:@"更新失败，仍使用 %@", self.currentVersion]];
        return;
    }

    NSURL *archiveURL = [self.feedDirectoryURL URLByAppendingPathComponent:manifest.archiveName];
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:archiveURL.path error:NULL];
    if (!attributes || ![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) {
        [self recordInvalidManifestData:data reason:@"更新压缩包不存在或不是普通文件"];
        return;
    }
    id symlinkValue = nil;
    if ([archiveURL getResourceValue:&symlinkValue forKey:NSURLIsSymbolicLinkKey error:NULL] && [symlinkValue boolValue]) {
        [self recordInvalidManifestData:data reason:@"更新压缩包是符号链接"];
        return;
    }
    if ([attributes[NSFileSize] unsignedLongLongValue] > RMUpdateMaximumArchiveBytes) {
        [self recordInvalidManifestData:data reason:@"更新压缩包超过大小上限"];
        return;
    }
    if (self.delegate && ![self.delegate updateControllerCanApplyUpdate:self]) {
        [self updateStatusText:[NSString stringWithFormat:@"更新 %@ 已就绪，解除遮挡后自动安装", manifest.version]];
        return;
    }
    self.lastInvalidManifestFingerprint = nil;
    [self beginUpdateWithManifest:manifest archiveURL:archiveURL];
}

- (void)beginUpdateWithManifest:(RMUpdateManifest *)manifest archiveURL:(NSURL *)archiveURL {
    self.availableManifest = manifest;
    self.availableVersion = manifest.version;
    self.transitionActive = YES;
    [self updateStatusText:[NSString stringWithFormat:@"正在准备更新到 %@…", manifest.version]];
    if ([self.delegate respondsToSelector:@selector(updateControllerWillBeginUpdateTransition:)]) {
        [self.delegate updateControllerWillBeginUpdateTransition:self];
    }

    NSError *error = nil;
    NSURL *stagingRoot = nil;
    NSURL *candidateURL = nil;
    if (![self prepareCandidateForManifest:manifest
                                archiveURL:archiveURL
                                stagingRoot:&stagingRoot
                                   candidate:&candidateURL
                                       error:&error]) {
        [self failBeforeSwapWithError:error];
        return;
    }
    if (![self saveRollbackBackupWithError:&error]) {
        RMRemoveItemIfExists(stagingRoot);
        [self failBeforeSwapWithError:error];
        return;
    }

    NSString *token = RMRandomHandoffToken();
    NSURL *stateURL = self.handoffStateURL;
    NSURL *ackURL = self.handoffAckURL;
    NSDictionary *state = @{
        @"schema": @1,
        @"token": token,
        @"bundleID": NSBundle.mainBundle.bundleIdentifier ?: manifest.bundleID,
        @"fromBuild": @(self.currentBuild),
        @"toBuild": @(manifest.build),
        @"fromVersion": self.currentVersion,
        @"toVersion": manifest.version,
        @"supervisorPID": @(getpid()),
        @"installedPath": self.installedApplicationURL.path,
        @"stagingRootPath": stagingRoot.path,
        @"candidatePath": candidateURL.path,
        @"createdAt": @([[NSDate date] timeIntervalSince1970]),
    };
    RMRemoveItemIfExists(ackURL);
    if (![self writeJSONObject:state toURL:stateURL error:&error]) {
        RMRemoveItemIfExists(stagingRoot);
        [self failBeforeSwapWithError:error];
        return;
    }
    if (![RMUpdateInstaller swapInstalledApplicationAtURL:self.installedApplicationURL
                                         withCandidateURL:candidateURL
                                                  error:&error]) {
        RMRemoveItemIfExists(stateURL);
        RMRemoveItemIfExists(stagingRoot);
        [self failBeforeSwapWithError:error];
        return;
    }

    self.handoffToken = token;
    self.handoffTargetBuild = manifest.build;
    self.handoffTargetVersion = manifest.version;
    self.handoffCandidateURL = candidateURL;
    self.handoffStagingRootURL = stagingRoot;
    self.handoffChild = nil;
    self.waitingForHandoffChild = YES;
    self.handoffDeadline = [NSDate date].timeIntervalSinceReferenceDate + RMUpdateHandoffTimeout;
    [self startHandoffSupervisionTimer];

    NSWorkspaceOpenConfiguration *configuration = [[NSWorkspaceOpenConfiguration alloc] init];
    configuration.createsNewApplicationInstance = YES;
    configuration.activates = NO;
    configuration.addsToRecentItems = NO;
    configuration.environment = @{RMUpdateTokenEnvironmentKey: token};
    __weak typeof(self) weakSelf = self;
    [[NSWorkspace sharedWorkspace] openApplicationAtURL:self.installedApplicationURL
                                         configuration:configuration
                                     completionHandler:^(NSRunningApplication * _Nullable application,
                                                         NSError * _Nullable launchError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RMUpdateController *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            if (![strongSelf.handoffToken isEqualToString:token] || !strongSelf.transitionActive) {
                if (application && application.processIdentifier != getpid() && !application.isTerminated) {
                    [application forceTerminate];
                }
                return;
            }
            if (launchError || !application) {
                [strongSelf failHandoffWithReason:[NSString stringWithFormat:@"无法启动新版本：%@",
                                                    launchError.localizedDescription ?: @"未知错误"]];
                return;
            }
            strongSelf.handoffChild = application;
        });
    }];
}

- (void)failBeforeSwapWithError:(NSError *)error {
    NSString *detail = error.localizedDescription ?: @"未知错误";
    if (self.availableManifest) {
        self.failedManifestKey = self.availableManifest.identityKey;
        [[NSUserDefaults standardUserDefaults] setObject:self.failedManifestKey forKey:RMUpdateFailedManifestDefaultsKey];
    }
    self.transitionActive = NO;
    [self updateStatusText:[NSString stringWithFormat:@"更新失败，仍使用 %@", self.currentVersion]];
    NSLog(@"兔子遮罩：自动更新未安装，继续使用当前版本：%@", detail);
    if ([self.delegate respondsToSelector:@selector(updateController:didEndUpdateAttemptWithError:)]) {
        [self.delegate updateController:self didEndUpdateAttemptWithError:error];
    }
}

- (BOOL)prepareCandidateForManifest:(RMUpdateManifest *)manifest
                         archiveURL:(NSURL *)archiveURL
                         stagingRoot:(NSURL * _Nullable * _Nullable)outStagingRoot
                          candidate:(NSURL * _Nullable * _Nullable)outCandidate
                              error:(NSError **)error {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSURL *parent = [self.installedApplicationURL URLByDeletingLastPathComponent];
    NSURL *stagingRoot = [parent URLByAppendingPathComponent:
        [@".RabbitMask-Update-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *localError = nil;
    if (![fileManager createDirectoryAtURL:stagingRoot
               withIntermediateDirectories:NO
                                attributes:@{NSFilePosixPermissions: @(0700)}
                                     error:&localError]) {
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorStaging,
                [NSString stringWithFormat:@"无法在安装目录创建更新暂存区：%@", localError.localizedDescription]);
        }
        return NO;
    }

    if (![self runDittoWithArguments:@[@"-x", @"-k", archiveURL.path, stagingRoot.path]
                              code:RMUpdateErrorStaging
                          failure:@"无法解压更新包"
                            error:&localError]) {
        RMRemoveItemIfExists(stagingRoot);
        if (error) {
            *error = localError;
        }
        return NO;
    }

    NSArray<NSURL *> *items = [fileManager contentsOfDirectoryAtURL:stagingRoot
                                         includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsSymbolicLinkKey]
                                                            options:NSDirectoryEnumerationSkipsHiddenFiles
                                                              error:&localError];
    NSURL *candidate = items.count == 1 ? items.firstObject : nil;
    if (!candidate || [candidate.pathExtension caseInsensitiveCompare:@"app"] != NSOrderedSame) {
        RMRemoveItemIfExists(stagingRoot);
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorStaging, @"更新包必须只包含一个应用目录");
        }
        return NO;
    }
    id directoryValue = nil;
    id symlinkValue = nil;
    [candidate getResourceValue:&directoryValue forKey:NSURLIsDirectoryKey error:NULL];
    [candidate getResourceValue:&symlinkValue forKey:NSURLIsSymbolicLinkKey error:NULL];
    if (![directoryValue boolValue] || [symlinkValue boolValue]) {
        RMRemoveItemIfExists(stagingRoot);
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorStaging, @"候选应用不是普通目录");
        }
        return NO;
    }

    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:
        [candidate URLByAppendingPathComponent:@"Contents/Info.plist"]] ;
    NSString *candidateBundleID = RMStringFromPropertyListValue(info[@"CFBundleIdentifier"]);
    NSString *candidateVersion = RMStringFromPropertyListValue(info[@"CFBundleShortVersionString"]);
    NSString *candidateBuild = RMStringFromPropertyListValue(info[@"CFBundleVersion"]);
    NSString *candidateMinimumOS = RMStringFromPropertyListValue(info[@"LSMinimumSystemVersion"]);
    if (!info ||
        ![candidateBundleID isEqualToString:manifest.bundleID] ||
        ![candidateVersion isEqualToString:manifest.version] ||
        candidateBuild.integerValue != manifest.build ||
        (candidateMinimumOS && ![candidateMinimumOS isEqualToString:manifest.minimumSystemVersion])) {
        RMRemoveItemIfExists(stagingRoot);
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorBundleMetadata,
                                             @"候选应用的 Bundle ID、版本或最低系统版本与更新清单不一致");
        }
        return NO;
    }
    if (![RMUpdateVerifier verifyApplicationAtURL:candidate
                       againstDesignatedRequirement:self.stableRequirement
                                              error:&localError]) {
        RMRemoveItemIfExists(stagingRoot);
        if (error) {
            *error = localError;
        }
        return NO;
    }
    if (outStagingRoot) {
        *outStagingRoot = stagingRoot;
    }
    if (outCandidate) {
        *outCandidate = candidate;
    }
    return YES;
}

- (BOOL)runDittoWithArguments:(NSArray<NSString *> *)arguments
                          code:(NSInteger)code
                      failure:(NSString *)failure
                        error:(NSError **)error {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
    task.arguments = arguments;
    NSPipe *errorPipe = [NSPipe pipe];
    task.standardError = errorPipe;
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        if (error) {
            *error = RMUpdateControllerError(code,
                [NSString stringWithFormat:@"%@：%@", failure, launchError.localizedDescription]);
        }
        return NO;
    }
    NSData *errorData = [errorPipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        NSString *detail = [[NSString alloc] initWithData:errorData encoding:NSUTF8StringEncoding];
        detail = [detail stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (error) {
            *error = RMUpdateControllerError(code,
                detail.length > 0 ? [NSString stringWithFormat:@"%@：%@", failure, detail] : failure);
        }
        return NO;
    }
    return YES;
}

- (BOOL)saveRollbackBackupWithError:(NSError **)error {
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSURL *previousDirectory = [self.feedDirectoryURL URLByAppendingPathComponent:@"Previous" isDirectory:YES];
    NSError *localError = nil;
    if (![fileManager createDirectoryAtURL:previousDirectory
               withIntermediateDirectories:YES
                                attributes:@{NSFilePosixPermissions: @(0700)}
                                     error:&localError]) {
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorFileIO,
                [NSString stringWithFormat:@"无法创建回退备份目录：%@", localError.localizedDescription]);
        }
        return NO;
    }
    NSURL *backupURL = [previousDirectory URLByAppendingPathComponent:@"兔子遮罩.app" isDirectory:YES];
    NSURL *temporaryURL = [previousDirectory URLByAppendingPathComponent:
        [NSString stringWithFormat:@".previous-%@.app", NSUUID.UUID.UUIDString] isDirectory:YES];
    if (![self runDittoWithArguments:@[self.installedApplicationURL.path, temporaryURL.path]
                               code:RMUpdateErrorFileIO
                           failure:@"无法保存当前版本的回退备份"
                             error:&localError]) {
        if (error) {
            *error = localError;
        }
        return NO;
    }
    RMRemoveItemIfExists(backupURL);
    if (![fileManager moveItemAtURL:temporaryURL toURL:backupURL error:&localError]) {
        RMRemoveItemIfExists(temporaryURL);
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorFileIO,
                [NSString stringWithFormat:@"无法完成回退备份：%@", localError.localizedDescription]);
        }
        return NO;
    }
    return YES;
}

- (BOOL)writeJSONObject:(NSDictionary *)object toURL:(NSURL *)url error:(NSError **)error {
    NSURL *directory = [url URLByDeletingLastPathComponent];
    NSFileManager *fileManager = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if ([fileManager fileExistsAtPath:directory.path isDirectory:&isDirectory]) {
        if (!isDirectory) {
            if (error) {
                *error = RMUpdateControllerError(RMUpdateErrorFileIO, @"更新目录不是文件夹");
            }
            return NO;
        }
    } else {
        NSError *directoryError = nil;
        if (![fileManager createDirectoryAtURL:directory
                   withIntermediateDirectories:YES
                                    attributes:@{NSFilePosixPermissions: @(0700)}
                                         error:&directoryError]) {
            if (error) {
                *error = RMUpdateControllerError(RMUpdateErrorFileIO,
                    [NSString stringWithFormat:@"无法创建更新目录：%@", directoryError.localizedDescription]);
            }
            return NO;
        }
    }
    NSError *jsonError = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted error:&jsonError];
    if (!data) {
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorFileIO,
                [NSString stringWithFormat:@"无法生成更新状态：%@", jsonError.localizedDescription]);
        }
        return NO;
    }
    NSError *writeError = nil;
    if (![data writeToURL:url options:NSDataWritingAtomic error:&writeError]) {
        if (error) {
            *error = RMUpdateControllerError(RMUpdateErrorFileIO,
                [NSString stringWithFormat:@"无法写入更新状态：%@", writeError.localizedDescription]);
        }
        return NO;
    }
    chmod(url.path.fileSystemRepresentation, 0600);
    return YES;
}

- (void)startHandoffSupervisionTimer {
    [self.handoffTimer invalidate];
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *unused) {
        (void)unused;
        [weakSelf pollHandoff];
    }];
    timer.tolerance = 0.02;
    self.handoffTimer = timer;
}

- (void)pollHandoff {
    if (!self.waitingForHandoffChild || self.handoffToken.length == 0 || !self.transitionActive) {
        [self.handoffTimer invalidate];
        self.handoffTimer = nil;
        return;
    }
    if ([NSDate date].timeIntervalSinceReferenceDate >= self.handoffDeadline) {
        [self failHandoffWithReason:@"新版本未在时限内完成启动确认"];
        return;
    }
    NSRunningApplication *child = self.handoffChild;
    if (!child) {
        return;
    }
    if (child.isTerminated) {
        [self failHandoffWithReason:@"新版本在确认启动前退出"];
        return;
    }
    NSDictionary *acknowledgement = RMReadJSONDictionary(self.handoffAckURL);
    NSNumber *build = acknowledgement[@"build"];
    NSNumber *processIdentifier = acknowledgement[@"pid"];
    if (![acknowledgement[@"token"] isKindOfClass:[NSString class]] ||
        ![acknowledgement[@"token"] isEqualToString:self.handoffToken] ||
        ![build isKindOfClass:[NSNumber class]] || build.integerValue != self.handoffTargetBuild ||
        ![processIdentifier isKindOfClass:[NSNumber class]] ||
        processIdentifier.intValue != child.processIdentifier) {
        return;
    }

    [self.handoffTimer invalidate];
    self.handoffTimer = nil;
    self.waitingForHandoffChild = NO;
    self.availableManifest = nil;
    self.availableVersion = nil;
    [self updateStatusText:[NSString stringWithFormat:@"已切换到版本 %@", self.handoffTargetVersion]];
    if ([self.delegate respondsToSelector:@selector(updateControllerDidHandOffToNewVersion:)]) {
        [self.delegate updateControllerDidHandOffToNewVersion:self];
    } else {
        [NSApp terminate:nil];
    }
}

- (void)failHandoffWithReason:(NSString *)reason {
    if (!self.transitionActive || self.handoffToken.length == 0) {
        return;
    }
    [self.handoffTimer invalidate];
    self.handoffTimer = nil;
    self.waitingForHandoffChild = NO;
    NSRunningApplication *child = self.handoffChild;
    if (child && !child.isTerminated) {
        [child forceTerminate];
    }
    self.handoffChild = nil;
    self.handoffToken = nil;

    NSURL *candidateURL = self.handoffCandidateURL;
    NSURL *stagingRoot = self.handoffStagingRootURL;
    NSError *swapError = nil;
    BOOL rollbackSucceeded = candidateURL &&
        [RMUpdateInstaller swapInstalledApplicationAtURL:self.installedApplicationURL
                                       withCandidateURL:candidateURL
                                                error:&swapError];
    RMRemoveItemIfExists(self.handoffStateURL);
    RMRemoveItemIfExists(self.handoffAckURL);

    NSString *hiddenPrefix = [[self.installedApplicationURL.path stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@".RabbitMask-Update-"];
    if (stagingRoot && [stagingRoot.path hasPrefix:hiddenPrefix]) {
        if (rollbackSucceeded) {
            RMRemoveItemIfExists(stagingRoot);
        }
    }
    self.handoffCandidateURL = nil;
    self.handoffStagingRootURL = nil;
    self.handoffTargetVersion = nil;
    self.transitionActive = NO;

    if (self.availableManifest) {
        self.failedManifestKey = self.availableManifest.identityKey;
        [[NSUserDefaults standardUserDefaults] setObject:self.failedManifestKey forKey:RMUpdateFailedManifestDefaultsKey];
    }
    if (!rollbackSucceeded) {
        self.normalMonitoringEnabled = NO;
    }
    [self updateStatusText:[NSString stringWithFormat:@"更新失败，仍使用 %@", self.currentVersion]];
    NSString *detail = rollbackSucceeded
        ? reason
        : [NSString stringWithFormat:@"%@；回退也失败：%@", reason, swapError.localizedDescription ?: @"未知错误"];
    NSLog(@"兔子遮罩：自动更新失败，%@：%@", rollbackSucceeded ? @"已回退到当前版本" : @"无法回退", detail);
    NSError *reportedError = RMUpdateControllerError(RMUpdateErrorHandoff, detail);
    if ([self.delegate respondsToSelector:@selector(updateController:didEndUpdateAttemptWithError:)]) {
        [self.delegate updateController:self didEndUpdateAttemptWithError:reportedError];
    }
}

- (void)cleanupStaleHandoffIfPossible {
    NSDictionary *state = RMReadJSONDictionary(self.handoffStateURL);
    if (!state) {
        return;
    }
    NSNumber *supervisorPID = state[@"supervisorPID"];
    if ([supervisorPID isKindOfClass:[NSNumber class]] &&
        RMProcessIsAlive((pid_t)supervisorPID.intValue)) {
        return;
    }
    [self removeHandoffArtifactsForState:state includeStateFiles:YES];
}

- (void)scheduleSuccessfulHandoffCleanupWithState:(NSDictionary *)state attempts:(NSInteger)attempts {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RMUpdateController *strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        NSNumber *supervisorPID = state[@"supervisorPID"];
        if ([supervisorPID isKindOfClass:[NSNumber class]] &&
            RMProcessIsAlive((pid_t)supervisorPID.intValue)) {
            if (attempts > 0) {
                [strongSelf scheduleSuccessfulHandoffCleanupWithState:state attempts:attempts - 1];
            }
            return;
        }
        [strongSelf removeHandoffArtifactsForState:state includeStateFiles:YES];
    });
}

- (void)removeHandoffArtifactsForState:(NSDictionary *)state includeStateFiles:(BOOL)includeStateFiles {
    NSString *rootPath = [state[@"stagingRootPath"] isKindOfClass:[NSString class]] ? state[@"stagingRootPath"] : nil;
    NSString *hiddenPrefix = [[self.installedApplicationURL.path stringByDeletingLastPathComponent]
        stringByAppendingPathComponent:@".RabbitMask-Update-"];
    if (rootPath && [rootPath hasPrefix:hiddenPrefix] &&
        ![self.currentBundlePath hasPrefix:[rootPath stringByAppendingString:@"/"]] &&
        ![self.currentBundlePath isEqualToString:rootPath]) {
        RMRemoveItemIfExists([NSURL fileURLWithPath:rootPath isDirectory:YES]);
    }
    if (includeStateFiles) {
        NSDictionary *currentState = RMReadJSONDictionary(self.handoffStateURL);
        if (!currentState || ![currentState[@"token"] isKindOfClass:[NSString class]] ||
            ![state[@"token"] isKindOfClass:[NSString class]] ||
            [currentState[@"token"] isEqualToString:state[@"token"]]) {
            RMRemoveItemIfExists(self.handoffStateURL);
            RMRemoveItemIfExists(self.handoffAckURL);
        }
    }
}

@end
