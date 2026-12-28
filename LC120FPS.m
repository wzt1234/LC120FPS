#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// LC120FPS: force CADisplayLink to request highest refresh rate (120Hz on ProMotion)
// and answer CADisableMinimumFrameDurationOnPhone=YES so QuartzCore does not clamp to 60.

static IMP origPreferredFrameRateRangeSetter = NULL;
static IMP origPreferredFramesPerSecondSetter = NULL;
static IMP origInfoDictionary = NULL;

static void swizzled_setPreferredFrameRateRange(id self, SEL _cmd, CAFrameRateRange range) {
    NSInteger maxFPS = UIScreen.mainScreen.maximumFramesPerSecond;
    if (maxFPS > 60) {
        range.minimum = 30;
        range.preferred = maxFPS;
        range.maximum = maxFPS;
    }
    ((void (*)(id, SEL, CAFrameRateRange))origPreferredFrameRateRangeSetter)(self, _cmd, range);
}

static void swizzled_setPreferredFramesPerSecond(id self, SEL _cmd, NSInteger fps) {
    NSInteger maxFPS = UIScreen.mainScreen.maximumFramesPerSecond;
    if (maxFPS > 60 && fps != 0 && fps < maxFPS) fps = maxFPS;
    ((void (*)(id, SEL, NSInteger))origPreferredFramesPerSecondSetter)(self, _cmd, fps);
}

static NSDictionary *swizzled_infoDictionary(id self, SEL _cmd) {
    NSDictionary *dict = ((NSDictionary *(*)(id, SEL))origInfoDictionary)(self, _cmd);
    if (dict[@"CADisableMinimumFrameDurationOnPhone"]) return dict;
    NSMutableDictionary *m = [dict mutableCopy];
    m[@"CADisableMinimumFrameDurationOnPhone"] = @YES;
    m[@"CADisableMinimumFrameDuration"] = @YES;
    return [m copy];
}

__attribute__((constructor))
static void LC120FPSInit(void) {
    @autoreleasepool {
        Class dl = objc_getClass("CADisplayLink");
        Method m1 = class_getInstanceMethod(dl, @selector(setPreferredFrameRateRange:));
        if (m1) origPreferredFrameRateRangeSetter = method_setImplementation(m1, (IMP)swizzled_setPreferredFrameRateRange);
        Method m2 = class_getInstanceMethod(dl, @selector(setPreferredFramesPerSecond:));
        if (m2) origPreferredFramesPerSecondSetter = method_setImplementation(m2, (IMP)swizzled_setPreferredFramesPerSecond);
        Method m3 = class_getInstanceMethod([NSBundle class], @selector(infoDictionary));
        if (m3) origInfoDictionary = method_setImplementation(m3, (IMP)swizzled_infoDictionary);
        NSLog(@"[LC120FPS] loaded, maxFPS=%ld", (long)UIScreen.mainScreen.maximumFramesPerSecond);
    }
}
