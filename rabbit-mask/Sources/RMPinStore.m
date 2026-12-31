#import "RMPinStore.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonCryptor.h>
#import <CommonCrypto/CommonKeyDerivation.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <stdio.h>
#import <math.h>

static NSString * const RMPinErrorDomain = @"local.rabbitmask.pin";
static const NSUInteger RMPBKDF2Iterations = 300000;

static NSError *RMPinError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:RMPinErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@interface RMPinStore ()
@property (nonatomic, copy, readwrite) NSString *configPath;
@property (nonatomic, readwrite) NSInteger failedAttempts;
@property (nonatomic, readwrite) NSTimeInterval nextAllowedAt;
@property (nonatomic, strong) NSData *salt;
@property (nonatomic, strong) NSData *hashData;
@property (nonatomic, assign) NSUInteger iterations;
@end

@implementation RMPinStore

- (instancetype)init {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    if (base.length == 0) {
        base = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    }
    NSString *dir = [base stringByAppendingPathComponent:@"RabbitMask"];
    return [self initWithConfigPath:[dir stringByAppendingPathComponent:@"config.json"]];
}

- (instancetype)initWithConfigPath:(NSString *)configPath {
    self = [super init];
    if (self) {
        _configPath = [configPath copy];
        [self loadConfig];
    }
    return self;
}

- (BOOL)hasPIN {
    return self.salt.length == 16 && self.hashData.length == 32 && self.iterations >= 100000;
}

- (void)loadConfig {
    self.salt = nil;
    self.hashData = nil;
    self.iterations = 0;
    self.failedAttempts = 0;
    self.nextAllowedAt = 0;

    NSData *data = [NSData dataWithContentsOfFile:self.configPath];
    if (!data) {
        return;
    }
    NSError *jsonError = nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if (![object isKindOfClass:[NSDictionary class]]) {
        NSLog(@"兔子遮罩：配置文件格式无效：%@", jsonError.localizedDescription ?: @"不是 JSON 对象");
        return;
    }

    NSDictionary *root = (NSDictionary *)object;
    id pinObject = root[@"pin"];
    if (![pinObject isKindOfClass:[NSDictionary class]]) {
        return;
    }
    NSDictionary *pin = (NSDictionary *)pinObject;
    id algorithm = pin[@"algorithm"];
    id iterationsObject = pin[@"iterations"];
    id saltObject = pin[@"salt"];
    id hashObject = pin[@"hash"];
    if (![algorithm isKindOfClass:[NSString class]] ||
        ![algorithm isEqualToString:@"pbkdf2-hmac-sha256"] ||
        ![iterationsObject isKindOfClass:[NSNumber class]] ||
        ![saltObject isKindOfClass:[NSString class]] ||
        ![hashObject isKindOfClass:[NSString class]]) {
        return;
    }

    NSUInteger iterations = [iterationsObject unsignedIntegerValue];
    NSData *salt = [[NSData alloc] initWithBase64EncodedString:(NSString *)saltObject options:0];
    NSData *hashData = [[NSData alloc] initWithBase64EncodedString:(NSString *)hashObject options:0];
    if (salt.length != 16 || hashData.length != 32 || iterations < 100000) {
        return;
    }

    self.salt = salt;
    self.hashData = hashData;
    self.iterations = iterations;
    self.failedAttempts = MAX((NSInteger)0, [root[@"failedAttempts"] integerValue]);
    self.nextAllowedAt = MAX((NSTimeInterval)0, [root[@"nextAllowedAt"] doubleValue]);
}

- (NSData *)deriveKeyForPIN:(NSString *)pin salt:(NSData *)salt iterations:(NSUInteger)iterations {
    if (![pin isKindOfClass:[NSString class]] || salt.length == 0 || iterations == 0) {
        return nil;
    }
    const char *utf8 = pin.UTF8String;
    if (!utf8) {
        return nil;
    }
    uint8_t derived[CC_SHA256_DIGEST_LENGTH];
    CCCryptorStatus status = CCKeyDerivationPBKDF(kCCPBKDF2,
                                                   utf8,
                                                   strlen(utf8),
                                                   salt.bytes,
                                                   salt.length,
                                                   kCCPRFHmacAlgSHA256,
                                                   (uint)iterations,
                                                   derived,
                                                   sizeof(derived));
    if (status != kCCSuccess) {
        return nil;
    }
    return [NSData dataWithBytes:derived length:sizeof(derived)];
}

- (BOOL)persistWithError:(NSError **)error {
    if (error) {
        *error = nil;
    }
    if (self.salt.length == 0 || self.hashData.length == 0) {
        if (error) {
            *error = RMPinError(2, @"没有可保存的 PIN 数据。");
        }
        return NO;
    }

    NSDictionary *root = @{
        @"version": @1,
        @"pin": @{
            @"algorithm": @"pbkdf2-hmac-sha256",
            @"iterations": @(self.iterations),
            @"salt": [self.salt base64EncodedStringWithOptions:0],
            @"hash": [self.hashData base64EncodedStringWithOptions:0],
        },
        @"failedAttempts": @(self.failedAttempts),
        @"nextAllowedAt": @(self.nextAllowedAt),
    };

    NSError *jsonError = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:root
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:&jsonError];
    if (!data) {
        if (error) {
            *error = jsonError ?: RMPinError(3, @"无法序列化配置。");
        }
        return NO;
    }

    NSString *directory = [self.configPath stringByDeletingLastPathComponent];
    NSFileManager *fileManager = [NSFileManager defaultManager];
    if (![fileManager fileExistsAtPath:directory]) {
        NSError *directoryError = nil;
        if (![fileManager createDirectoryAtPath:directory
                    withIntermediateDirectories:YES
                                     attributes:@{NSFilePosixPermissions: @(0700)}
                                          error:&directoryError]) {
            if (error) {
                *error = directoryError;
            }
            return NO;
        }
    }
    chmod(directory.fileSystemRepresentation, 0700);

    NSString *temporaryPath = [NSString stringWithFormat:@"%@.tmp.%d", self.configPath, getpid()];
    unlink(temporaryPath.fileSystemRepresentation);
    NSError *writeError = nil;
    if (![data writeToFile:temporaryPath options:0 error:&writeError]) {
        if (error) {
            *error = writeError;
        }
        return NO;
    }
    if (chmod(temporaryPath.fileSystemRepresentation, 0600) != 0) {
        int savedErrno = errno;
        unlink(temporaryPath.fileSystemRepresentation);
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                         code:savedErrno
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    [NSString stringWithFormat:@"设置配置权限失败：%s",
                                                     strerror(savedErrno)]}];
        }
        return NO;
    }

    if (rename(temporaryPath.fileSystemRepresentation, self.configPath.fileSystemRepresentation) != 0) {
        int savedErrno = errno;
        unlink(temporaryPath.fileSystemRepresentation);
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                         code:savedErrno
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                    [NSString stringWithFormat:@"保存配置失败：%s",
                                                     strerror(savedErrno)]}];
        }
        return NO;
    }
    return YES;
}

- (BOOL)savePIN:(NSString *)pin error:(NSError **)error {
    if (error) {
        *error = nil;
    }
    if (![RMPinStore isValidPIN:pin]) {
        if (error) {
            *error = RMPinError(1, @"PIN 必须是 4 位数字。");
        }
        return NO;
    }

    uint8_t saltBytes[16];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(saltBytes), saltBytes) != errSecSuccess) {
        if (error) {
            *error = RMPinError(4, @"无法生成随机盐。");
        }
        return NO;
    }
    NSData *salt = [NSData dataWithBytes:saltBytes length:sizeof(saltBytes)];
    NSData *hashData = [self deriveKeyForPIN:pin salt:salt iterations:RMPBKDF2Iterations];
    if (!hashData) {
        if (error) {
            *error = RMPinError(5, @"无法计算 PIN 哈希。");
        }
        return NO;
    }

    self.salt = salt;
    self.hashData = hashData;
    self.iterations = RMPBKDF2Iterations;
    self.failedAttempts = 0;
    self.nextAllowedAt = 0;
    return [self persistWithError:error];
}

- (RMVerifyResult)verifyPIN:(NSString *)pin remainingSeconds:(NSTimeInterval *)remainingSeconds {
    if (remainingSeconds) {
        *remainingSeconds = 0;
    }
    if (!self.hasPIN) {
        return RMVerifyResultWrong;
    }

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now < self.nextAllowedAt) {
        if (remainingSeconds) {
            *remainingSeconds = self.nextAllowedAt - now;
        }
        return RMVerifyResultLocked;
    }

    NSData *candidate = [self deriveKeyForPIN:pin salt:self.salt iterations:self.iterations];
    if (candidate.length == self.hashData.length) {
        const uint8_t *candidateBytes = candidate.bytes;
        const uint8_t *storedBytes = self.hashData.bytes;
        uint8_t difference = 0;
        for (NSUInteger i = 0; i < candidate.length; i++) {
            difference |= (uint8_t)(candidateBytes[i] ^ storedBytes[i]);
        }
        if (difference == 0) {
            self.failedAttempts = 0;
            self.nextAllowedAt = 0;
            [self persistWithError:NULL];
            return RMVerifyResultOK;
        }
    }

    self.failedAttempts += 1;
    if (self.failedAttempts >= 5) {
        double delay = 30.0 * pow(2.0, (double)(self.failedAttempts - 5));
        if (delay > 300.0) {
            delay = 300.0;
        }
        self.nextAllowedAt = now + delay;
        if (remainingSeconds) {
            *remainingSeconds = delay;
        }
    }
    [self persistWithError:NULL];
    return RMVerifyResultWrong;
}

- (void)noteSuccessfulUnlock {
    if (!self.hasPIN || (self.failedAttempts == 0 && self.nextAllowedAt <= 0)) {
        return;
    }
    self.failedAttempts = 0;
    self.nextAllowedAt = 0;
    [self persistWithError:NULL];
}

- (NSTimeInterval)remainingCooldown {
    NSTimeInterval remaining = self.nextAllowedAt - NSDate.date.timeIntervalSince1970;
    return remaining > 0 ? remaining : 0;
}

+ (BOOL)isValidPIN:(NSString *)pin {
    if (![pin isKindOfClass:[NSString class]] || pin.length != 4) {
        return NO;
    }
    for (NSUInteger i = 0; i < pin.length; i++) {
        unichar c = [pin characterAtIndex:i];
        if (c < '0' || c > '9') {
            return NO;
        }
    }
    return YES;
}

+ (NSString *)digitsOnly:(NSString *)text maxLength:(NSUInteger)maxLength {
    if (![text isKindOfClass:[NSString class]]) {
        return @"";
    }
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < text.length && out.length < maxLength; i++) {
        unichar c = [text characterAtIndex:i];
        if (c >= '0' && c <= '9') {
            [out appendFormat:@"%C", c];
        }
    }
    return [out copy];
}

@end
