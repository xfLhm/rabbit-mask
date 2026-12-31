#import <Foundation/Foundation.h>
#import <unistd.h>
#import "RMPinStore.h"

static int failures = 0;

static void check(BOOL condition, NSString *description) {
    if (!condition) {
        failures += 1;
        fprintf(stderr, "FAIL: %s\n", description.UTF8String);
    } else {
        printf("PASS: %s\n", description.UTF8String);
    }
}

int main(void) {
    @autoreleasepool {
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:
                               [NSString stringWithFormat:@"rabbitmask-pintest-%d", getpid()]];
        NSString *configPath = [directory stringByAppendingPathComponent:@"config.json"];
        NSFileManager *fileManager = [NSFileManager defaultManager];
        [fileManager removeItemAtPath:directory error:NULL];

        RMPinStore *store = [[RMPinStore alloc] initWithConfigPath:configPath];
        check(!store.hasPIN, @"新配置没有 PIN");
        check(![RMPinStore isValidPIN:@"123"], @"3 位 PIN 无效");
        check(![RMPinStore isValidPIN:@"12a4"], @"含字母的 PIN 无效");
        check([RMPinStore isValidPIN:@"0123"], @"4 位数字 PIN 有效");
        check([[RMPinStore digitsOnly:@"a1b2c3d4e5" maxLength:4] isEqualToString:@"1234"], @"数字过滤");

        NSError *error = nil;
        check(![store savePIN:@"12a4" error:&error], @"拒绝保存非数字 PIN");
        check([store savePIN:@"1234" error:&error], @"保存 4 位 PIN");
        check(store.hasPIN, @"保存后 hasPIN 为真");

        NSData *configData = [NSData dataWithContentsOfFile:configPath];
        NSString *configText = [[NSString alloc] initWithData:configData encoding:NSUTF8StringEncoding];
        check(configText != nil && [configText rangeOfString:@"1234"].location == NSNotFound, @"配置文件不含明文 PIN");
        NSDictionary *attributes = [fileManager attributesOfItemAtPath:configPath error:NULL];
        check(([attributes[NSFilePosixPermissions] unsignedShortValue] & 0777) == 0600, @"配置文件权限为 0600");

        NSTimeInterval remaining = 0;
        check([store verifyPIN:@"1234" remainingSeconds:&remaining] == RMVerifyResultOK, @"正确 PIN 通过");
        check([store verifyPIN:@"0000" remainingSeconds:&remaining] == RMVerifyResultWrong, @"错误 PIN 被拒绝");
        check([store verifyPIN:@"1234" remainingSeconds:&remaining] == RMVerifyResultOK, @"再次正确 PIN 通过并清零错误数");
        check(store.failedAttempts == 0, @"正确 PIN 清零错误次数");

        for (int i = 0; i < 5; i++) {
            [store verifyPIN:@"9999" remainingSeconds:&remaining];
        }
        check(store.failedAttempts == 5, @"连续 5 次错误后计数为 5");
        check([store verifyPIN:@"1234" remainingSeconds:&remaining] == RMVerifyResultLocked, @"第 5 次错误后进入冷却");
        check(remaining > 1.0 && remaining <= 30.0, @"冷却剩余时间在 30 秒内");

        RMPinStore *reloaded = [[RMPinStore alloc] initWithConfigPath:configPath];
        check(reloaded.hasPIN, @"重新加载后保留 PIN");
        check([reloaded verifyPIN:@"1234" remainingSeconds:&remaining] == RMVerifyResultLocked, @"重新加载后仍处于冷却");
        check(reloaded.failedAttempts == 5, @"重新加载后保留错误次数");

        [reloaded noteSuccessfulUnlock];
        check(reloaded.failedAttempts == 0, @"指纹成功后清零 PIN 错误次数");
        check(reloaded.nextAllowedAt == 0, @"指纹成功后解除 PIN 冷却");
        RMPinStore *afterBiometric = [[RMPinStore alloc] initWithConfigPath:configPath];
        check(afterBiometric.failedAttempts == 0 && afterBiometric.nextAllowedAt == 0,
              @"指纹成功后的计数已写入配置");
        check([afterBiometric verifyPIN:@"1234" remainingSeconds:&remaining] == RMVerifyResultOK,
              @"指纹成功后原 PIN 仍有效且不再被冷却");

        check([reloaded savePIN:@"5678" error:&error], @"可以重设 PIN");
        check([reloaded verifyPIN:@"5678" remainingSeconds:&remaining] == RMVerifyResultOK, @"新 PIN 可用");
        check([reloaded verifyPIN:@"1234" remainingSeconds:&remaining] == RMVerifyResultWrong, @"旧 PIN 失效");

        #ifdef TEST_FINISH
        // 结束时清空冷却用于脚本复测
        #endif
        [fileManager removeItemAtPath:directory error:NULL];
        printf("failures=%d\n", failures);
    }
    return failures == 0 ? 0 : 1;
}
