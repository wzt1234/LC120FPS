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

// FPS HUD: small label top-left showing measured frame rate
@interface LC120FPSHUD : NSObject
@end
@implementation LC120FPSHUD {
    UILabel *_label; CADisplayLink *_link; NSInteger _frames; CFTimeInterval _last;
}
+ (void)load { dispatch_async(dispatch_get_main_queue(), ^{ [[self new] start]; }); }
- (void)start {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *win = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class])
                for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) win = w;
        if (!win) return;
        self->_label = [[UILabel alloc] initWithFrame:CGRectMake(12, 54, 90, 24)];
        self->_label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
        self->_label.textColor = UIColor.greenColor;
        self->_label.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
        self->_label.textAlignment = NSTextAlignmentCenter;
        self->_label.layer.cornerRadius = 6; self->_label.clipsToBounds = YES;
        self->_label.userInteractionEnabled = NO;
        [win addSubview:self->_label];
        self->_link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        self->_link.preferredFrameRateRange = CAFrameRateRangeMake(30, 120, 120);
        [self->_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        self->_last = CACurrentMediaTime();
    });
}
- (void)tick:(CADisplayLink *)link {
    _frames++;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _last >= 0.5) {
        _label.text = [NSString stringWithFormat:@"%.0f FPS", _frames / (now - _last)];
        _frames = 0; _last = now;
        [self->_label.superview bringSubviewToFront:self->_label];
    }
}
@end
