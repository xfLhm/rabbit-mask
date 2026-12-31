#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const RMUpdateErrorDomain;

typedef NS_ENUM(NSInteger, RMUpdateErrorCode) {
    RMUpdateErrorInvalidManifest = 1,
    RMUpdateErrorUnsupportedUpdate,
    RMUpdateErrorArchiveName,
    RMUpdateErrorDigest,
    RMUpdateErrorFileIO,
    RMUpdateErrorSignature,
    RMUpdateErrorBundleMetadata,
    RMUpdateErrorStaging,
    RMUpdateErrorSwap,
    RMUpdateErrorHandoff,
};

/// Parsed metadata from the local update feed. The manifest is untrusted input;
/// executable code is trusted only after RMUpdateVerifier checks its signature.
@interface RMUpdateManifest : NSObject

@property (nonatomic, readonly) NSInteger schema;
@property (nonatomic, readonly, copy) NSString *version;
@property (nonatomic, readonly) NSInteger build;
@property (nonatomic, readonly, copy) NSString *bundleID;
@property (nonatomic, readonly, copy) NSString *minimumSystemVersion;
@property (nonatomic, readonly, copy) NSString *archiveName;
@property (nonatomic, readonly, copy) NSString *sha256;
@property (nonatomic, readonly, copy) NSString *notes;

- (instancetype)init NS_UNAVAILABLE;

+ (nullable instancetype)manifestWithData:(NSData *)data error:(NSError **)error;
+ (nullable instancetype)manifestAtURL:(NSURL *)url error:(NSError **)error;

- (BOOL)isNewerThanBuild:(NSInteger)build;
- (BOOL)supportsOperatingSystemVersion:(NSOperatingSystemVersion)version;
- (NSString *)identityKey;

+ (NSComparisonResult)compareVersion:(NSString *)first toVersion:(NSString *)second;
+ (BOOL)isSafeArchiveName:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
