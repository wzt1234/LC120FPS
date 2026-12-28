//
//  LCATSharedConfig.h
//  LCAnimeTheme Modular Architecture (3.18.1+ App-Tab Isolated & Wallpaper Fixed)
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Persistent UserDefaults keys
static NSString * const kLCATEnabledKey             = @"LCAT_Modular_Enabled_v4";
static NSString * const kLCATClassicModeKey         = @"LCAT_Modular_ClassicMode_v4";   // YES = 原版原生视图, NO = 魔改桌面
static NSString * const kLCATGridColumnsKey         = @"LCAT_Modular_GridColumns_v4";   // 4 = 四列图标, 2 = 双列卡片
static NSString * const kLCATSortAscendingKey       = @"LCAT_Modular_SortAsc_v4";
static NSString * const kLCATSelectedCategoryKey    = @"LCAT_Modular_Category_v4";
static NSString * const kLCATCustomCategoriesKey    = @"LCAT_Modular_CustomCats_v4";
static NSString * const kLCATPinnedAppsKey          = @"LCAT_Modular_PinnedApps_v4";
static NSString * const kLCATAppCategoryMapKey      = @"LCAT_Modular_AppCatMap_v4";

// Wallpaper & Visual Effects keys
static NSString * const kLCATHasWallpaperKey        = @"LCAT_Modular_HasWallpaper_v4";
static NSString * const kLCATWallpaperMaskModeKey   = @"LCAT_Modular_MaskMode_v4";      // 0: 高清原图, 1: 轻度柔光, 2: 毛玻璃, 3: 薄荷绿轻渐变
static NSString * const kLCATWallpaperBlurAlphaKey  = @"LCAT_Modular_BlurAlpha_v4";
static NSString * const kLCATSakuraEnabledKey       = @"LCAT_Modular_Sakura_v4";
static NSString * const kLCAT120HzEnabledKey        = @"LCAT_Modular_120Hz_v4";
static NSString * const kLCATWallpaperFilename      = @"LCAT_CustomWallpaper_v4.dat";

// Notifications for cross-module synchronization
static NSString * const kLCATDidUpdateStateNotification     = @"LCATDidUpdateStateNotification";
static NSString * const kLCATDidUpdateWallpaperNotification = @"LCATDidUpdateWallpaperNotification";
static NSString * const kLCATDidChangeTabNotification       = @"LCATDidChangeTabNotification";

@interface LCATAppEntry : NSObject
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy, nullable) NSString *versionString;
@property (nonatomic, copy) NSString *folderPath;
@property (nonatomic, strong, nullable) UIImage *iconImage;
@property (nonatomic, copy) NSString *category;
@property (nonatomic, assign) BOOL isPinned;
@end

// Global helper functions implemented in LCATHostBridge.m
UIWindow * _Nullable LCATGetActiveKeyWindow(void);
UIViewController * _Nullable LCATGetTopViewController(UIViewController * _Nullable root);
UITabBarController * _Nullable LCATFindTabBarController(UIViewController * _Nullable vc);

/// Returns YES ONLY when the bottom tab bar is actively on the "App" tab
/// and no modal sheet/alert is currently presented.
/// Returns NO on "源" (Sources), "模块" (Tweaks), and "设置" (Settings).
BOOL LCATIsCurrentlyOnAppTab(void);

NSString *LCATWallpaperDocumentsPath(void);
UIImage * _Nullable LCATLoadSavedWallpaperImage(void);

NS_ASSUME_NONNULL_END
