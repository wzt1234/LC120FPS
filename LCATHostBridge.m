//
//  LCATHostBridge.m
//  LCAnimeTheme Modular Architecture
//

#import "LCATHostBridge.h"
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>

@implementation LCATAppEntry
@end

#pragma mark - Global Window & Tab Detection

UIWindow * _Nullable LCATGetActiveKeyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            scene.activationState == UISceneActivationStateForegroundActive) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
    return nil;
}

UIViewController * _Nullable LCATGetTopViewController(UIViewController * _Nullable root) {
    if (!root) return nil;
    while (root.presentedViewController) {
        root = root.presentedViewController;
    }
    if ([root isKindOfClass:[UINavigationController class]]) {
        return LCATGetTopViewController(((UINavigationController *)root).visibleViewController);
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        return LCATGetTopViewController(((UITabBarController *)root).selectedViewController);
    }
    return root;
}

UITabBarController * _Nullable LCATFindTabBarController(UIViewController * _Nullable vc) {
    if (!vc) return nil;
    if ([vc isKindOfClass:[UITabBarController class]]) {
        return (UITabBarController *)vc;
    }
    for (UIViewController *child in vc.childViewControllers) {
        UITabBarController *found = LCATFindTabBarController(child);
        if (found) return found;
    }
    return nil;
}

BOOL LCATIsCurrentlyOnAppTab(void) {
    UIWindow *win = LCATGetActiveKeyWindow();
    if (!win) return NO;

    UITabBarController *tabVC = LCATFindTabBarController(win.rootViewController);
    if (!tabVC) return NO;

    // Auto-hide custom desktop overlay whenever a sheet/alert/picker is presented
    if (tabVC.presentedViewController != nil) {
        return NO;
    }

    UITabBarItem *selectedItem = tabVC.tabBar.selectedItem;
    NSString *title = selectedItem.title ?: tabVC.selectedViewController.tabBarItem.title ?: @"";

    // Explicit positive match for "App" tab
    if ([title isEqualToString:@"App"] ||
        [title isEqualToString:@"Apps"] ||
        [title isEqualToString:@"应用"] ||
        [title isEqualToString:@"程序"]) {
        return YES;
    }

    // Explicit negative match for "源" (Sources), "模块" (Tweaks), "设置" (Settings)
    if ([title containsString:@"源"] ||
        [title containsString:@"模块"] ||
        [title containsString:@"设置"] ||
        [title containsString:@"Source"] ||
        [title containsString:@"Tweak"] ||
        [title containsString:@"Setting"]) {
        return NO;
    }

    // Index fallback:
    // 4-tab layout: [0: 源, 1: App, 2: 模块, 3: 设置] -> App is index 1
    // 3-tab layout: [0: App, 1: 模块, 2: 设置] -> App is index 0
    NSUInteger count = tabVC.tabBar.items.count;
    NSUInteger expectedAppIndex = (count >= 4) ? 1 : 0;
    return (tabVC.selectedIndex == expectedAppIndex);
}

NSString *LCATWallpaperDocumentsPath(void) {
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *base = docs.firstObject ?: NSTemporaryDirectory();
    return [base stringByAppendingPathComponent:kLCATWallpaperFilename];
}

UIImage * _Nullable LCATLoadSavedWallpaperImage(void) {
    NSData *data = [NSData dataWithContentsOfFile:LCATWallpaperDocumentsPath()];
    if (!data || data.length == 0) return nil;

    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return [UIImage imageWithData:data];

    size_t count = CGImageSourceGetCount(source);
    if (count <= 1) {
        CFRelease(source);
        return [UIImage imageWithData:data];
    }

    NSMutableArray<UIImage *> *frames = [NSMutableArray arrayWithCapacity:count];
    NSTimeInterval duration = 0.0;
    for (size_t i = 0; i < count; i++) {
        CGImageRef cgImg = CGImageSourceCreateImageAtIndex(source, i, NULL);
        if (!cgImg) continue;
        NSTimeInterval delay = 0.1;
        CFDictionaryRef props = CGImageSourceCopyPropertiesAtIndex(source, i, NULL);
        if (props) {
            CFDictionaryRef gif = CFDictionaryGetValue(props, kCGImagePropertyGIFDictionary);
            if (gif) {
                NSNumber *unclamped = (__bridge NSNumber *)CFDictionaryGetValue(gif, kCGImagePropertyGIFUnclampedDelayTime);
                NSNumber *d = (__bridge NSNumber *)CFDictionaryGetValue(gif, kCGImagePropertyGIFDelayTime);
                double v = (unclamped && unclamped.doubleValue > 0) ? unclamped.doubleValue : d.doubleValue;
                if (v > 0.011) delay = v;
            }
            CFRelease(props);
        }
        duration += delay;
        [frames addObject:[UIImage imageWithCGImage:cgImg]];
        CGImageRelease(cgImg);
    }
    CFRelease(source);
    if (frames.count == 0) return [UIImage imageWithData:data];
    return [UIImage animatedImageWithImages:frames duration:(duration > 0 ? duration : frames.count * 0.1)];
}

#pragma mark - Runtime Swizzling (TabBar & SwiftUI Container Transparency)

static BOOL LCATShouldMakeViewTransparent(UIView *view) {
    if (!view || [view isKindOfClass:[UIWindow class]]) return NO;
    // Tag 98000..98999 reserved for our own theme views
    if (view.tag >= 98000 && view.tag <= 98999) return NO;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL enabled = ([ud objectForKey:kLCATEnabledKey] == nil) ? YES : [ud boolForKey:kLCATEnabledKey];
    BOOL hasWP = [ud boolForKey:kLCATHasWallpaperKey];
    if (!enabled || !hasWP) return NO;

    NSString *clsName = NSStringFromClass([view class]);
    if ([clsName containsString:@"HostingView"] ||
        [view isKindOfClass:[UICollectionView class]] ||
        [view isKindOfClass:[UITableView class]]) {
        return YES;
    }
    return NO;
}

static void (*orig_UIView_setBackgroundColor)(id, SEL, UIColor *);
static void hook_UIView_setBackgroundColor(UIView *self, SEL _cmd, UIColor *color) {
    if (LCATShouldMakeViewTransparent(self)) {
        orig_UIView_setBackgroundColor(self, _cmd, [UIColor clearColor]);
        return;
    }
    orig_UIView_setBackgroundColor(self, _cmd, color);
}

static void (*orig_UIView_didMoveToWindow)(id, SEL);
static void hook_UIView_didMoveToWindow(UIView *self, SEL _cmd) {
    orig_UIView_didMoveToWindow(self, _cmd);
    if (self.window && LCATShouldMakeViewTransparent(self)) {
        orig_UIView_setBackgroundColor(self, @selector(setBackgroundColor:), [UIColor clearColor]);
    }
}

static void (*orig_TabVC_setSelectedIndex)(id, SEL, NSUInteger);
static void hook_TabVC_setSelectedIndex(id self, SEL _cmd, NSUInteger idx) {
    orig_TabVC_setSelectedIndex(self, _cmd, idx);
    [[NSNotificationCenter defaultCenter] postNotificationName:kLCATDidChangeTabNotification object:nil];
}

static void (*orig_TabVC_setSelectedVC)(id, SEL, UIViewController *);
static void hook_TabVC_setSelectedVC(id self, SEL _cmd, UIViewController *vc) {
    orig_TabVC_setSelectedVC(self, _cmd, vc);
    [[NSNotificationCenter defaultCenter] postNotificationName:kLCATDidChangeTabNotification object:nil];
}

static void (*orig_TabBar_setSelectedItem)(id, SEL, UITabBarItem *);
static void hook_TabBar_setSelectedItem(id self, SEL _cmd, UITabBarItem *item) {
    orig_TabBar_setSelectedItem(self, _cmd, item);
    [[NSNotificationCenter defaultCenter] postNotificationName:kLCATDidChangeTabNotification object:nil];
}

#pragma mark - LCATHostBridge Implementation

@implementation LCATHostBridge

+ (instancetype)shared {
    static LCATHostBridge *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[LCATHostBridge alloc] init];
    });
    return inst;
}

- (void)installRuntimeHooks {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method m1 = class_getInstanceMethod([UITabBarController class], @selector(setSelectedIndex:));
        if (m1) {
            orig_TabVC_setSelectedIndex = (void (*)(id, SEL, NSUInteger))method_getImplementation(m1);
            method_setImplementation(m1, (IMP)hook_TabVC_setSelectedIndex);
        }
        Method m2 = class_getInstanceMethod([UITabBarController class], @selector(setSelectedViewController:));
        if (m2) {
            orig_TabVC_setSelectedVC = (void (*)(id, SEL, UIViewController *))method_getImplementation(m2);
            method_setImplementation(m2, (IMP)hook_TabVC_setSelectedVC);
        }
        Method m3 = class_getInstanceMethod([UITabBar class], @selector(setSelectedItem:));
        if (m3) {
            orig_TabBar_setSelectedItem = (void (*)(id, SEL, UITabBarItem *))method_getImplementation(m3);
            method_setImplementation(m3, (IMP)hook_TabBar_setSelectedItem);
        }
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

- (NSArray<LCATAppEntry *> *)scanInstalledContainerApps {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *appsDir = [docs.firstObject stringByAppendingPathComponent:@"Applications"];

    NSMutableArray<LCATAppEntry *> *results = [NSMutableArray array];
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:appsDir error:nil];
    if (!entries) return results;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSArray<NSString *> *pinnedList = [ud arrayForKey:kLCATPinnedAppsKey] ?: @[];
    NSDictionary<NSString *, NSString *> *catMap = [ud dictionaryForKey:kLCATAppCategoryMapKey] ?: @{};

    for (NSString *entry in entries) {
        if (![entry hasSuffix:@".app"]) continue;
        NSString *appFolder = [appsDir stringByAppendingPathComponent:entry];
        NSString *plistPath = [appFolder stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        if (!info) continue;

        NSString *bundleId = info[@"CFBundleIdentifier"] ?: entry;
        NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: [entry stringByDeletingPathExtension];
        NSString *ver = info[@"CFBundleShortVersionString"] ?: info[@"CFBundleVersion"] ?: @"1.0";

        LCATAppEntry *item = [[LCATAppEntry alloc] init];
        item.bundleId = bundleId;
        item.displayName = name;
        item.versionString = ver;
        item.folderPath = appFolder;
        item.isPinned = [pinnedList containsObject:bundleId] || [pinnedList containsObject:entry];
        item.iconImage = [self loadIconForAppFolder:appFolder infoDict:info];

        if (catMap[bundleId]) {
            item.category = catMap[bundleId];
        } else {
            item.category = [self inferCategoryForAppName:name bundleId:bundleId];
        }

        [results addObject:item];
    }

    return results;
}

- (nullable UIImage *)loadIconForAppFolder:(NSString *)appFolder infoDict:(NSDictionary *)info {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];

    NSDictionary *iconsDict = info[@"CFBundleIcons"];
    NSDictionary *primaryIcon = iconsDict[@"CFBundlePrimaryIcon"];
    NSArray<NSString *> *iconFiles = primaryIcon[@"CFBundleIconFiles"];
    if ([iconFiles isKindOfClass:[NSArray class]]) {
        for (NSString *prefix in iconFiles.reverseObjectEnumerator) {
            [candidates addObject:[NSString stringWithFormat:@"%@@3x.png", prefix]];
            [candidates addObject:[NSString stringWithFormat:@"%@@2x.png", prefix]];
            [candidates addObject:[NSString stringWithFormat:@"%@.png", prefix]];
        }
    }
    [candidates addObjectsFromArray:@[@"AppIcon60x60@3x.png", @"AppIcon60x60@2x.png", @"AppIcon76x76@2x~ipad.png", @"Icon.png"]];

    for (NSString *fileName in candidates) {
        NSString *fullPath = [appFolder stringByAppendingPathComponent:fileName];
        if ([fm fileExistsAtPath:fullPath]) {
            UIImage *img = [UIImage imageWithContentsOfFile:fullPath];
            if (img) return img;
        }
    }

    // Fallback: pick largest AppIcon*.png in bundle directory
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:appFolder error:nil];
    NSString *bestFile = nil;
    unsigned long long bestSize = 0;
    for (NSString *f in files) {
        if ([f hasPrefix:@"AppIcon"] && [f hasSuffix:@".png"]) {
            NSString *p = [appFolder stringByAppendingPathComponent:f];
            NSDictionary *attrs = [fm attributesOfItemAtPath:p error:nil];
            unsigned long long sz = [attrs fileSize];
            if (sz > bestSize) {
                bestSize = sz;
                bestFile = p;
            }
        }
    }
    if (bestFile) {
        return [UIImage imageWithContentsOfFile:bestFile];
    }
    return nil;
}

- (NSString *)inferCategoryForAppName:(NSString *)name bundleId:(NSString *)bundleId {
    NSString *lower = [[NSString stringWithFormat:@"%@ %@", name, bundleId] lowercaseString];
    if ([lower containsString:@"delta"] || [lower containsString:@"ppsspp"] ||
        [lower containsString:@"emu"] || [lower containsString:@"kirikiroid"] ||
        [lower containsString:@"3ds"] || [lower containsString:@"dolphin"]) {
        return @"模拟器";
    }
    if ([lower containsString:@"troll"] || [lower containsString:@"decrypt"] ||
        [lower containsString:@"解密"] || [lower containsString:@"camera"] ||
        [lower containsString:@"面板"] || [lower containsString:@"tool"]) {
        return @"工具";
    }
    if ([lower containsString:@"game"] || [lower containsString:@"genshin"] ||
        [lower containsString:@"honkai"] || [lower containsString:@"pubg"]) {
        return @"大型游戏";
    }
    return @"全部";
}

- (void)launchContainerApp:(LCATAppEntry *)app withJIT:(BOOL)enableJIT {
    if (!app) return;
    NSString *folderName = [app.folderPath lastPathComponent];
    NSString *encoded = [folderName stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    NSString *urlStr = enableJIT
        ? [NSString stringWithFormat:@"livecontainer://livecontainer-launch?bundle-name=%@&jit=1", encoded]
        : [NSString stringWithFormat:@"livecontainer://livecontainer-launch?bundle-name=%@", encoded];

    NSURL *url = [NSURL URLWithString:urlStr];
    if (url) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

- (void)triggerHostJITAction {
    NSURL *jitURL = [NSURL URLWithString:@"livecontainer://enable-jit"];
    if (jitURL && [[UIApplication sharedApplication] canOpenURL:jitURL]) {
        [[UIApplication sharedApplication] openURL:jitURL options:@{} completionHandler:nil];
    }
}

- (void)refreshHostContainerTransparency {
    UIWindow *win = LCATGetActiveKeyWindow();
    if (!win) return;
    [self clearContainersRecursively:win];
}

- (void)clearContainersRecursively:(UIView *)view {
    if (!view) return;
    if (LCATShouldMakeViewTransparent(view)) {
        view.backgroundColor = [UIColor clearColor];
    }
    for (UIView *sub in view.subviews) {
        [self clearContainersRecursively:sub];
    }
}

@end
