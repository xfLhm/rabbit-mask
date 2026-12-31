#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface RMUpdateVerifier : NSObject

/// Returns the running application's designated requirement only when it is
/// backed by a certificate rather than an ad-hoc build's changing CDHash.
+ (nullable NSString *)stableDesignatedRequirementWithError:(NSError **)error;

/// Verifies the complete candidate bundle against a designated requirement
/// captured from the running, already-trusted application.
+ (BOOL)verifyApplicationAtURL:(NSURL *)applicationURL
       againstDesignatedRequirement:(NSString *)requirement
                              error:(NSError **)error;

+ (nullable NSString *)SHA256DigestOfFileAtURL:(NSURL *)url error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
