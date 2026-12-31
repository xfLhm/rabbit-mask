#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface RMUpdateInstaller : NSObject

/// Atomically exchanges two application bundles on the same filesystem.
/// Calling it a second time with the same paths swaps them back.
+ (BOOL)swapInstalledApplicationAtURL:(NSURL *)installedURL
                        withCandidateURL:(NSURL *)candidateURL
                                 error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
