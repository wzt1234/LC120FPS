// LC120FPSBoost.m
// Standalone zero-dependency iOS 15+ 120Hz / 120FPS ProMotion Boost Tweak
// Features:
//   1. Pure Obj-C runtime CADisplayLink hooks (upgrades 30/60Hz requests to 120Hz, works non-jailbroken/LiveContainer/SideStore)
//   2. Live draggable on-screen HUD pill showing real measured FPS, hardware max Hz, hook rewrite count & color status
//   3. One-tap control menu: toggle 120Hz boost live (for before/after comparison), view/copy logs, or hide/close HUD
//   4. Non-intrusive 3-finger double-tap anywhere to re-show/toggle HUD after hiding
//   5. Automatic log file written to <App Sandbox>/Documents/LC120FPS_Log.txt + NSLog

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdatomic.h>

static NSString *const kLCFPSVersion = @"1.0.0";
static NSString *const kLCFPSEnabledKey = @"LC120FPSBoost_Enabled";
static NSString *const kLCFPSHudHiddenKey = @"LC120FPSBoost_HudHidden";
static NSString *const kLCFPSHudXKey = @"LC120FPSBoost_HudX";
static NSString *const kLCFPSHudYKey = @"LC120FPSBoost_HudY";

static const void *kLCFPSSelfLinkKey = &kLCFPSSelfLinkKey;
static const void *kLCFPSToggleGestureInstalledKey = &kLCFPSToggleGestureInstalledKey;

static _Atomic(BOOL) gLCFPSBoostEnabled = true;
static _Atomic(NSUInteger) gLCFPSHookRewriteCount = 0;
static _Atomic(NSUInteger) gLCFPSLinkCreatedCount = 0;
static _Atomic(BOOL) gLCFPSHighRefreshVerified = false;
static _Atomic(BOOL) gLCFPSInfoPlistHasKey = false;

static NSString *gLCFPSLastChangeSummary = nil;
static NSLock *gLCFPSStateLock = nil;

#pragma mark - Logger (File + Memory Ring Buffer + NSLog)

@interface LCFPSLogger : NSObject
+ (instancetype)shared;
- (NSString *)logFilePath;
- (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
- (NSString *)recentLogsText;
- (void)clearLogs;
@end

@implementation LCFPSLogger {
    dispatch_queue_t _ioQueue;
    NSMutableArray<NSString *> *_memoryLines;
    NSString *_filePath;
    NSDateFormatter *_formatter;
}

+ (instancetype)shared {
    static LCFPSLogger *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [LCFPSLogger new];
    });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _ioQueue = dispatch_queue_create("com.lc120fpsboost.logger", DISPATCH_QUEUE_SERIAL);
        _memoryLines = [NSMutableArray arrayWithCapacity:256];
        _formatter = [NSDateFormatter new];
        _formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        _formatter.dateFormat = @"HH:mm:ss.SSS";

        NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        if (docs) {
            _filePath = [docs URLByAppendingPathComponent:@"LC120FPS_Log.txt"].path;
        } else {
            _filePath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"LC120FPS_Log.txt"];
        }
    }
    return self;
}

- (NSString *)logFilePath {
    return _filePath ?: @"";
}

- (void)log:(NSString *)format, ... {
    if (!format) return;
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[LC120FPS] %@", msg);

    dispatch_async(_ioQueue, ^{
        NSString *ts = [self->_formatter stringFromDate:[NSDate date]];
        NSString *line = [NSString stringWithFormat:@"[%@] %@", ts, msg];

        [self->_memoryLines addObject:line];
        if (self->_memoryLines.count > 300) {
            [self->_memoryLines removeObjectsInRange:NSMakeRange(0, self->_memoryLines.count - 250)];
        }

        if (self->_filePath.length > 0) {
            NSFileManager *fm = NSFileManager.defaultManager;
            if (![fm fileExistsAtPath:self->_filePath]) {
                [@"" writeToFile:self->_filePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            } else {
                NSDictionary *attrs = [fm attributesOfItemAtPath:self->_filePath error:nil];
                if ([attrs[NSFileSize] unsignedLongLongValue] > 512 * 1024) {
                    NSString *header = @"=== Log truncated (>512KB) ===\n";
                    [header writeToFile:self->_filePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
                }
            }
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:self->_filePath];
            if (fh) {
                [fh seekToEndOfFile];
                NSData *data = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
                if (data) [fh writeData:data];
                [fh closeFile];
            }
        }
    });
}

- (NSString *)recentLogsText {
    __block NSString *result = @"";
    dispatch_sync(_ioQueue, ^{
        result = [self->_memoryLines componentsJoinedByString:@"\n"];
    });
    return result;
}

- (void)clearLogs {
    dispatch_async(_ioQueue, ^{
        [self->_memoryLines removeAllObjects];
        if (self->_filePath.length > 0) {
            [@"" writeToFile:self->_filePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    });
}

@end

static void LCFPSRecordLastChange(NSString *summary) {
    if (!gLCFPSStateLock || summary.length == 0) return;
    [gLCFPSStateLock lock];
    gLCFPSLastChangeSummary = [summary copy];
    [gLCFPSStateLock unlock];
}

static NSString *LCFPSGetLastChange(void) {
    if (!gLCFPSStateLock) return @"等待画面刷新";
    [gLCFPSStateLock lock];
    NSString *copy = gLCFPSLastChangeSummary ?: @"等待 App 请求帧率";
    [gLCFPSStateLock unlock];
    return copy;
}

#pragma mark - Runtime Swizzling Helpers

static BOOL LCFPSSwizzleInstance(Class cls, SEL origSel, SEL swizSel) {
    if (!cls) return NO;
    Method origMethod = class_getInstanceMethod(cls, origSel);
    Method swizMethod = class_getInstanceMethod(cls, swizSel);
    if (!origMethod || !swizMethod) return NO;

    BOOL added = class_addMethod(cls,
                                 origSel,
                                 method_getImplementation(swizMethod),
                                 method_getTypeEncoding(swizMethod));
    if (added) {
        class_replaceMethod(cls,
                            swizSel,
                            method_getImplementation(origMethod),
                            method_getTypeEncoding(origMethod));
    } else {
        method_exchangeImplementations(origMethod, swizMethod);
    }
    return YES;
}

static BOOL LCFPSSwizzleClass(Class cls, SEL origSel, SEL swizSel) {
    if (!cls) return NO;
    Class meta = object_getClass(cls);
    if (!meta) return NO;
    return LCFPSSwizzleInstance(meta, origSel, swizSel);
}

#pragma mark - NSBundle Info.plist Assist

@interface NSBundle (LC120FPSBoost)
- (nullable id)lcfps_objectForInfoDictionaryKey:(NSString *)key;
@end

@implementation NSBundle (LC120FPSBoost)

- (id)lcfps_objectForInfoDictionaryKey:(NSString *)key {
    if (atomic_load(&gLCFPSBoostEnabled) &&
        self == NSBundle.mainBundle &&
        [key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"]) {
        return @YES;
    }
    return [self lcfps_objectForInfoDictionaryKey:key];
}

@end

#pragma mark - CADisplayLink 120Hz Runtime Hooks

@interface CADisplayLink (LC120FPSBoost)
+ (CADisplayLink *)lcfps_displayLinkWithTarget:(id)target selector:(SEL)sel;
- (void)lcfps_setPreferredFramesPerSecond:(NSInteger)fps;
- (void)lcfps_setPreferredFrameRateRange:(CAFrameRateRange)range API_AVAILABLE(ios(15.0));
@end

@implementation CADisplayLink (LC120FPSBoost)

+ (CADisplayLink *)lcfps_displayLinkWithTarget:(id)target selector:(SEL)sel {
    CADisplayLink *link = [self lcfps_displayLinkWithTarget:target selector:sel];
    if (link && atomic_load(&gLCFPSBoostEnabled)) {
        // Avoid tagging/rewriting our own monitor link (identified by target class name)
        NSString *targetCls = target ? NSStringFromClass([target class]) : @"";
        if (![targetCls isEqualToString:@"LCFPSManager"]) {
            NSUInteger created = atomic_fetch_add(&gLCFPSLinkCreatedCount, 1) + 1;
            if (@available(iOS 15.0, *)) {
                CAFrameRateRange targetRange = CAFrameRateRangeMake(80.0f, 120.0f, 120.0f);
                [link lcfps_setPreferredFrameRateRange:targetRange];
            } else {
                [link lcfps_setPreferredFramesPerSecond:120];
            }
            if (created <= 12 || created % 20 == 0) {
                NSString *note = [NSString stringWithFormat:@"新建DisplayLink→120Hz (#%lu)", (unsigned long)created];
                LCFPSRecordLastChange(note);
                [[LCFPSLogger shared] log:@"[CHANGE] 拦截新建 CADisplayLink (target=%@, sel=%@) -> 强制设为 80~120Hz (累计创建 #%lu)",
                 targetCls, NSStringFromSelector(sel), (unsigned long)created];
            }
        }
    }
    return link;
}

- (void)lcfps_setPreferredFramesPerSecond:(NSInteger)fps {
    BOOL isSelfLink = [objc_getAssociatedObject(self, kLCFPSSelfLinkKey) boolValue];
    if (!isSelfLink && atomic_load(&gLCFPSBoostEnabled)) {
        if (fps != 120) {
            NSUInteger count = atomic_fetch_add(&gLCFPSHookRewriteCount, 1) + 1;
            NSString *note = [NSString stringWithFormat:@"%ld→120 FPS (x%lu)", (long)fps, (unsigned long)count];
            LCFPSRecordLastChange(note);
            if (count <= 25 || count % 25 == 0) {
                [[LCFPSLogger shared] log:@"[CHANGE] 改写 preferredFramesPerSecond: %ld -> 120 fps (累计改写 x%lu)",
                 (long)fps, (unsigned long)count];
            }
            if (@available(iOS 15.0, *)) {
                [self lcfps_setPreferredFrameRateRange:CAFrameRateRangeMake(80.0f, 120.0f, 120.0f)];
                return;
            }
            [self lcfps_setPreferredFramesPerSecond:120];
            return;
        }
    }
    [self lcfps_setPreferredFramesPerSecond:fps];
}

- (void)lcfps_setPreferredFrameRateRange:(CAFrameRateRange)range API_AVAILABLE(ios(15.0)) {
    BOOL isSelfLink = [objc_getAssociatedObject(self, kLCFPSSelfLinkKey) boolValue];
    if (!isSelfLink && atomic_load(&gLCFPSBoostEnabled)) {
        if (range.maximum < 119.0f || range.preferred < 119.0f) {
            NSUInteger count = atomic_fetch_add(&gLCFPSHookRewriteCount, 1) + 1;
            CAFrameRateRange upgraded = CAFrameRateRangeMake(MAX(80.0f, range.minimum), 120.0f, 120.0f);
            NSString *note = [NSString stringWithFormat:@"%.0f→120Hz (x%lu)",
                              range.preferred > 0 ? range.preferred : range.maximum,
                              (unsigned long)count];
            LCFPSRecordLastChange(note);
            if (count <= 25 || count % 25 == 0) {
                [[LCFPSLogger shared] log:@"[CHANGE] 改写 FrameRateRange: [%.0f, %.0f, %.0f] -> [%.0f, %.0f, %.0f] (累计改写 x%lu)",
                 range.minimum, range.maximum, range.preferred,
                 upgraded.minimum, upgraded.maximum, upgraded.preferred,
                 (unsigned long)count];
            }
            [self lcfps_setPreferredFrameRateRange:upgraded];
            return;
        }
    }
    [self lcfps_setPreferredFrameRateRange:range];
}

@end

#pragma mark - Passthrough HUD Window & Root Controller

@interface LCFPSPassthroughWindow : UIWindow
@property (nonatomic, weak) UIView *interactivePillView;
@end

@implementation LCFPSPassthroughWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    // Allow full touch interaction whenever our control sheet or log modal is presented
    if (self.rootViewController.presentedViewController != nil) {
        return [super hitTest:point withEvent:event];
    }
    if (!self.interactivePillView || self.interactivePillView.hidden || self.interactivePillView.alpha < 0.05) {
        return nil;
    }
    CGPoint pillPoint = [self convertPoint:point toView:self.interactivePillView];
    if ([self.interactivePillView pointInside:pillPoint withEvent:event]) {
        return [self.interactivePillView hitTest:pillPoint withEvent:event];
    }
    return nil;
}

@end

@interface LCFPSLogModalController : UIViewController
@end

@implementation LCFPSLogModalController {
    UITextView *_textView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = @"120帧实时运行日志";

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(clearTapped)];
    UIBarButtonItem *copyBtn = [[UIBarButtonItem alloc] initWithTitle:@"复制"
                                                                style:UIBarButtonItemStylePlain
                                                               target:self
                                                               action:@selector(copyTapped)];
    UIBarButtonItem *doneBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                             target:self
                                                                             action:@selector(closeTapped)];
    self.navigationItem.rightBarButtonItems = @[doneBtn, copyBtn];

    UILabel *pathLabel = [UILabel new];
    pathLabel.translatesAutoresizingMaskIntoConstraints = NO;
    pathLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    pathLabel.textColor = UIColor.secondaryLabelColor;
    pathLabel.numberOfLines = 2;
    pathLabel.text = [NSString stringWithFormat:@"日志文件: %@", [[LCFPSLogger shared] logFilePath]];
    [self.view addSubview:pathLabel];

    _textView = [UITextView new];
    _textView.translatesAutoresizingMaskIntoConstraints = NO;
    _textView.editable = NO;
    _textView.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightRegular];
    _textView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _textView.layer.cornerRadius = 10.0;
    _textView.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    _textView.text = [[LCFPSLogger shared] recentLogsText];
    [self.view addSubview:_textView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [pathLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [pathLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [pathLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],

        [_textView.topAnchor constraintEqualToAnchor:pathLabel.bottomAnchor constant:8],
        [_textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [_textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [_textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12]
    ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_textView.text.length > 0) {
        [_textView scrollRangeToVisible:NSMakeRange(_textView.text.length - 1, 1)];
    }
}

- (void)copyTapped {
    UIPasteboard.generalPasteboard.string = _textView.text ?: @"";
    self.title = @"已复制到剪贴板";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.title = @"120帧实时运行日志";
    });
}

- (void)clearTapped {
    [[LCFPSLogger shared] clearLogs];
    _textView.text = @"(日志已清空)";
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - Core Manager (120Hz Driver + Real FPS Meter + Draggable/Hideable HUD)

@interface LCFPSManager : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)start;
@end

@implementation LCFPSManager {
    CADisplayLink *_displayLink;
    CFTimeInterval _lastSampleTimestamp;
    CFTimeInterval _lastLogTimestamp;
    NSUInteger _frameCounter;
    double _currentFPS;
    double _peakFPS;
    NSInteger _hardwareMaxHz;

    LCFPSPassthroughWindow *_hudWindow;
    UIView *_pillView;
    UIView *_dotView;
    UILabel *_mainLabel;
    UILabel *_subLabel;
    BOOL _hudHidden;
    NSUInteger _lastSeenChangeCount;
    BOOL _started;
}

+ (instancetype)shared {
    static LCFPSManager *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [LCFPSManager new];
    });
    return inst;
}

- (void)start {
    if (_started) return;
    _started = YES;

    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    if ([ud objectForKey:kLCFPSEnabledKey] != nil) {
        atomic_store(&gLCFPSBoostEnabled, [ud boolForKey:kLCFPSEnabledKey]);
    }
    _hudHidden = [ud boolForKey:kLCFPSHudHiddenKey];
    _hardwareMaxHz = UIScreen.mainScreen.maximumFramesPerSecond;

    [self logStartupDiagnostics];
    [self setupDisplayLink];
    [self attachOverlayWindowIfPossible];
    [self attachThreeFingerToggleToHostWindows];

    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(appDidBecomeActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(appDidEnterBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(windowDidBecomeVisible:) name:UIWindowDidBecomeVisibleNotification object:nil];
    [nc addObserver:self selector:@selector(windowDidBecomeVisible:) name:UIWindowDidBecomeKeyNotification object:nil];
    [nc addObserver:self selector:@selector(powerStateChanged) name:NSProcessInfoPowerStateDidChangeNotification object:nil];

    // Retry window attach briefly during cold launch
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self attachOverlayWindowIfPossible];
        [self attachThreeFingerToggleToHostWindows];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self attachOverlayWindowIfPossible];
        [self attachThreeFingerToggleToHostWindows];
    });
}

- (void)logStartupDiagnostics {
    NSBundle *mb = NSBundle.mainBundle;
    NSString *appName = mb.infoDictionary[@"CFBundleDisplayName"] ?: mb.infoDictionary[@"CFBundleName"] ?: @"Unknown";
    NSString *bid = mb.bundleIdentifier ?: @"unknown";
    BOOL lowPower = NSProcessInfo.processInfo.isLowPowerModeEnabled;
    BOOL plistOK = atomic_load(&gLCFPSInfoPlistHasKey);
    BOOL enabled = atomic_load(&gLCFPSBoostEnabled);

    [[LCFPSLogger shared] log:@"================ LC120FPSBoost v%@ 启动 ================", kLCFPSVersion];
    [[LCFPSLogger shared] log:@"宿主应用: %@ (%@) | iOS %@", appName, bid, UIDevice.currentDevice.systemVersion];
    [[LCFPSLogger shared] log:@"硬件最高刷新率: %ld Hz | 低电量模式: %@ | 120Hz强开: %@",
     (long)_hardwareMaxHz, lowPower ? @"开启(系统会限制60Hz!)" : @"关闭", enabled ? @"开启" : @"关闭"];
    [[LCFPSLogger shared] log:@"Info.plist CADisableMinimumFrameDurationOnPhone: %@",
     plistOK ? @"YES (系统已允许120Hz)" : @"未设置 (已启用运行时Hook辅助；如实测仍锁60FPS请检查IPA的Info.plist)"];
    [[LCFPSLogger shared] log:@"日志文件位置: %@", [[LCFPSLogger shared] logFilePath]];
    [[LCFPSLogger shared] log:@"操作提示: 点击屏幕浮窗可开关120Hz/看日志/隐藏显示；三指双击屏幕任意处可重新呼出浮窗"];
}

- (void)setupDisplayLink {
    if (_displayLink) {
        [_displayLink invalidate];
        _displayLink = nil;
    }
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
    objc_setAssociatedObject(_displayLink, kLCFPSSelfLinkKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self applyDriverFrameRate];
    [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    _lastSampleTimestamp = 0;
    _lastLogTimestamp = 0;
    _frameCounter = 0;
}

- (void)applyDriverFrameRate {
    if (!_displayLink) return;
    BOOL enabled = atomic_load(&gLCFPSBoostEnabled);
    if (@available(iOS 15.0, *)) {
        if (enabled) {
            [_displayLink lcfps_setPreferredFrameRateRange:CAFrameRateRangeMake(80.0f, 120.0f, 120.0f)];
        } else {
            [_displayLink lcfps_setPreferredFrameRateRange:CAFrameRateRangeMake(30.0f, 60.0f, 60.0f)];
        }
    } else {
        [_displayLink lcfps_setPreferredFramesPerSecond:(enabled ? 120 : 60)];
    }
}

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    if (_lastSampleTimestamp <= 0) {
        _lastSampleTimestamp = now;
        _lastLogTimestamp = now;
        _frameCounter = 0;
        return;
    }
    _frameCounter++;
    CFTimeInterval delta = now - _lastSampleTimestamp;
    if (delta >= 0.45) {
        _currentFPS = (double)_frameCounter / delta;
        if (_currentFPS > _peakFPS) {
            _peakFPS = _currentFPS;
        }
        _frameCounter = 0;
        _lastSampleTimestamp = now;

        if (_currentFPS >= 68.0 && !atomic_load(&gLCFPSHighRefreshVerified)) {
            atomic_store(&gLCFPSHighRefreshVerified, true);
            [[LCFPSLogger shared] log:@"[VERIFIED] 实测刷新率突破 60Hz！当前 %.1f FPS (硬件上限 %ld Hz)",
             _currentFPS, (long)_hardwareMaxHz];
        }

        [self updateHudUI];

        if (now - _lastLogTimestamp >= 3.0) {
            _lastLogTimestamp = now;
            NSUInteger rewrites = atomic_load(&gLCFPSHookRewriteCount);
            NSUInteger created = atomic_load(&gLCFPSLinkCreatedCount);
            [[LCFPSLogger shared] log:@"[SAMPLE] 实时: %.1f FPS | 峰值: %.1f FPS | 上限: %ldHz | 强开:%@ | 改写:%lu 新建:%lu",
             _currentFPS, _peakFPS, (long)_hardwareMaxHz,
             atomic_load(&gLCFPSBoostEnabled) ? @"ON" : @"OFF",
             (unsigned long)rewrites, (unsigned long)created];
        }
    }
}

#pragma mark - Overlay HUD Window

- (nullable UIWindowScene *)activeWindowScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive) {
            return ws;
        }
        if (!fallback && ws.activationState == UISceneActivationStateForegroundInactive) {
            fallback = ws;
        }
    }
    return fallback;
}

- (void)attachOverlayWindowIfPossible {
    UIWindowScene *ws = [self activeWindowScene];
    if (!ws) return;

    if (_hudWindow) {
        if (_hudWindow.windowScene != ws) {
            _hudWindow.windowScene = ws;
        }
        _hudWindow.hidden = NO;
        _pillView.hidden = _hudHidden;
        return;
    }

    _hudWindow = [[LCFPSPassthroughWindow alloc] initWithWindowScene:ws];
    _hudWindow.frame = ws.coordinateSpace.bounds;
    _hudWindow.windowLevel = UIWindowLevelAlert + 50.0;
    _hudWindow.backgroundColor = UIColor.clearColor;
    _hudWindow.opaque = NO;

    UIViewController *rootVC = [UIViewController new];
    rootVC.view.backgroundColor = UIColor.clearColor;
    _hudWindow.rootViewController = rootVC;

    CGFloat pillW = 166.0;
    CGFloat pillH = 38.0;
    CGRect bounds = rootVC.view.bounds;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    CGFloat savedX = [ud objectForKey:kLCFPSHudXKey] ? [ud doubleForKey:kLCFPSHudXKey] : (bounds.size.width - pillW - 12.0);
    CGFloat savedY = [ud objectForKey:kLCFPSHudYKey] ? [ud doubleForKey:kLCFPSHudYKey] : 58.0;
    savedX = MAX(8.0, MIN(MAX(8.0, bounds.size.width - pillW - 8.0), savedX));
    savedY = MAX(44.0, MIN(MAX(44.0, bounds.size.height - pillH - 40.0), savedY));

    _pillView = [[UIView alloc] initWithFrame:CGRectMake(savedX, savedY, pillW, pillH)];
    _pillView.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.78];
    _pillView.layer.cornerRadius = 19.0;
    _pillView.layer.borderWidth = 1.0;
    _pillView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    _pillView.layer.shadowColor = UIColor.blackColor.CGColor;
    _pillView.layer.shadowOpacity = 0.35;
    _pillView.layer.shadowRadius = 6.0;
    _pillView.layer.shadowOffset = CGSizeMake(0, 2);
    _pillView.hidden = _hudHidden;

    _dotView = [[UIView alloc] initWithFrame:CGRectMake(11, 14, 10, 10)];
    _dotView.layer.cornerRadius = 5.0;
    _dotView.backgroundColor = UIColor.systemTealColor;
    [_pillView addSubview:_dotView];

    _mainLabel = [[UILabel alloc] initWithFrame:CGRectMake(26, 4, pillW - 34, 16)];
    _mainLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightBold];
    _mainLabel.textColor = UIColor.whiteColor;
    _mainLabel.text = @"-- FPS · 120Hz";
    [_pillView addSubview:_mainLabel];

    _subLabel = [[UILabel alloc] initWithFrame:CGRectMake(26, 20, pillW - 34, 14)];
    _subLabel.font = [UIFont monospacedDigitSystemFontOfSize:9.5 weight:UIFontWeightMedium];
    _subLabel.textColor = [UIColor colorWithWhite:0.84 alpha:1.0];
    _subLabel.text = @"检测中 · 点击管理";
    [_pillView addSubview:_subLabel];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pillTapped)];
    [_pillView addGestureRecognizer:tap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pillDragged:)];
    [_pillView addGestureRecognizer:pan];

    [rootVC.view addSubview:_pillView];
    _hudWindow.interactivePillView = _pillView;
    _hudWindow.hidden = NO;

    [self updateHudUI];
}

- (void)updateHudUI {
    if (!_pillView || _pillView.hidden) return;

    BOOL enabled = atomic_load(&gLCFPSBoostEnabled);
    NSUInteger rewrites = atomic_load(&gLCFPSHookRewriteCount);
    NSUInteger created = atomic_load(&gLCFPSLinkCreatedCount);
    NSUInteger totalEvents = rewrites + created;

    UIColor *accent = UIColor.systemGrayColor;
    if (!enabled) {
        accent = UIColor.systemGrayColor;
    } else if (_currentFPS >= 90.0) {
        accent = [UIColor colorWithRed:0.18 green:0.90 blue:0.45 alpha:1.0]; // Bright Green = True 120Hz active
    } else if (_currentFPS >= 66.0) {
        accent = UIColor.systemYellowColor; // Yellow = ProMotion ramping above 60Hz
    } else {
        accent = [UIColor colorWithRed:0.30 green:0.76 blue:1.0 alpha:1.0]; // Cyan = Hook active, currently <= 60Hz
    }

    _dotView.backgroundColor = accent;
    _pillView.layer.borderColor = [accent colorWithAlphaComponent:0.55].CGColor;

    NSString *stateTag = enabled ? @"120ON" : @"已暂停";
    _mainLabel.text = [NSString stringWithFormat:@"%3.0f FPS · %@", _currentFPS, stateTag];
    _subLabel.text = [NSString stringWithFormat:@"峰%.0f | 劫持%lu | %ldHz",
                      _peakFPS, (unsigned long)totalEvents, (long)_hardwareMaxHz];

    // Subtle pulse animation whenever a new CADisplayLink rewrite occurs
    if (totalEvents > _lastSeenChangeCount) {
        _lastSeenChangeCount = totalEvents;
        [UIView animateWithDuration:0.12 animations:^{
            self->_pillView.transform = CGAffineTransformMakeScale(1.05, 1.05);
        } completion:^(BOOL finished) {
            [UIView animateWithDuration:0.18 animations:^{
                self->_pillView.transform = CGAffineTransformIdentity;
            }];
        }];
    }
}

#pragma mark - Gestures & Control Menu

- (void)pillDragged:(UIPanGestureRecognizer *)pan {
    if (!_pillView || !_pillView.superview) return;
    CGPoint delta = [pan translationInView:_pillView.superview];
    [pan setTranslation:CGPointZero inView:_pillView.superview];

    CGRect bounds = _pillView.superview.bounds;
    UIEdgeInsets safe = _pillView.superview.safeAreaInsets;
    CGPoint center = _pillView.center;
    center.x += delta.x;
    center.y += delta.y;

    CGFloat halfW = _pillView.bounds.size.width * 0.5;
    CGFloat halfH = _pillView.bounds.size.height * 0.5;
    center.x = MAX(safe.left + halfW + 6.0, MIN(bounds.size.width - safe.right - halfW - 6.0, center.x));
    center.y = MAX(safe.top + halfH + 6.0, MIN(bounds.size.height - safe.bottom - halfH - 6.0, center.y));
    _pillView.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        [ud setDouble:_pillView.frame.origin.x forKey:kLCFPSHudXKey];
        [ud setDouble:_pillView.frame.origin.y forKey:kLCFPSHudYKey];
    }
}

- (void)pillTapped {
    UIViewController *presenter = _hudWindow.rootViewController;
    if (!presenter || presenter.presentedViewController != nil) return;

    BOOL enabled = atomic_load(&gLCFPSBoostEnabled);
    NSUInteger rewrites = atomic_load(&gLCFPSHookRewriteCount);
    NSUInteger created = atomic_load(&gLCFPSLinkCreatedCount);
    BOOL lowPower = NSProcessInfo.processInfo.isLowPowerModeEnabled;
    BOOL plistOK = atomic_load(&gLCFPSInfoPlistHasKey);

    NSString *statusMsg = [NSString stringWithFormat:
        @"实时帧率: %.1f FPS (峰值 %.1f FPS)\n"
        @"屏幕上限: %ld Hz | 低电量模式: %@\n"
        @"120Hz 劫持: %@ (改写 %lu 次 / 新建 %lu 次)\n"
        @"最近改写: %@\n"
        @"Info.plist 120Hz键: %@\n"
        @"提示: 隐藏浮窗后，三指双击屏幕任意处可重新显示",
        _currentFPS, _peakFPS,
        (long)_hardwareMaxHz, lowPower ? @"开(会限制60Hz)" : @"关",
        enabled ? @"已开启" : @"已暂停",
        (unsigned long)rewrites, (unsigned long)created,
        LCFPSGetLastChange(),
        plistOK ? @"已配置(YES)" : @"未配置(已启用运行时辅助)"];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"LC120FPS 帧率控制台"
                                                                   message:statusMsg
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:(enabled ? @"暂停 120Hz 强制加速（对比原版帧率）" : @"开启 120Hz 强制加速")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        BOOL next = !atomic_load(&gLCFPSBoostEnabled);
        atomic_store(&gLCFPSBoostEnabled, next);
        [NSUserDefaults.standardUserDefaults setBool:next forKey:kLCFPSEnabledKey];
        [self applyDriverFrameRate];
        self->_peakFPS = 0;
        [[LCFPSLogger shared] log:@"[ACTION] 用户手动切换 120Hz 强制加速 -> %@ (重置峰值统计以便对比)",
         next ? @"开启(120Hz)" : @"关闭(60Hz对比)"];
        [self updateHudUI];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"查看实时变更日志"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        LCFPSLogModalController *logVC = [LCFPSLogModalController new];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:logVC];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [presenter presentViewController:nav animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"复制日志文件路径"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        UIPasteboard.generalPasteboard.string = [[LCFPSLogger shared] logFilePath];
        [[LCFPSLogger shared] log:@"[ACTION] 已复制日志路径: %@", [[LCFPSLogger shared] logFilePath]];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"隐藏/关闭屏幕显示（后台继续生效与记日志）"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(__unused UIAlertAction *action) {
        [self setHudHidden:YES];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = _pillView;
        sheet.popoverPresentationController.sourceRect = _pillView.bounds;
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

- (void)setHudHidden:(BOOL)hidden {
    _hudHidden = hidden;
    [NSUserDefaults.standardUserDefaults setBool:hidden forKey:kLCFPSHudHiddenKey];
    _pillView.hidden = hidden;
    if (!hidden) {
        [self attachOverlayWindowIfPossible];
        [self updateHudUI];
    }
    [[LCFPSLogger shared] log:@"[HUD] 屏幕浮窗显示已%@", hidden ? @"隐藏（三指双击屏幕任意处可重新显示）" : @"重新显示"];
}

- (void)attachThreeFingerToggleToHostWindows {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *win in ws.windows) {
            if (win == _hudWindow || [win isKindOfClass:LCFPSPassthroughWindow.class]) continue;
            if ([objc_getAssociatedObject(win, kLCFPSToggleGestureInstalledKey) boolValue]) continue;

            UITapGestureRecognizer *triple = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleThreeFingerDoubleTap:)];
            triple.numberOfTouchesRequired = 3;
            triple.numberOfTapsRequired = 2;
            triple.cancelsTouchesInView = NO;
            triple.delaysTouchesBegan = NO;
            triple.delaysTouchesEnded = NO;
            triple.delegate = self;
            [win addGestureRecognizer:triple];
            objc_setAssociatedObject(win, kLCFPSToggleGestureInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

- (void)handleThreeFingerDoubleTap:(UITapGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateRecognized) {
        [self setHudHidden:!_hudHidden];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

#pragma mark - App Lifecycle

- (void)windowDidBecomeVisible:(NSNotification *)note {
    [self attachOverlayWindowIfPossible];
    [self attachThreeFingerToggleToHostWindows];
}

- (void)appDidBecomeActive {
    _hardwareMaxHz = UIScreen.mainScreen.maximumFramesPerSecond;
    [self applyDriverFrameRate];
    _displayLink.paused = NO;
    [self attachOverlayWindowIfPossible];
    [self attachThreeFingerToggleToHostWindows];
}

- (void)appDidEnterBackground {
    _displayLink.paused = YES;
}

- (void)powerStateChanged {
    BOOL lowPower = NSProcessInfo.processInfo.isLowPowerModeEnabled;
    [[LCFPSLogger shared] log:@"[ENV] 低电量模式状态变更 -> %@", lowPower ? @"开启(iOS将限帧60Hz)" : @"关闭(允许120Hz)"];
}

@end

#pragma mark - Entry Point

__attribute__((constructor))
static void LC120FPSBoostInit(void) {
    @autoreleasepool {
        // Do not run inside App Extensions
        NSString *lowerPath = (NSBundle.mainBundle.bundlePath ?: @"").lowercaseString;
        if ([lowerPath hasSuffix:@".appex"] || NSBundle.mainBundle.infoDictionary[@"NSExtension"] != nil) {
            return;
        }

        gLCFPSStateLock = [NSLock new];

        // Check static Info.plist BEFORE installing NSBundle swizzle
        NSString *plistPath = [NSBundle.mainBundle pathForResource:@"Info" ofType:@"plist"];
        NSDictionary *rawPlist = plistPath ? [NSDictionary dictionaryWithContentsOfFile:plistPath] : nil;
        BOOL hasKey = [rawPlist[@"CADisableMinimumFrameDurationOnPhone"] boolValue];
        atomic_store(&gLCFPSInfoPlistHasKey, hasKey);

        // Install pure Obj-C runtime hooks early (before UIApplicationMain finishes)
        LCFPSSwizzleInstance(NSBundle.class,
                             @selector(objectForInfoDictionaryKey:),
                             @selector(lcfps_objectForInfoDictionaryKey:));

        LCFPSSwizzleClass(CADisplayLink.class,
                          @selector(displayLinkWithTarget:selector:),
                          @selector(lcfps_displayLinkWithTarget:selector:));

        LCFPSSwizzleInstance(CADisplayLink.class,
                             @selector(setPreferredFramesPerSecond:),
                             @selector(lcfps_setPreferredFramesPerSecond:));

        if (@available(iOS 15.0, *)) {
            LCFPSSwizzleInstance(CADisplayLink.class,
                                 @selector(setPreferredFrameRateRange:),
                                 @selector(lcfps_setPreferredFrameRateRange:));
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [[LCFPSManager shared] start];
        });
    }
}
