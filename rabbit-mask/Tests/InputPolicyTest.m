#import <Foundation/Foundation.h>
#import "RMInputPolicy.h"

static int failures = 0;

static void check(BOOL condition, NSString *description) {
    if (!condition) {
        failures += 1;
        fprintf(stderr, "FAIL: %s\n", description.UTF8String);
    } else {
        printf("PASS: %s\n", description.UTF8String);
    }
}

static RMInputDisposition decide(RMCoverInputMode mode, CGEventType type,
                                 CGEventFlags flags, CGKeyCode keycode) {
    return RMInputDispositionForEvent(mode, type, flags, keycode);
}

int main(void) {
    @autoreleasepool {
        check(!RMInputModeAllowsPointer(RMCoverInputModeBlocked),
              @"结束遮挡或状态未知时不放行鼠标");
        check(RMInputModeAllowsPointer(RMCoverInputModePINOnly),
              @"PIN 界面允许操作遮罩控件");
        check(RMInputModeAllowsPointer(RMCoverInputModeBiometricReady),
              @"指纹待命界面允许点击指纹控件");
        check(RMInputModeAllowsPointer(RMCoverInputModeBiometricActive),
              @"系统指纹阶段允许点击系统面板");

        RMCoverInputMode interactiveModes[] = {
            RMCoverInputModePINOnly,
            RMCoverInputModeBiometricReady,
            RMCoverInputModeBiometricActive,
        };
        for (size_t i = 0; i < sizeof(interactiveModes) / sizeof(interactiveModes[0]); i++) {
            RMCoverInputMode mode = interactiveModes[i];
            check(decide(mode, kCGEventLeftMouseDown, 0, 0) == RMInputDispositionPassThrough,
                  @"左键按下只交给最上层遮罩或系统面板");
            check(decide(mode, kCGEventLeftMouseUp, 0, 0) == RMInputDispositionPassThrough,
                  @"左键抬起只交给最上层遮罩或系统面板");
            check(decide(mode, kCGEventLeftMouseDragged, 0, 0) == RMInputDispositionBlock,
                  @"左键拖动始终拦截");
            check(decide(mode, kCGEventRightMouseDown, 0, 0) == RMInputDispositionBlock,
                  @"右键始终拦截");
            check(decide(mode, kCGEventOtherMouseDown, 0, 0) == RMInputDispositionBlock,
                  @"其他鼠标键始终拦截");
            check(decide(mode, kCGEventScrollWheel, 0, 0) == RMInputDispositionBlock,
                  @"滚轮始终拦截");
        }

        check(decide(RMCoverInputModeBlocked, kCGEventLeftMouseDown, 0, 0) == RMInputDispositionBlock,
              @"遮挡未就绪时左键也不放行");

        CGKeyCode digits[] = {29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92};
        for (size_t i = 0; i < sizeof(digits) / sizeof(digits[0]); i++) {
            check(decide(RMCoverInputModePINOnly, kCGEventKeyDown, 0, digits[i]) ==
                      RMInputDispositionDeliverToCover,
                  @"主键盘和数字小键盘数字由遮罩直接消费");
            check(decide(RMCoverInputModeBiometricReady, kCGEventKeyDown, 0, digits[i]) ==
                      RMInputDispositionDeliverToCover,
                  @"指纹待命时数字仍直接交给遮罩并作为 PIN");
        }

        CGKeyCode pinControlKeys[] = {51, 117, 53, 49, 36, 76};
        for (size_t i = 0; i < sizeof(pinControlKeys) / sizeof(pinControlKeys[0]); i++) {
            check(decide(RMCoverInputModePINOnly, kCGEventKeyDown, 0, pinControlKeys[i]) ==
                      RMInputDispositionDeliverToCover,
                  @"PIN 控制键直接交给遮罩而不依赖焦点");
            check(decide(RMCoverInputModePINOnly, kCGEventKeyUp, 0, pinControlKeys[i]) ==
                      RMInputDispositionDeliverToCover,
                  @"PIN 控制键抬起同样不泄漏给下层应用");
            check(decide(RMCoverInputModeBiometricReady, kCGEventKeyDown, 0, pinControlKeys[i]) ==
                      RMInputDispositionDeliverToCover,
                  @"指纹待命仍可输入 PIN 或按空格");
            check(decide(RMCoverInputModeBiometricReady, kCGEventKeyUp, 0, pinControlKeys[i]) ==
                      RMInputDispositionDeliverToCover,
                  @"指纹待命在空格抬起时由遮罩发起一次验证");
        }

        check(decide(RMCoverInputModeBiometricActive, kCGEventKeyDown, 0, 53) ==
                  RMInputDispositionDeliverToCover,
              @"系统指纹阶段 Esc 由遮罩自身处理，面板消失时也能退出");
        check(decide(RMCoverInputModeBiometricActive, kCGEventKeyUp, 0, 53) ==
                  RMInputDispositionDeliverToCover,
              @"系统指纹阶段 Esc 抬起不会送给下层应用");
        check(decide(RMCoverInputModeBiometricActive, kCGEventKeyDown, 0, 18) ==
                  RMInputDispositionBlock,
              @"系统指纹阶段不把 PIN 数字传给其他进程");
        check(decide(RMCoverInputModeBiometricActive, kCGEventKeyDown, 0, 49) ==
                  RMInputDispositionBlock,
              @"系统指纹阶段空格不会重复触发验证或误按系统按钮");
        check(decide(RMCoverInputModeBiometricActive, kCGEventKeyDown, 0, 36) ==
                  RMInputDispositionBlock,
              @"系统指纹阶段回车不会误按系统按钮");
        check(decide(RMCoverInputModeBiometricActive, kCGEventKeyDown, 0, 51) ==
                  RMInputDispositionBlock,
              @"系统指纹阶段删除键不会泄漏给下层应用");

        check(decide(RMCoverInputModePINOnly, kCGEventKeyDown, kCGEventFlagMaskCommand, 18) ==
                  RMInputDispositionBlock,
              @"带 Command 修饰键的数字不进入 PIN");
        check(decide(RMCoverInputModePINOnly, kCGEventKeyDown, kCGEventFlagMaskShift, 18) ==
                  RMInputDispositionBlock,
              @"带 Shift 修饰键的数字不进入 PIN");
        check(decide(RMCoverInputModeBiometricReady, kCGEventKeyDown, kCGEventFlagMaskControl, 49) ==
                  RMInputDispositionBlock,
              @"带 Control 修饰键的空格不触发 Touch ID");
        check(decide(RMCoverInputModeBiometricReady, kCGEventKeyDown, kCGEventFlagMaskAlternate, 53) ==
                  RMInputDispositionBlock,
              @"带 Option 修饰键的 Esc 不被当作退出指纹");
        check(decide(RMCoverInputModePINOnly, kCGEventKeyDown, 0, 0) ==
                  RMInputDispositionBlock,
              @"普通字母键始终不进入遮罩");
        check(decide(RMCoverInputModeBiometricReady, kCGEventKeyDown, 0, 0) ==
                  RMInputDispositionBlock,
              @"指纹待命不接受非解锁键");
        check(decide(RMCoverInputModePINOnly, kCGEventKeyDown, 0, 53) ==
                  RMInputDispositionDeliverToCover,
              @"Esc 在 PIN 界面只用于清空当前输入，仍由遮罩消费");
        check(decide(RMCoverInputModeBlocked, kCGEventKeyDown, 0, 18) ==
                  RMInputDispositionBlock,
              @"状态未知时任何数字都被拦截");
        check(decide(RMCoverInputModePINOnly, kCGEventFlagsChanged, 0, 56) ==
                  RMInputDispositionBlock,
              @"修饰键变化事件始终拦截");

        printf("failures=%d\n", failures);
    }
    return failures == 0 ? 0 : 1;
}
