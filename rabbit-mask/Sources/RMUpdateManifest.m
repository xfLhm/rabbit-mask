#import "RMUpdateManifest.h"

NSErrorDomain const RMUpdateErrorDomain = @"local.rabbitmask.update";

static NSError *RMUpdateError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:RMUpdateErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL RMIsIntegerNumber(id value) {
    if (![value isKindOfClass:[NSNumber class]]) {
        return NO;
    }
    CFTypeID type = CFGetTypeID((__bridge CFTypeRef)value);
    return type == CFNumberGetTypeID() && !CFNumberIsFloatType((__bridge CFNumberRef)value);
}

static BOOL RMParseNumericVersion(NSString *value, NSUInteger maximumParts, NSArray<NSNumber *> * _Nullable * _Nullable parts) {
    if (![value isKindOfClass:[NSString class]] || value.length == 0 || value.length > 48) {
        return NO;
    }
    NSArray<NSString *> *components = [value componentsSeparatedByString:@"."];
    if (components.count == 0 || components.count > maximumParts) {
        return NO;
    }
    NSMutableArray<NSNumber *> *parsed = [NSMutableArray arrayWithCapacity:components.count];
    for (NSString *component in components) {
        if (component.length == 0 || component.length > 9) {
            return NO;
        }
        for (NSUInteger index = 0; index < component.length; index++) {
            unichar character = [component characterAtIndex:index];
            if (character < '0' || character > '9') {
                return NO;
            }
        }
        [parsed addObject:@(component.longLongValue)];
    }
    if (parts) {
        *parts = parsed;
    }
    return YES;
}

static NSComparisonResult RMCompareParsedVersions(NSArray<NSNumber *> *first, NSArray<NSNumber *> *second) {
    NSUInteger count = MAX(first.count, second.count);
    for (NSUInteger index = 0; index < count; index++) {
        NSInteger left = index < first.count ? first[index].integerValue : 0;
        NSInteger right = index < second.count ? second[index].integerValue : 0;
        if (left < right) {
            return NSOrderedAscending;
        }
        if (left > right) {
            return NSOrderedDescending;
        }
    }
    return NSOrderedSame;
}

@implementation RMUpdateManifest

- (instancetype)initWithSchema:(NSInteger)schema
                       version:(NSString *)version
                         build:(NSInteger)build
                      bundleID:(NSString *)bundleID
          minimumSystemVersion:(NSString *)minimumSystemVersion
                   archiveName:(NSString *)archiveName
                        sha256:(NSString *)sha256
                         notes:(NSString *)notes {
    self = [super init];
    if (self) {
        _schema = schema;
        _version = [version copy];
        _build = build;
        _bundleID = [bundleID copy];
        _minimumSystemVersion = [minimumSystemVersion copy];
        _archiveName = [archiveName copy];
        _sha256 = [sha256 copy];
        _notes = [notes copy];
    }
    return self;
}

+ (nullable instancetype)manifestWithData:(NSData *)data error:(NSError **)error {
    NSError *jsonError = nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
    if (![object isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorInvalidManifest,
                                   jsonError.localizedDescription ?: @"更新清单不是 JSON 对象");
        }
        return nil;
    }

    NSDictionary *dictionary = (NSDictionary *)object;
    NSArray<NSNumber *> *versionParts = nil;
    id version = dictionary[@"version"];
    if (![version isKindOfClass:[NSString class]] ||
        !RMParseNumericVersion(version, 3, &versionParts)) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorInvalidManifest, @"更新版本号无效");
        }
        return nil;
    }

    id schema = dictionary[@"schema"];
    if (!RMIsIntegerNumber(schema) || [schema integerValue] != 1) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorUnsupportedUpdate, @"不支持的更新清单版本");
        }
        return nil;
    }

    id build = dictionary[@"build"];
    if (!RMIsIntegerNumber(build) || [build longLongValue] <= 0 || [build longLongValue] > INT_MAX) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorInvalidManifest, @"更新 build 无效");
        }
        return nil;
    }

    id bundleID = dictionary[@"bundleID"];
    if (![bundleID isKindOfClass:[NSString class]] || [bundleID length] == 0 || [bundleID length] > 255) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorInvalidManifest, @"更新 Bundle ID 无效");
        }
        return nil;
    }

    id minimumSystemVersion = dictionary[@"minimumSystemVersion"];
    if (![minimumSystemVersion isKindOfClass:[NSString class]] ||
        !RMParseNumericVersion(minimumSystemVersion, 3, NULL)) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorInvalidManifest, @"更新最低系统版本无效");
        }
        return nil;
    }

    id archiveName = dictionary[@"archive"];
    if (![archiveName isKindOfClass:[NSString class]] ||
        ![self isSafeArchiveName:archiveName]) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorArchiveName, @"更新压缩包文件名不安全或无效");
        }
        return nil;
    }

    id sha256 = dictionary[@"sha256"];
    if (![sha256 isKindOfClass:[NSString class]] || [sha256 length] != 64) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorDigest, @"更新 SHA-256 无效");
        }
        return nil;
    }
    NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    if ([sha256 rangeOfCharacterFromSet:nonHex].location != NSNotFound) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorDigest, @"更新 SHA-256 包含非十六进制字符");
        }
        return nil;
    }

    id notes = dictionary[@"notes"];
    if (notes != nil && ![notes isKindOfClass:[NSString class]]) {
        if (error) {
            *error = RMUpdateError(RMUpdateErrorInvalidManifest, @"更新说明格式无效");
        }
        return nil;
    }

    return [[self alloc] initWithSchema:[schema integerValue]
                                version:version
                                  build:[build integerValue]
                               bundleID:bundleID
                   minimumSystemVersion:minimumSystemVersion
                            archiveName:archiveName
                                 sha256:[sha256 lowercaseString]
                                  notes:notes ?: @""];
}

+ (nullable instancetype)manifestAtURL:(NSURL *)url error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!data) {
        return nil;
    }
    return [self manifestWithData:data error:error];
}

- (BOOL)isNewerThanBuild:(NSInteger)build {
    return self.build > build;
}

- (BOOL)supportsOperatingSystemVersion:(NSOperatingSystemVersion)version {
    NSArray<NSNumber *> *required = nil;
    if (!RMParseNumericVersion(self.minimumSystemVersion, 3, &required)) {
        return NO;
    }
    NSArray<NSNumber *> *current = @[@(version.majorVersion), @(version.minorVersion), @(version.patchVersion)];
    return RMCompareParsedVersions(current, required) != NSOrderedAscending;
}

- (NSString *)identityKey {
    return [NSString stringWithFormat:@"%ld:%@", (long)self.build, self.sha256];
}

+ (NSComparisonResult)compareVersion:(NSString *)first toVersion:(NSString *)second {
    NSArray<NSNumber *> *left = nil;
    NSArray<NSNumber *> *right = nil;
    if (!RMParseNumericVersion(first, 3, &left) || !RMParseNumericVersion(second, 3, &right)) {
        return [first compare:second options:NSNumericSearch];
    }
    return RMCompareParsedVersions(left, right);
}

+ (BOOL)isSafeArchiveName:(NSString *)name {
    if (![name isKindOfClass:[NSString class]] || name.length < 5 || name.length > 160) {
        return NO;
    }
    if (![name isEqualToString:name.lastPathComponent] ||
        [name containsString:@"/"] ||
        [name containsString:@"\\"] ||
        [name hasPrefix:@"."] ||
        [name rangeOfString:@".."].location != NSNotFound) {
        return NO;
    }
    if (![[name.pathExtension lowercaseString] isEqualToString:@"zip"]) {
        return NO;
    }
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"];
    return [name rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

@end
