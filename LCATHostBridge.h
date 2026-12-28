//
//  LCATHostBridge.h
//  Bridges LiveContainer's Documents/Applications container, JIT URL scheme,
//  TabBar selection swizzling, and SwiftUI container transparency.
//

#import "LCATSharedConfig.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCATHostBridge : NSObject

+ (instancetype)shared;
- (void)installRuntimeHooks;

/// Scans LiveContainer's Documents/Applications directory for installed apps & icons.
- (NSArray<LCATAppEntry *> *)scanInstalledContainerApps;

/// Launches an app inside LiveContainer via livecontainer:// URL scheme (supports JIT flag).
- (void)launchContainerApp:(LCATAppEntry *)app withJIT:(BOOL)enableJIT;

/// Triggers LiveContainer's native JIT enablement flow (StikDebug / JIT scheme).
- (void)triggerHostJITAction;

/// Forces SwiftUI HostingViews & collection/table backgrounds to clearColor when wallpaper is active,
/// without touching UIImageView (native source/tweak icons) or UITabBar.
- (void)refreshHostContainerTransparency;

@end

NS_ASSUME_NONNULL_END
