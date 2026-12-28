//
//  LCAnimeTheme_AppOnly_Fixed.m
//  LiveContainer (LAC) 3.18.1+ Custom Theme & Wallpaper Module
//
//  Fixes:
//  1. Strict Tab Isolation: Custom theme toolbar/overlay ONLY shows on the "App" tab.
//     Automatically hides when switching to "源" (Sources), "模块" (Tweaks), or "设置" (Settings),
//     and NEVER hides native UICollectionView/UITableView so source & tweak icons always display.
//  2. Custom Wallpaper Import & Persistence: Uses PHPickerViewController (no permission prompt needed),
//     saves wallpaper to sandbox Documents/LCAnimeTheme_Wallpaper.png, and renders at window index 0
//     without being covered by opaque mint-green gradients.
//  3. Pure system frameworks (UIKit, Foundation, QuartzCore, PhotosUI) - zero jailbreak dependencies.
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <PhotosUI/PhotosUI.h>
#import <objc/runtime.h>

#pragma mark - UserDefaults Keys & Paths

static NSString * const kLCThemeEnabledKey          = @"LCAnimeTheme_Enabled_v2";
static NSString * const kLCThemeHasWallpaperKey     = @"LCAnimeTheme_HasWallpaper_v2";
static NSString * const kLCThemeMaskStyleKey        = @"LCAnimeTheme_MaskStyle_v2"; // 0: Clear HD, 1: Light Tint (20%), 2: Frosted Blur
static NSString * const kLCThemeSakuraEnabledKey    = @"LCAnimeTheme_SakuraEnabled_v2";
static NSString * const kLCThemeWallpaperFileName   = @"LCAnimeTheme_Wallpaper.png";

#pragma mark - Global UI References

static __weak UIWindow    *gLCActiveWindow          = nil;
static __weak UIView      *gLCWallpaperContainer    = nil;
static __weak UIImageView *gLCWallpaperImageView    = nil;
static __weak UIView      *gLCWallpaperMaskView     = nil;
static __weak UIVisualEffectView *gLCBlurEffectView = nil;
static __weak CAEmitterLayer *gLCSakuraEmitter      = nil;
static __weak UIView      *gLCAppTabOverlayBar      = nil; // ONLY visible on "App" tab

#pragma mark - Forward Declarations

@interface LCAnimeThemeController : NSObject <PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
+ (instancetype)shared;
- (void)setupInWindow:(UIWindow *)window;
- (void)updateTabVisibility;
- (void)reloadWallpaperAndStyle;
- (void)presentThemeSettingsMenu;
@end

#pragma mark - Helper Functions

static NSString *LCWallpaperFilePath(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docDir = paths.firstObject ?: NSTemporaryDirectory();
    return [docDir stringByAppendingPathComponent:kLCThemeWallpaperFileName];
}

static UIWindow *LCGetKeyWindow(void) {
    if (gLCActiveWindow && !gLCActiveWindow.hidden) {
        return gLCActiveWindow;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) {
                    gLCActiveWindow = w;
                    return w;
                }
            }
            if (ws.windows.firstObject) {
                gLCActiveWindow = ws.windows.firstObject;
                return ws.windows.firstObject;
            }
        }
    }
    return nil;
}

static UIViewController *LCTopMostViewController(UIViewController *root) {
    if (!root) return nil;
    while (root.presentedViewController) {
        root = root.presentedViewController;
    }
    if ([root isKindOfClass:[UINavigationController class]]) {
        return LCTopMostViewController(((UINavigationController *)root).visibleViewController);
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        return LCTopMostViewController(((UITabBarController *)root).selectedViewController);
    }
    return root;
}

static UITabBarController *LCFindTabBarController(UIViewController *vc) {
    if (!vc) return nil;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        return (UITabBarController *)vc;
    }
    for (UIViewController *child in vc.childViewControllers) {
        UITabBarController *found = LCFindTabBarController(child);
        if (found) return found;
    }
    return nil;
}

/// Strictly checks whether the bottom tab bar is currently on the "App" tab.
/// Returns NO when on "源" (Sources), "模块" (Tweaks), "设置" (Settings), or when a modal sheet is presented.
static BOOL LCIsCurrentlyOnAppTab(void) {
    UIWindow *win = LCGetKeyWindow();
    if (!win) return NO;

    UITabBarController *tabVC = LCFindTabBarController(win.rootViewController);
    if (!tabVC) return NO;

    // Hide custom App overlay when any modal/sheet (e.g. '+' add menu, settings sheet) is open
    if (tabVC.presentedViewController != nil) {
        return NO;
    }

    // Check selected tab title first (supports 源 / App / 模块 / 设置)
    UITabBarItem *selectedItem = tabVC.tabBar.selectedItem;
    NSString *title = selectedItem.title ?: tabVC.selectedViewController.tabBarItem.title ?: @"";

    if ([title isEqualToString:@"App"] ||
        [title isEqualToString:@"Apps"] ||
        [title isEqualToString:@"应用"] ||
        [title isEqualToString:@"程序"]) {
        return YES;
    }

    if ([title containsString:@"源"] ||
        [title containsString:@"模块"] ||
        [title containsString:@"设置"] ||
        [title containsString:@"Source"] ||
        [title containsString:@"Tweak"] ||
        [title containsString:@"Setting"]) {
        return NO;
    }

    // Fallback by index:
    // 4-tab layout: [0: 源, 1: App, 2: 模块, 3: 设置] -> App is index 1
    // 3-tab layout: [0: App, 1: 模块, 2: 设置] -> App is index 0
    NSUInteger tabCount = tabVC.tabBar.items.count;
    NSUInteger appIndex = (tabCount >= 4) ? 1 : 0;
    return (tabVC.selectedIndex == appIndex);
}

#pragma mark - SwiftUI Transparent Container Support (Preserves All Native Icons & Text)

static BOOL LCShouldMakeContainerTransparent(UIView *view) {
    if (!view) return NO;
    // Never touch our own theme views or window
    if (view == gLCWallpaperContainer || view == gLCAppTabOverlayBar || [view isKindOfClass:[UIWindow class]]) {
        return NO;
    }
    // Only apply when theme is enabled and a custom wallpaper is active
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL themeEnabled = ([ud objectForKey:kLCThemeEnabledKey] == nil) ? YES : [ud boolForKey:kLCThemeEnabledKey];
    BOOL hasWallpaper = [ud boolForKey:kLCThemeHasWallpaperKey];
    if (!themeEnabled || !hasWallpaper) {
        return NO;
    }

    NSString *clsName = NSStringFromClass([view class]);
    // Make SwiftUI hosting wrappers & scroll/table backgrounds transparent so wallpaper shows through,
    // without touching UIImageView (icons), UILabel (titles), or UITabBar!
    if ([clsName containsString:@"HostingView"] ||
        [view isKindOfClass:[UICollectionView class]] ||
        [view isKindOfClass:[UITableView class]]) {
        return YES;
    }
    return NO;
}

static void (*orig_UIView_setBackgroundColor)(id, SEL, UIColor *);
static void hook_UIView_setBackgroundColor(UIView *self, SEL _cmd, UIColor *color) {
    if (LCShouldMakeContainerTransparent(self)) {
        orig_UIView_setBackgroundColor(self, _cmd, [UIColor clearColor]);
        return;
    }
    orig_UIView_setBackgroundColor(self, _cmd, color);
}

static void (*orig_UIView_didMoveToWindow)(id, SEL);
static void hook_UIView_didMoveToWindow(UIView *self, SEL _cmd) {
    orig_UIView_didMoveToWindow(self, _cmd);
    if (self.window && LCShouldMakeContainerTransparent(self)) {
        orig_UIView_setBackgroundColor(self, @selector(setBackgroundColor:), [UIColor clearColor]);
    }
}

static void LCRefreshExistingContainersTransparency(UIView *root) {
    if (!root) return;
    if (LCShouldMakeContainerTransparent(root)) {
        root.backgroundColor = [UIColor clearColor];
    }
    for (UIView *sub in root.subviews) {
        LCRefreshExistingContainersTransparency(sub);
    }
}

#pragma mark - TabBar Hooks

static void (*orig_UITabBarController_setSelectedIndex)(id, SEL, NSUInteger);
static void hook_UITabBarController_setSelectedIndex(id self, SEL _cmd, NSUInteger index) {
    orig_UITabBarController_setSelectedIndex(self, _cmd, index);
    [[LCAnimeThemeController shared] updateTabVisibility];
}

static void (*orig_UITabBarController_setSelectedViewController)(id, SEL, UIViewController *);
static void hook_UITabBarController_setSelectedViewController(id self, SEL _cmd, UIViewController *vc) {
    orig_UITabBarController_setSelectedViewController(self, _cmd, vc);
    [[LCAnimeThemeController shared] updateTabVisibility];
}

static void (*orig_UITabBar_setSelectedItem)(id, SEL, UITabBarItem *);
static void hook_UITabBar_setSelectedItem(id self, SEL _cmd, UITabBarItem *item) {
    orig_UITabBar_setSelectedItem(self, _cmd, item);
    [[LCAnimeThemeController shared] updateTabVisibility];
}

#pragma mark - LCAnimeThemeController Implementation

@implementation LCAnimeThemeController {
    NSTimer *_syncTimer;
}

+ (instancetype)shared {
    static LCAnimeThemeController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[LCAnimeThemeController alloc] init];
    });
    return instance;
}

- (void)setupInWindow:(UIWindow *)window {
    if (!window) return;
    gLCActiveWindow = window;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kLCThemeEnabledKey] == nil) {
        [ud setBool:YES forKey:kLCThemeEnabledKey];
    }
    if ([ud objectForKey:kLCThemeMaskStyleKey] == nil) {
        [ud setInteger:0 forKey:kLCThemeMaskStyleKey]; // Default: Crystal clear wallpaper (no mint cover)
    }
    if ([ud objectForKey:kLCThemeSakuraEnabledKey] == nil) {
        [ud setBool:YES forKey:kLCThemeSakuraEnabledKey];
    }

    [self installWallpaperLayerInWindow:window];
    [self installAppTabFloatingToolbarInWindow:window];
    [self reloadWallpaperAndStyle];
    [self updateTabVisibility];

    // Lightweight 0.35s guard timer to sync tab visibility even if SwiftUI swaps state internally
    if (!_syncTimer) {
        _syncTimer = [NSTimer scheduledTimerWithTimeInterval:0.35
                                                      target:self
                                                    selector:@selector(updateTabVisibility)
                                                    userInfo:nil
                                                     repeats:YES];
    }
}

#pragma mark - 1. Bottom Wallpaper Layer (Non-interactive, never blocks icons)

- (void)installWallpaperLayerInWindow:(UIWindow *)window {
    if (gLCWallpaperContainer && gLCWallpaperContainer.superview == window) {
        return;
    }
    [gLCWallpaperContainer removeFromSuperview];

    UIView *container = [[UIView alloc] initWithFrame:window.bounds];
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    container.userInteractionEnabled = NO; // Crucial: never intercept touches on Sources/Tweaks/Apps
    container.backgroundColor = [UIColor clearColor];

    UIImageView *imgView = [[UIImageView alloc] initWithFrame:container.bounds];
    imgView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    imgView.contentMode = UIViewContentModeScaleAspectFill;
    imgView.clipsToBounds = YES;
    [container addSubview:imgView];

    UIView *maskView = [[UIView alloc] initWithFrame:container.bounds];
    maskView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    maskView.backgroundColor = [UIColor clearColor];
    [container addSubview:maskView];

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:blur];
    blurView.frame = container.bounds;
    blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blurView.hidden = YES;
    [container addSubview:blurView];

    [window insertSubview:container atIndex:0];

    gLCWallpaperContainer = container;
    gLCWallpaperImageView = imgView;
    gLCWallpaperMaskView  = maskView;
    gLCBlurEffectView     = blurView;
}

- (void)updateSakuraParticlesEnabled:(BOOL)enabled {
    if (!gLCWallpaperContainer) return;

    if (!enabled) {
        [gLCSakuraEmitter removeFromSuperlayer];
        gLCSakuraEmitter = nil;
        return;
    }
    if (gLCSakuraEmitter) return;

    // Generate soft pink petal image programmatically (zero external asset dependency)
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0);
    UIBezierPath *petal = [UIBezierPath bezierPath];
    [petal moveToPoint:CGPointMake(8, 1)];
    [petal addQuadCurveToPoint:CGPointMake(8, 15) controlPoint:CGPointMake(16, 6)];
    [petal addQuadCurveToPoint:CGPointMake(8, 1) controlPoint:CGPointMake(0, 6)];
    [[UIColor colorWithRed:1.0 green:0.76 blue:0.86 alpha:0.85] setFill];
    [petal fill];
    UIImage *petalImg = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    CAEmitterLayer *emitter = [CAEmitterLayer layer];
    emitter.emitterPosition = CGPointMake(gLCWallpaperContainer.bounds.size.width * 0.5, -10);
    emitter.emitterSize = CGSizeMake(gLCWallpaperContainer.bounds.size.width, 1);
    emitter.emitterShape = kCAEmitterLayerLine;

    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    cell.contents = (__bridge id)petalImg.CGImage;
    cell.birthRate = 2.2;
    cell.lifetime = 14.0;
    cell.velocity = 32.0;
    cell.velocityRange = 18.0;
    cell.yAcceleration = 6.0;
    cell.xAcceleration = 4.0;
    cell.emissionRange = M_PI * 0.25;
    cell.spin = 0.6;
    cell.spinRange = 1.2;
    cell.scale = 0.55;
    cell.scaleRange = 0.25;
    cell.alphaSpeed = -0.05;

    emitter.emitterCells = @[cell];
    [gLCWallpaperContainer.layer addSublayer:emitter];
    gLCSakuraEmitter = emitter;
}

- (void)reloadWallpaperAndStyle {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL themeEnabled = [ud boolForKey:kLCThemeEnabledKey];
    NSInteger maskStyle = [ud integerForKey:kLCThemeMaskStyleKey];
    BOOL sakuraEnabled = [ud boolForKey:kLCThemeSakuraEnabledKey];

    if (!themeEnabled) {
        gLCWallpaperContainer.hidden = YES;
        [self updateSakuraParticlesEnabled:NO];
        return;
    }

    gLCWallpaperContainer.hidden = NO;

    NSString *wpPath = LCWallpaperFilePath();
    UIImage *savedImage = [UIImage imageWithContentsOfFile:wpPath];
    if (savedImage) {
        [ud setBool:YES forKey:kLCThemeHasWallpaperKey];
        gLCWallpaperImageView.image = savedImage;
        gLCWallpaperImageView.hidden = NO;
        // Make SwiftUI containers transparent so wallpaper shines through cleanly
        LCRefreshExistingContainersTransparency(LCGetKeyWindow());
    } else {
        [ud setBool:NO forKey:kLCThemeHasWallpaperKey];
        gLCWallpaperImageView.image = nil;
        gLCWallpaperImageView.hidden = YES;
    }

    // Apply mask style (0 = HD clear, 1 = soft light tint, 2 = frosted glass blur)
    if (maskStyle == 0) {
        gLCWallpaperMaskView.backgroundColor = [UIColor clearColor];
        gLCBlurEffectView.hidden = YES;
    } else if (maskStyle == 1) {
        gLCWallpaperMaskView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
        gLCBlurEffectView.hidden = YES;
    } else {
        gLCWallpaperMaskView.backgroundColor = [UIColor clearColor];
        gLCBlurEffectView.hidden = NO;
    }

    [self updateSakuraParticlesEnabled:sakuraEnabled];
}

#pragma mark - 2. App-Tab-Only Theme Control Pill (Hidden on 源 / 模块 / 设置)

- (void)installAppTabFloatingToolbarInWindow:(UIWindow *)window {
    if (gLCAppTabOverlayBar && gLCAppTabOverlayBar.superview == window) {
        return;
    }
    [gLCAppTabOverlayBar removeFromSuperview];

    // Compact floating pill positioned cleanly above the tab bar on the right side,
    // ONLY visible when the "App" tab is selected!
    CGFloat pillW = 86.0;
    CGFloat pillH = 34.0;
    CGFloat safeBottom = window.safeAreaInsets.bottom > 0 ? window.safeAreaInsets.bottom : 20.0;
    CGFloat x = window.bounds.size.width - pillW - 14.0;
    CGFloat y = window.bounds.size.height - safeBottom - 56.0 - pillH;

    UIButton *themeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    themeBtn.frame = CGRectMake(x, y, pillW, pillH);
    themeBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    themeBtn.backgroundColor = [UIColor colorWithRed:0.18 green:0.72 blue:0.48 alpha:0.90];
    themeBtn.layer.cornerRadius = pillH * 0.5;
    themeBtn.layer.shadowColor = [UIColor blackColor].CGColor;
    themeBtn.layer.shadowOpacity = 0.16;
    themeBtn.layer.shadowOffset = CGSizeMake(0, 3);
    themeBtn.layer.shadowRadius = 6.0;

    [themeBtn setTitle:@"🎨 主题" forState:UIControlStateNormal];
    [themeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    themeBtn.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    [themeBtn addTarget:self action:@selector(presentThemeSettingsMenu) forControlEvents:UIControlEventTouchUpInside];

    // Allow dragging the pill vertically/horizontally so it never blocks any App icon
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePillPan:)];
    [themeBtn addGestureRecognizer:pan];

    [window addSubview:themeBtn];
    gLCAppTabOverlayBar = themeBtn;
}

- (void)handlePillPan:(UIPanGestureRecognizer *)pan {
    UIView *view = pan.view;
    UIView *superview = view.superview;
    if (!view || !superview) return;

    CGPoint delta = [pan translationInView:superview];
    CGPoint center = CGPointMake(view.center.x + delta.x, view.center.y + delta.y);
    CGFloat halfW = view.bounds.size.width * 0.5;
    CGFloat halfH = view.bounds.size.height * 0.5;
    center.x = MAX(halfW + 8, MIN(superview.bounds.size.width - halfW - 8, center.x));
    center.y = MAX(halfH + 44, MIN(superview.bounds.size.height - halfH - 50, center.y));
    view.center = center;
    [pan setTranslation:CGPointZero inView:superview];
}

- (void)updateTabVisibility {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gLCAppTabOverlayBar) return;
        BOOL onAppTab = LCIsCurrentlyOnAppTab();
        gLCAppTabOverlayBar.hidden = !onAppTab;
        gLCAppTabOverlayBar.userInteractionEnabled = onAppTab;
    });
}

#pragma mark - 3. Theme Settings Menu & Custom Wallpaper Picker

- (void)presentThemeSettingsMenu {
    UIViewController *topVC = LCTopMostViewController(LCGetKeyWindow().rootViewController);
    if (!topVC) return;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL themeEnabled = [ud boolForKey:kLCThemeEnabledKey];
    NSInteger maskStyle = [ud integerForKey:kLCThemeMaskStyleKey];
    BOOL sakuraEnabled = [ud boolForKey:kLCThemeSakuraEnabledKey];
    BOOL hasWallpaper = [[NSFileManager defaultManager] fileExistsAtPath:LCWallpaperFilePath()];

    NSString *maskName = (maskStyle == 0) ? @"高清原图 (无遮罩)" : (maskStyle == 1 ? @"轻度柔光 (20%)" : @"毛玻璃磨砂");

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"LAC 主题与壁纸设置"
                                                                   message:@"自定义控制栏已隔离，仅在「App」页显示，绝不遮挡「源」与「模块」图标。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    // 1. Import Custom Wallpaper from Photos
    [sheet addAction:[UIAlertAction actionWithTitle:@"🖼 导入自定义壁纸 (相册选图)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [self openPhotoPickerFromViewController:topVC];
    }]];

    // 2. Cycle Wallpaper Mask / Blur Mode
    [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"✨ 壁纸遮罩模式：%@", maskName]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        NSInteger nextStyle = (maskStyle + 1) % 3;
        [ud setInteger:nextStyle forKey:kLCThemeMaskStyleKey];
        [ud synchronize];
        [self reloadWallpaperAndStyle];
    }]];

    // 3. Toggle Sakura Petals
    [sheet addAction:[UIAlertAction actionWithTitle:sakuraEnabled ? @"🌸 樱花飘落特效：已开启" : @"🌸 樱花飘落特效：已关闭"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [ud setBool:!sakuraEnabled forKey:kLCThemeSakuraEnabledKey];
        [ud synchronize];
        [self reloadWallpaperAndStyle];
    }]];

    // 4. Toggle Theme / Native Mode
    [sheet addAction:[UIAlertAction actionWithTitle:themeEnabled ? @"🔄 切换为原版纯享模式" : @"🎨 启用主题壁纸模式"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [ud setBool:!themeEnabled forKey:kLCThemeEnabledKey];
        [ud synchronize];
        [self reloadWallpaperAndStyle];
    }]];

    // 5. Remove Custom Wallpaper
    if (hasWallpaper) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"🗑 清除当前自定义壁纸"
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(UIAlertAction * _Nonnull action) {
            [[NSFileManager defaultManager] removeItemAtPath:LCWallpaperFilePath() error:nil];
            [ud setBool:NO forKey:kLCThemeHasWallpaperKey];
            [ud synchronize];
            [self reloadWallpaperAndStyle];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    // iPad / macCatalyst popover safety
    if (sheet.popoverPresentationController && gLCAppTabOverlayBar) {
        sheet.popoverPresentationController.sourceView = gLCAppTabOverlayBar;
        sheet.popoverPresentationController.sourceRect = gLCAppTabOverlayBar.bounds;
    }

    [topVC presentViewController:sheet animated:YES completion:nil];
}

- (void)openPhotoPickerFromViewController:(UIViewController *)vc {
    if (@available(iOS 14.0, *)) {
        PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
        config.selectionLimit = 1;
        config.filter = [PHPickerFilter imagesFilter];

        PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
        picker.delegate = self;
        [vc presentViewController:picker animated:YES completion:nil];
    } else {
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.delegate = self;
        [vc presentViewController:picker animated:YES completion:nil];
    }
}

- (void)saveAndApplyPickedImage:(UIImage *)image {
    if (!image) return;
    NSData *pngData = UIImagePNGRepresentation(image);
    if (!pngData) {
        pngData = UIImageJPEGRepresentation(image, 0.95);
    }
    if (!pngData) return;

    NSString *destPath = LCWallpaperFilePath();
    BOOL ok = [pngData writeToFile:destPath atomically:YES];
    if (ok) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud setBool:YES forKey:kLCThemeEnabledKey];
        [ud setBool:YES forKey:kLCThemeHasWallpaperKey];
        [ud setInteger:0 forKey:kLCThemeMaskStyleKey]; // Immediately show crystal clear wallpaper
        [ud synchronize];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadWallpaperAndStyle];
        });
    }
}

#pragma mark - PHPickerViewControllerDelegate

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14.0)) {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *first = results.firstObject;
    if (!first) return;

    if ([first.itemProvider canLoadObjectOfClass:[UIImage class]]) {
        [first.itemProvider loadObjectOfClass:[UIImage class] completionHandler:^(__kindof id<NSItemProviderReading> _Nullable object, NSError * _Nullable error) {
            if ([object isKindOfClass:[UIImage class]]) {
                [self saveAndApplyPickedImage:(UIImage *)object];
            }
        }];
    }
}

#pragma mark - UIImagePickerControllerDelegate

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    [picker dismissViewControllerAnimated:YES completion:nil];
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [self saveAndApplyPickedImage:img];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - Constructor & Runtime Swizzling

static void LCInstallHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // 1. TabBar selection hooks
        Method mIdx = class_getInstanceMethod([UITabBarController class], @selector(setSelectedIndex:));
        if (mIdx) {
            orig_UITabBarController_setSelectedIndex = (void (*)(id, SEL, NSUInteger))method_getImplementation(mIdx);
            method_setImplementation(mIdx, (IMP)hook_UITabBarController_setSelectedIndex);
        }

        Method mVC = class_getInstanceMethod([UITabBarController class], @selector(setSelectedViewController:));
        if (mVC) {
            orig_UITabBarController_setSelectedViewController = (void (*)(id, SEL, UIViewController *))method_getImplementation(mVC);
            method_setImplementation(mVC, (IMP)hook_UITabBarController_setSelectedViewController);
        }

        Method mItem = class_getInstanceMethod([UITabBar class], @selector(setSelectedItem:));
        if (mItem) {
            orig_UITabBar_setSelectedItem = (void (*)(id, SEL, UITabBarItem *))method_getImplementation(mItem);
            method_setImplementation(mItem, (IMP)hook_UITabBar_setSelectedItem);
        }

        // 2. Container transparency hooks (only active when custom wallpaper is set)
        Method mBg = class_getInstanceMethod([UIView class], @selector(setBackgroundColor:));
        if (mBg) {
            orig_UIView_setBackgroundColor = (void (*)(id, SEL, UIColor *))method_getImplementation(mBg);
            method_setImplementation(mBg, (IMP)hook_UIView_setBackgroundColor);
        }

        Method mWin = class_getInstanceMethod([UIView class], @selector(didMoveToWindow));
        if (mWin) {
            orig_UIView_didMoveToWindow = (void (*)(id, SEL))method_getImplementation(mWin);
            method_setImplementation(mWin, (IMP)hook_UIView_didMoveToWindow);
        }
    });
}

__attribute__((constructor))
static void LCAnimeThemeEntry(void) {
    LCInstallHooks();

    [[NSNotificationCenter defaultCenter] addObserverForName:UISceneDidActivateNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification * _Nonnull note) {
        if ([note.object isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)note.object;
            UIWindow *targetWin = nil;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) { targetWin = w; break; }
            }
            if (!targetWin) targetWin = ws.windows.firstObject;
            if (targetWin) {
                [[LCAnimeThemeController shared] setupInWindow:targetWin];
            }
        }
    }];
}
