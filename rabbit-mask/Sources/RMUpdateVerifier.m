#import "RMUpdateVerifier.h"
#import "RMUpdateManifest.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <errno.h>
#import <stdio.h>
#import <string.h>

static NSError *RMVerifierError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:RMUpdateErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSString *RMDescribeOSStatus(OSStatus status) {
    CFStringRef message = SecCopyErrorMessageString(status, NULL);
    if (message) {
        return CFBridgingRelease(message);
    }
    return [NSString stringWithFormat:@"Security 错误 %d", (int)status];
}

@implementation RMUpdateVerifier

+ (nullable NSString *)stableDesignatedRequirementWithError:(NSError **)error {
    SecCodeRef code = NULL;
    OSStatus status = SecCodeCopySelf(kSecCSDefaultFlags, &code);
    if (status != errSecSuccess) {
        if (error) {
            *error = RMVerifierError(RMUpdateErrorSignature,
                                     [NSString stringWithFormat:@"无法读取当前应用签名：%@", RMDescribeOSStatus(status)]);
        }
        return nil;
    }

    SecRequirementRef requirement = NULL;
    status = SecCodeCopyDesignatedRequirement((SecStaticCodeRef)code, kSecCSDefaultFlags, &requirement);
    CFRelease(code);
    if (status != errSecSuccess || requirement == NULL) {
        if (requirement) {
            CFRelease(requirement);
        }
        if (error) {
            *error = RMVerifierError(RMUpdateErrorSignature,
                                     [NSString stringWithFormat:@"无法读取 designated requirement：%@", RMDescribeOSStatus(status)]);
        }
        return nil;
    }

    CFStringRef requirementString = NULL;
    status = SecRequirementCopyString(requirement, kSecCSDefaultFlags, &requirementString);
    CFRelease(requirement);
    if (status != errSecSuccess || requirementString == NULL) {
        if (requirementString) {
            CFRelease(requirementString);
        }
        if (error) {
            *error = RMVerifierError(RMUpdateErrorSignature,
                                     [NSString stringWithFormat:@"无法序列化 designated requirement：%@", RMDescribeOSStatus(status)]);
        }
        return nil;
    }

    NSString *string = CFBridgingRelease(requirementString);
    BOOL hasCertificate = [string rangeOfString:@"certificate"].location != NSNotFound;
    BOOL dependsOnCDHash = [string rangeOfString:@"cdhash"].location != NSNotFound;
    if (!hasCertificate || dependsOnCDHash) {
        if (error) {
            *error = RMVerifierError(RMUpdateErrorUnsupportedUpdate,
                                     @"当前应用是 ad-hoc 签名，权限和更新会绑定到单次构建；请先迁移到固定签名版本");
        }
        return nil;
    }
    return string;
}

+ (BOOL)verifyApplicationAtURL:(NSURL *)applicationURL
       againstDesignatedRequirement:(NSString *)requirement
                              error:(NSError **)error {
    if (requirement.length == 0 || applicationURL.path.length == 0) {
        if (error) {
            *error = RMVerifierError(RMUpdateErrorSignature, @"缺少候选应用或签名要求");
        }
        return NO;
    }

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/codesign"];
    task.arguments = @[@"--verify", @"--deep", @"--strict",
                       [@"-R=" stringByAppendingString:requirement],
                       applicationURL.path];
    NSPipe *errorPipe = [NSPipe pipe];
    task.standardError = errorPipe;
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        if (error) {
            *error = RMVerifierError(RMUpdateErrorSignature,
                                     [NSString stringWithFormat:@"无法运行 codesign：%@", launchError.localizedDescription]);
        }
        return NO;
    }
    NSData *errorData = [errorPipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        NSString *detail = [[NSString alloc] initWithData:errorData encoding:NSUTF8StringEncoding];
        detail = [detail stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (error) {
            *error = RMVerifierError(RMUpdateErrorSignature,
                                     detail.length > 0 ? detail : @"候选应用未通过签名验证");
        }
        return NO;
    }
    return YES;
}

+ (nullable NSString *)SHA256DigestOfFileAtURL:(NSURL *)url error:(NSError **)error {
    FILE *file = fopen(url.fileSystemRepresentation, "rb");
    if (!file) {
        if (error) {
            *error = RMVerifierError(RMUpdateErrorFileIO,
                                     [NSString stringWithFormat:@"无法读取更新包：%s", strerror(errno)]);
        }
        return nil;
    }
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    unsigned char buffer[64 * 1024];
    size_t count = 0;
    BOOL failed = NO;
    while ((count = fread(buffer, 1, sizeof(buffer), file)) > 0) {
        CC_SHA256_Update(&context, buffer, (CC_LONG)count);
    }
    if (ferror(file)) {
        failed = YES;
    }
    fclose(file);
    if (failed) {
        if (error) {
            *error = RMVerifierError(RMUpdateErrorFileIO, @"读取更新包时发生 I/O 错误");
        }
        return nil;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA256_DIGEST_LENGTH; index++) {
        [hex appendFormat:@"%02x", digest[index]];
    }
    return hex;
}

@end
