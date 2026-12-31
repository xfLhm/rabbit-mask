#import "RMUpdateInstaller.h"
#import "RMUpdateManifest.h"
#import <errno.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/stdio.h>

static NSError *RMInstallerError(NSString *message) {
    return [NSError errorWithDomain:RMUpdateErrorDomain
                               code:RMUpdateErrorSwap
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation RMUpdateInstaller

+ (BOOL)swapInstalledApplicationAtURL:(NSURL *)installedURL
                        withCandidateURL:(NSURL *)candidateURL
                                 error:(NSError **)error {
    NSURL *installed = [installedURL URLByStandardizingPath];
    NSURL *candidate = [candidateURL URLByStandardizingPath];
    if (!installed || !candidate || [installed.path isEqualToString:candidate.path]) {
        if (error) {
            *error = RMInstallerError(@"应用交换路径无效");
        }
        return NO;
    }

    NSFileManager *fileManager = [NSFileManager defaultManager];
    BOOL installedIsDirectory = NO;
    BOOL candidateIsDirectory = NO;
    if (![fileManager fileExistsAtPath:installed.path isDirectory:&installedIsDirectory] || !installedIsDirectory ||
        ![fileManager fileExistsAtPath:candidate.path isDirectory:&candidateIsDirectory] || !candidateIsDirectory) {
        if (error) {
            *error = RMInstallerError(@"应用或候选版本不存在");
        }
        return NO;
    }

    id installedSymlink = nil;
    id candidateSymlink = nil;
    if (![installed getResourceValue:&installedSymlink forKey:NSURLIsSymbolicLinkKey error:NULL] ||
        ![candidate getResourceValue:&candidateSymlink forKey:NSURLIsSymbolicLinkKey error:NULL] ||
        [installedSymlink boolValue] || [candidateSymlink boolValue]) {
        if (error) {
            *error = RMInstallerError(@"应用或候选版本是符号链接，拒绝交换");
        }
        return NO;
    }

    struct stat installedStat;
    struct stat candidateStat;
    if (stat(installed.path.fileSystemRepresentation, &installedStat) != 0 ||
        stat(candidate.path.fileSystemRepresentation, &candidateStat) != 0) {
        if (error) {
            *error = RMInstallerError([NSString stringWithFormat:@"无法检查应用目录：%s", strerror(errno)]);
        }
        return NO;
    }
    if (installedStat.st_dev != candidateStat.st_dev) {
        if (error) {
            *error = RMInstallerError(@"应用和候选版本不在同一文件系统，无法原子交换");
        }
        return NO;
    }

    if (renamex_np(candidate.path.fileSystemRepresentation,
                   installed.path.fileSystemRepresentation,
                   RENAME_SWAP) != 0) {
        if (error) {
            *error = RMInstallerError([NSString stringWithFormat:@"无法原子切换应用：%s", strerror(errno)]);
        }
        return NO;
    }
    return YES;
}

@end
