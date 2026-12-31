#import <Cocoa/Cocoa.h>
#import "RMAppDelegate.h"

static RMAppDelegate *gDelegate = nil;

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        gDelegate = [[RMAppDelegate alloc] init];
        app.delegate = gDelegate;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app run];
    }
    return 0;
}
