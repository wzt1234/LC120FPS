//
//  LCATWallpaperRenderer.h
//  Manages bottom wallpaper layer (Static / GIF), mask modes, blur, Sakura particles, and 120Hz ProMotion.
//

#import "LCATSharedConfig.h"
#import <PhotosUI/PhotosUI.h>

NS_ASSUME_NONNULL_BEGIN

@interface LCATWallpaperRenderer : NSObject <PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>

+ (instancetype)shared;
- (void)installInWindow:(UIWindow *)window;
- (void)reloadAppearance;
- (void)presentPhotoPickerFromViewController:(UIViewController *)vc;
- (void)clearSavedWallpaper;

@end

NS_ASSUME_NONNULL_END
