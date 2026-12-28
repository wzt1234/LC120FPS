//
//  LCATAppDesktopOverlay.h
//  Full desktop launcher UI with toolbar (原版 / 布局 / 排序 / JIT / 主题),
//  search bar, category pills (全部 / ★ 置顶 / 大型游戏 / 模拟器 / 工具 / + 分类),
//  and 4-column icon grid / 2-column card layout.
//  STRICTLY isolated to the "App" tab so "源" (Sources) and "模块" (Tweaks) are NEVER covered.
//

#import "LCATSharedConfig.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCATAppDesktopOverlay : NSObject

+ (instancetype)shared;
- (void)installInWindow:(UIWindow *)window;
- (void)syncVisibilityWithCurrentTab;
- (void)reloadAppsAndLayout;

@end

NS_ASSUME_NONNULL_END
