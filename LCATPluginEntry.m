//
//  LCATPluginEntry.m
//  LCAnimeTheme Modular Architecture Entrypoint
//

#import "LCATSharedConfig.h"
#import "LCATHostBridge.h"
#import "LCATWallpaperRenderer.h"
#import "LCATAppDesktopOverlay.h"

static void LCATBootstrapOnWindow(UIWindow *window) {
    if (!window) return;
    [[LCATWallpaperRenderer shared] installInWindow:window];
    [[LCATAppDesktopOverlay shared] installInWindow:window];
}

__attribute__((constructor))
static void LCAnimeThemeModularEntry(void) {
    [[LCATHostBridge shared] installRuntimeHooks];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];

    [nc addObserverForName:UISceneDidActivateNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        if ([note.object isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)note.object;
            UIWindow *target = nil;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) { target = w; break; }
            }
            if (!target) target = ws.windows.firstObject;
            LCATBootstrapOnWindow(target);
        }
    }];

    [nc addObserverForName:kLCATDidChangeTabNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        [[LCATAppDesktopOverlay shared] syncVisibilityWithCurrentTab];
    }];

    [nc addObserverForName:kLCATDidUpdateWallpaperNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
        [[LCATHostBridge shared] refreshHostContainerTransparency];
    }];
}
