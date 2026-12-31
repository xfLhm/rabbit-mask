#import <Foundation/Foundation.h>
#import <stdlib.h>
#import <unistd.h>
#import "RMUpdateManifest.h"
#import "RMUpdateVerifier.h"
#import "RMUpdateInstaller.h"
#import "RMUpdateController.h"

static int failures = 0;

static void check(BOOL condition, NSString *description) {
    if (!condition) {
        failures += 1;
        fprintf(stderr, "FAIL: %s\n", description.UTF8String);
    } else {
        printf("PASS: %s\n", description.UTF8String);
    }
}

static NSData *manifestData(NSDictionary *overrides) {
    NSMutableDictionary *manifest = [@{
        @"schema": @1,
        @"version": @"0.3.1",
        @"build": @7,
        @"bundleID": @"local.rabbitmask",
        @"minimumSystemVersion": @"14.0",
        @"archive": @"RabbitMask-0.3.1-7.zip",
        @"sha256": @"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
        @"notes": @"测试更新",
    } mutableCopy];
    [manifest addEntriesFromDictionary:overrides];
    return [NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL];
}

static BOOL runTool(NSString *path, NSArray<NSString *> *arguments) {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = arguments;
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        return NO;
    }
    [task waitUntilExit];
    return task.terminationStatus == 0;
}

int main(void) {
    @autoreleasepool {
        NSError *error = nil;
        RMUpdateManifest *manifest = [RMUpdateManifest manifestWithData:manifestData(@{}) error:&error];
        check(manifest != nil, @"有效的本地更新清单可以解析");
        check(manifest.build == 7 && [manifest.version isEqualToString:@"0.3.1"], @"保留版本和 build");
        check([manifest.bundleID isEqualToString:@"local.rabbitmask"], @"保留 Bundle ID");
        check([manifest isNewerThanBuild:6], @"更高 build 被视为新版本");
        check(![manifest isNewerThanBuild:7] && ![manifest isNewerThanBuild:8], @"相同或更低版本不会升级");
        check([manifest supportsOperatingSystemVersion:(NSOperatingSystemVersion){14, 0, 0}], @"支持最低系统版本");
        check(![manifest supportsOperatingSystemVersion:(NSOperatingSystemVersion){13, 9, 9}], @"拒绝过旧的系统");
        check([[manifest identityKey] isEqualToString:
               @"7:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"],
              @"清单身份由 build 与摘要组成");
        check([RMUpdateManifest compareVersion:@"0.3.0" toVersion:@"0.2.9"] == NSOrderedDescending, @"版本比较按数字而非字符串");
        check([RMUpdateManifest compareVersion:@"1.0" toVersion:@"1.0.0"] == NSOrderedSame, @"补零版本相等");

        NSArray *badOverrides = @[
            @{@"schema": @2},
            @{@"build": @0},
            @{@"build": @7.5},
            @{@"version": @"0.3.x"},
            @{@"minimumSystemVersion": @"14.x"},
            @{@"archive": @"../RabbitMask.zip"},
            @{@"archive": @"sub/RabbitMask.zip"},
            @{@"archive": @".RabbitMask.zip"},
            @{@"archive": @"RabbitMask.dmg"},
            @{@"sha256": @"abc"},
            @{@"sha256": @"g123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"},
            @{@"bundleID": @""},
            @{@"notes": @123},
        ];
        for (NSDictionary *override in badOverrides) {
            error = nil;
            check([RMUpdateManifest manifestWithData:manifestData(override) error:&error] == nil && error != nil,
                  [NSString stringWithFormat:@"拒绝无效清单字段：%@", override]);
        }
        check(![RMUpdateManifest manifestWithData:[@"not json" dataUsingEncoding:NSUTF8StringEncoding] error:&error] &&
              error != nil, @"拒绝非 JSON 清单");
        check(![RMUpdateManifest isSafeArchiveName:@"RabbitMask 0.3.1.zip"], @"压缩包名只允许安全 ASCII 字符");
        check([RMUpdateManifest isSafeArchiveName:@"RabbitMask-0.3.1-7.zip"], @"接受正式压缩包文件名");

        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"rabbitmask-update-test-%d", getpid()]];
        NSFileManager *fileManager = [NSFileManager defaultManager];
        [fileManager removeItemAtPath:directory error:NULL];
        [fileManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];

        NSString *digestPath = [directory stringByAppendingPathComponent:@"digest.txt"];
        [[@"abc" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:digestPath atomically:YES];
        NSString *digest = [RMUpdateVerifier SHA256DigestOfFileAtURL:[NSURL fileURLWithPath:digestPath] error:&error];
        check([digest isEqualToString:@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"],
              @"SHA-256 与标准测试向量一致");
        error = nil;
        check([RMUpdateVerifier SHA256DigestOfFileAtURL:[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"missing"]]
                                                 error:&error] == nil && error != nil,
              @"缺失的更新包会返回错误");

        error = nil;
        NSString *adHocRequirement = [RMUpdateVerifier stableDesignatedRequirementWithError:&error];
        check(adHocRequirement == nil && error != nil, @"ad-hoc 测试程序不能启用自动更新");

        RMUpdateController *updateController = [[RMUpdateController alloc] init];
        check([updateController.feedDirectoryURL isKindOfClass:[NSURL class]] &&
              [updateController.feedDirectoryURL.lastPathComponent isEqualToString:@"Updates"],
              @"更新控制器初始化时得到本机 Updates 目录 URL");
        check([RMUpdateController validatedHandoffTokenForCurrentProcess] == nil,
              @"普通启动不会误认为自己是更新交接进程");

        NSString *installed = [directory stringByAppendingPathComponent:@"Installed.app"];
        NSString *candidate = [directory stringByAppendingPathComponent:@".RabbitMask-Update-test.app"];
        [fileManager createDirectoryAtPath:installed withIntermediateDirectories:YES attributes:nil error:NULL];
        [fileManager createDirectoryAtPath:candidate withIntermediateDirectories:YES attributes:nil error:NULL];
        [[@"old" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[installed stringByAppendingPathComponent:@"marker.txt"] atomically:YES];
        [[@"new" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[candidate stringByAppendingPathComponent:@"marker.txt"] atomically:YES];
        error = nil;
        BOOL swapped = [RMUpdateInstaller swapInstalledApplicationAtURL:[NSURL fileURLWithPath:installed]
                                                     withCandidateURL:[NSURL fileURLWithPath:candidate]
                                                              error:&error];
        NSString *installedMarker = [NSString stringWithContentsOfFile:[installed stringByAppendingPathComponent:@"marker.txt"]
                                                             encoding:NSUTF8StringEncoding error:NULL];
        NSString *candidateMarker = [NSString stringWithContentsOfFile:[candidate stringByAppendingPathComponent:@"marker.txt"]
                                                             encoding:NSUTF8StringEncoding error:NULL];
        check(swapped && [installedMarker isEqualToString:@"new"] && [candidateMarker isEqualToString:@"old"],
              @"原子交换把新版本放到安装路径并把旧版本留在回退路径");
        swapped = [RMUpdateInstaller swapInstalledApplicationAtURL:[NSURL fileURLWithPath:installed]
                                                 withCandidateURL:[NSURL fileURLWithPath:candidate]
                                                          error:&error];
        installedMarker = [NSString stringWithContentsOfFile:[installed stringByAppendingPathComponent:@"marker.txt"]
                                                   encoding:NSUTF8StringEncoding error:NULL];
        check(swapped && [installedMarker isEqualToString:@"old"], @"再次交换可恢复旧版本");
        error = nil;
        check(![RMUpdateInstaller swapInstalledApplicationAtURL:[NSURL fileURLWithPath:installed]
                                              withCandidateURL:[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"missing.app"]]
                                                       error:&error] && error != nil,
              @"候选版本缺失时拒绝交换");

        const char *fixture = getenv("RABBITMASK_SIGNED_FIXTURE");
        const char *requirementPath = getenv("RABBITMASK_EXPECTED_REQUIREMENT");
        if (fixture && requirementPath) {
            NSString *requirement = [[NSString stringWithContentsOfFile:[NSString stringWithUTF8String:requirementPath]
                                                               encoding:NSUTF8StringEncoding error:NULL]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSURL *fixtureURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:fixture]];
            error = nil;
            check(requirement.length > 0 &&
                  [RMUpdateVerifier verifyApplicationAtURL:fixtureURL againstDesignatedRequirement:requirement error:&error],
                  @"固定签名的正式构建通过当前 requirement 验证");

            NSURL *tamperedURL = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"Tampered.app"]];
            [fileManager removeItemAtURL:tamperedURL error:NULL];
            BOOL copied = [fileManager copyItemAtURL:fixtureURL toURL:tamperedURL error:&error];
            NSURL *markURL = [tamperedURL URLByAppendingPathComponent:@"Contents/Resources/RabbitMark.png"];
            NSFileHandle *handle = [NSFileHandle fileHandleForWritingToURL:markURL error:NULL];
            [handle seekToEndOfFile];
            [handle writeData:[@"tamper" dataUsingEncoding:NSUTF8StringEncoding]];
            [handle closeFile];
            error = nil;
            check(copied && ![RMUpdateVerifier verifyApplicationAtURL:tamperedURL
                                              againstDesignatedRequirement:requirement error:&error] && error != nil,
                  @"篡改资源后的候选应用被签名验证拒绝");
            check(runTool(@"/usr/bin/codesign", @[@"--force", @"--sign", @"-", tamperedURL.path]),
                  @"可对临时副本重新做 ad-hoc 签名用于反向测试");
            error = nil;
            check(![RMUpdateVerifier verifyApplicationAtURL:tamperedURL
                                  againstDesignatedRequirement:requirement error:&error] && error != nil,
                  @"ad-hoc 签名的候选应用无法冒充固定签名身份");
        } else {
            printf("SKIP: 未提供固定签名构建夹具，跳过真实签名反向测试\n");
        }

        [fileManager removeItemAtPath:directory error:NULL];
        printf("failures=%d\n", failures);
    }
    return failures == 0 ? 0 : 1;
}
