#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, RMVerifyResult) {
    RMVerifyResultOK = 0,
    RMVerifyResultWrong,
    RMVerifyResultLocked,
};

@interface RMPinStore : NSObject

@property (nonatomic, copy, readonly) NSString *configPath;
@property (nonatomic, readonly) BOOL hasPIN;
@property (nonatomic, readonly) NSInteger failedAttempts;
@property (nonatomic, readonly) NSTimeInterval nextAllowedAt;

- (instancetype)init;
- (instancetype)initWithConfigPath:(NSString *)configPath;

- (BOOL)savePIN:(NSString *)pin error:(NSError **)error;
- (RMVerifyResult)verifyPIN:(NSString *)pin remainingSeconds:(NSTimeInterval *)remainingSeconds;
- (void)noteSuccessfulUnlock;
- (NSTimeInterval)remainingCooldown;

+ (BOOL)isValidPIN:(NSString *)pin;
+ (NSString *)digitsOnly:(NSString *)text maxLength:(NSUInteger)maxLength;

@end
