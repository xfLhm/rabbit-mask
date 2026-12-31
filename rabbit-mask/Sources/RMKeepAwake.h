#import <Foundation/Foundation.h>

@interface RMKeepAwake : NSObject

@property (nonatomic, readonly, getter=isActive) BOOL active;

- (BOOL)start;
- (void)stop;

@end
