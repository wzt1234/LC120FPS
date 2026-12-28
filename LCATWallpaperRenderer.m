//
//  LCATWallpaperRenderer.m
//  LCAnimeTheme Modular Architecture
//

#import "LCATWallpaperRenderer.h"
#import "LCATHostBridge.h"
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation LCATWallpaperRenderer {
    __weak UIWindow           *_hostWindow;
    __weak UIView             *_rootContainer;
    __weak UIImageView        *_wallpaperImageView;
    __weak UIView             *_gradientOrTintView;
    __weak CAGradientLayer    *_mintGradientLayer;
    __weak UIVisualEffectView *_blurEffectView;
    __weak CAEmitterLayer     *_sakuraEmitter;
    CADisplayLink             *_displayLink;
}

+ (instancetype)shared {
    static LCATWallpaperRenderer *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[LCATWallpaperRenderer alloc] init];
    });
    return inst;
}

- (void)installInWindow:(UIWindow *)window {
    if (!window) return;
    _hostWindow = window;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kLCATEnabledKey] == nil)           [ud setBool:YES forKey:kLCATEnabledKey];
    if ([ud objectForKey:kLCATWallpaperMaskModeKey] == nil) [ud setInteger:0 forKey:kLCATWallpaperMaskModeKey]; // Default: Clear HD wallpaper
    if ([ud objectForKey:kLCATSakuraEnabledKey] == nil)     [ud setBool:YES forKey:kLCATSakuraEnabledKey];
    if ([ud objectForKey:kLCAT120HzEnabledKey] == nil)      [ud setBool:YES forKey:kLCAT120HzEnabledKey];

    if (_rootContainer && _rootContainer.superview == window) {
        [self reloadAppearance];
        return;
    }

    [_rootContainer removeFromSuperview];

    UIView *container = [[UIView alloc] initWithFrame:window.bounds];
    container.tag = 98001;
    container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    container.userInteractionEnabled = NO; // Crucial: never intercept touches on Sources/Tweaks/Apps
    container.backgroundColor = [UIColor clearColor];

    UIImageView *imgView = [[UIImageView alloc] initWithFrame:container.bounds];
    imgView.tag = 98002;
    imgView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    imgView.contentMode = UIViewContentModeScaleAspectFill;
    imgView.clipsToBounds = YES;
    [container addSubview:imgView];

    UIView *tintView = [[UIView alloc] initWithFrame:container.bounds];
    tintView.tag = 98003;
    tintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tintView.backgroundColor = [UIColor clearColor];
    [container addSubview:tintView];

    CAGradientLayer *mintGrad = [CAGradientLayer layer];
    mintGrad.frame = container.bounds;
    mintGrad.colors = @[
        (__bridge id)[UIColor colorWithRed:0.86 green:0.97 blue:0.91 alpha:0.88].CGColor,
        (__bridge id)[UIColor colorWithRed:0.76 green:0.94 blue:0.85 alpha:0.88].CGColor
    ];
    mintGrad.startPoint = CGPointMake(0.2, 0.0);
    mintGrad.endPoint = CGPointMake(0.8, 1.0);
    mintGrad.hidden = YES;
    [tintView.layer addSublayer:mintGrad];

    UIVisualEffectView *blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialLight]];
    blurView.tag = 98004;
    blurView.frame = container.bounds;
    blurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    blurView.hidden = YES;
    [container addSubview:blurView];

    [window insertSubview:container atIndex:0];

    _rootContainer      = container;
    _wallpaperImageView = imgView;
    _gradientOrTintView = tintView;
    _mintGradientLayer  = mintGrad;
    _blurEffectView     = blurView;

    [self reloadAppearance];
}

- (void)reloadAppearance {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL enabled = [ud boolForKey:kLCATEnabledKey];
    NSInteger maskMode = [ud integerForKey:kLCATWallpaperMaskModeKey];
    BOOL sakura = [ud boolForKey:kLCATSakuraEnabledKey];
    BOOL highFPS = [ud boolForKey:kLCAT120HzEnabledKey];

    [self configure120HzDisplayLink:highFPS];

    if (!enabled) {
        _rootContainer.hidden = YES;
        [self configureSakuraParticles:NO];
        return;
    }

    _rootContainer.hidden = NO;
    _mintGradientLayer.frame = _rootContainer.bounds;

    UIImage *wp = LCATLoadSavedWallpaperImage();
    if (wp) {
        [ud setBool:YES forKey:kLCATHasWallpaperKey];
        _wallpaperImageView.image = wp;
        _wallpaperImageView.hidden = NO;
        [[LCATHostBridge shared] refreshHostContainerTransparency];
    } else {
        [ud setBool:NO forKey:kLCATHasWallpaperKey];
        _wallpaperImageView.image = nil;
        _wallpaperImageView.hidden = YES;
    }

    // Mask Modes:
    // 0: 高清原图 (无遮罩 - 自定义壁纸 100% 清晰透出)
    // 1: 轻度柔光 (18% 白色柔光)
    // 2: 毛玻璃磨砂
    // 3: 薄荷绿渐变背景 (仅在用户主动切换或未设壁纸时启用，绝不遮盖自定义壁纸)
    if (maskMode == 0) {
        _gradientOrTintView.backgroundColor = [UIColor clearColor];
        _mintGradientLayer.hidden = YES;
        _blurEffectView.hidden = YES;
    } else if (maskMode == 1) {
        _gradientOrTintView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.18];
        _mintGradientLayer.hidden = YES;
        _blurEffectView.hidden = YES;
    } else if (maskMode == 2) {
        _gradientOrTintView.backgroundColor = [UIColor clearColor];
        _mintGradientLayer.hidden = YES;
        _blurEffectView.hidden = NO;
    } else {
        _gradientOrTintView.backgroundColor = [UIColor clearColor];
        _mintGradientLayer.hidden = NO;
        _blurEffectView.hidden = YES;
    }

    [self configureSakuraParticles:sakura];
}

- (void)configureSakuraParticles:(BOOL)enabled {
    if (!_rootContainer) return;
    if (!enabled) {
        [_sakuraEmitter removeFromSuperlayer];
        _sakuraEmitter = nil;
        return;
    }
    if (_sakuraEmitter) return;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0);
    UIBezierPath *petal = [UIBezierPath bezierPath];
    [petal moveToPoint:CGPointMake(8, 1)];
    [petal addQuadCurveToPoint:CGPointMake(8, 15) controlPoint:CGPointMake(16, 6)];
    [petal addQuadCurveToPoint:CGPointMake(8, 1) controlPoint:CGPointMake(0, 6)];
    [[UIColor colorWithRed:1.0 green:0.75 blue:0.86 alpha:0.85] setFill];
    [petal fill];
    UIImage *petalImg = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    CAEmitterLayer *emitter = [CAEmitterLayer layer];
    emitter.emitterPosition = CGPointMake(_rootContainer.bounds.size.width * 0.5, -10);
    emitter.emitterSize = CGSizeMake(_rootContainer.bounds.size.width, 1);
    emitter.emitterShape = kCAEmitterLayerLine;

    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    cell.contents = (__bridge id)petalImg.CGImage;
    cell.birthRate = 2.0;
    cell.lifetime = 14.0;
    cell.velocity = 30.0;
    cell.velocityRange = 16.0;
    cell.yAcceleration = 6.0;
    cell.xAcceleration = 4.0;
    cell.emissionRange = M_PI * 0.25;
    cell.spin = 0.6;
    cell.spinRange = 1.2;
    cell.scale = 0.55;
    cell.scaleRange = 0.25;
    cell.alphaSpeed = -0.05;

    emitter.emitterCells = @[cell];
    [_rootContainer.layer addSublayer:emitter];
    _sakuraEmitter = emitter;
}

- (void)configure120HzDisplayLink:(BOOL)enabled {
    if (!enabled) {
        [_displayLink invalidate];
        _displayLink = nil;
        return;
    }
    if (!_displayLink) {
        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onTick)];
        if (@available(iOS 15.0, *)) {
            _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(80, 120, 120);
        }
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
}

- (void)onTick {}

#pragma mark - Photo Picker & Wallpaper Persistence

- (void)presentPhotoPickerFromViewController:(UIViewController *)vc {
    if (!vc) return;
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

- (void)saveWallpaperData:(NSData *)data {
    if (!data || data.length == 0) return;
    if ([data writeToFile:LCATWallpaperDocumentsPath() atomically:YES]) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        [ud setBool:YES forKey:kLCATEnabledKey];
        [ud setBool:YES forKey:kLCATHasWallpaperKey];
        [ud setInteger:0 forKey:kLCATWallpaperMaskModeKey]; // Switch to HD clear mode immediately
        [ud synchronize];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self reloadAppearance];
            [[NSNotificationCenter defaultCenter] postNotificationName:kLCATDidUpdateWallpaperNotification object:nil];
        });
    }
}

- (void)clearSavedWallpaper {
    [[NSFileManager defaultManager] removeItemAtPath:LCATWallpaperDocumentsPath() error:nil];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:NO forKey:kLCATHasWallpaperKey];
    [ud synchronize];
    [self reloadAppearance];
    [[NSNotificationCenter defaultCenter] postNotificationName:kLCATDidUpdateWallpaperNotification object:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14.0)) {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *item = results.firstObject;
    if (!item) return;

    NSItemProvider *provider = item.itemProvider;
    NSString *gifId = UTTypeGIF.identifier;
    NSString *imgId = UTTypeImage.identifier;

    if ([provider hasItemConformingToTypeIdentifier:gifId]) {
        [provider loadDataRepresentationForTypeIdentifier:gifId completionHandler:^(NSData * _Nullable data, NSError * _Nullable error) {
            if (data) [self saveWallpaperData:data];
        }];
    } else if ([provider hasItemConformingToTypeIdentifier:imgId]) {
        [provider loadDataRepresentationForTypeIdentifier:imgId completionHandler:^(NSData * _Nullable data, NSError * _Nullable error) {
            if (data) [self saveWallpaperData:data];
        }];
    } else if ([provider canLoadObjectOfClass:[UIImage class]]) {
        [provider loadObjectOfClass:[UIImage class] completionHandler:^(__kindof id<NSItemProviderReading> _Nullable obj, NSError * _Nullable error) {
            if ([obj isKindOfClass:[UIImage class]]) {
                [self saveWallpaperData:UIImagePNGRepresentation((UIImage *)obj)];
            }
        }];
    }
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey,id> *)info {
    [picker dismissViewControllerAnimated:YES completion:nil];
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    if (img) [self saveWallpaperData:UIImagePNGRepresentation(img)];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

@end
