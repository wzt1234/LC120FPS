//
//  LCATAppDesktopOverlay.m
//  LCAnimeTheme Modular Architecture
//

#import "LCATAppDesktopOverlay.h"
#import "LCATHostBridge.h"
#import "LCATWallpaperRenderer.h"

#pragma mark - Custom App Cell

@interface LCATDesktopAppCell : UICollectionViewCell
@property (nonatomic, strong) UIView *cardContainer;
@property (nonatomic, strong) UIImageView *bgWatermarkView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *versionLabel;
@property (nonatomic, strong) UILabel *pinBadge;
- (void)configureWithApp:(LCATAppEntry *)app isCardMode:(BOOL)cardMode;
@end

@implementation LCATDesktopAppCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _cardContainer = [[UIView alloc] init];
        _cardContainer.layer.cornerRadius = 16.0;
        _cardContainer.clipsToBounds = YES;
        [self.contentView addSubview:_cardContainer];

        _bgWatermarkView = [[UIImageView alloc] init];
        _bgWatermarkView.contentMode = UIViewContentModeScaleAspectFill;
        _bgWatermarkView.alpha = 0.16;
        _bgWatermarkView.clipsToBounds = YES;
        [_cardContainer addSubview:_bgWatermarkView];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.layer.cornerRadius = 14.0;
        _iconView.clipsToBounds = YES;
        _iconView.backgroundColor = [UIColor colorWithWhite:0.95 alpha:0.8];
        [_cardContainer addSubview:_iconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.textColor = [UIColor labelColor];
        [_cardContainer addSubview:_titleLabel];

        _versionLabel = [[UILabel alloc] init];
        _versionLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        _versionLabel.textColor = [UIColor secondaryLabelColor];
        [_cardContainer addSubview:_versionLabel];

        _pinBadge = [[UILabel alloc] init];
        _pinBadge.text = @"★";
        _pinBadge.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _pinBadge.textColor = [UIColor systemOrangeColor];
        _pinBadge.textAlignment = NSTextAlignmentCenter;
        _pinBadge.hidden = YES;
        [_cardContainer addSubview:_pinBadge];
    }
    return self;
}

- (void)configureWithApp:(LCATAppEntry *)app isCardMode:(BOOL)cardMode {
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    _cardContainer.frame = CGRectMake(0, 0, w, h);

    UIImage *icon = app.iconImage ?: [UIImage systemImageNamed:@"app.fill"];
    _iconView.image = icon;
    _bgWatermarkView.image = icon;
    _pinBadge.hidden = !app.isPinned;

    if (cardMode) {
        // 2-column rich card layout
        _cardContainer.backgroundColor = [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.74];
        _cardContainer.layer.borderWidth = 0.5;
        _cardContainer.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
        _bgWatermarkView.hidden = NO;
        _bgWatermarkView.frame = _cardContainer.bounds;

        CGFloat iconSize = 36.0;
        _iconView.frame = CGRectMake(12, h - iconSize - 12, iconSize, iconSize);
        _iconView.layer.cornerRadius = 9.0;

        _titleLabel.frame = CGRectMake(56, h - iconSize - 12, w - 66, 20);
        _titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        _titleLabel.textAlignment = NSTextAlignmentLeft;
        _titleLabel.numberOfLines = 1;
        _titleLabel.text = app.displayName;

        _versionLabel.hidden = NO;
        _versionLabel.frame = CGRectMake(56, h - 28, w - 66, 16);
        _versionLabel.text = [NSString stringWithFormat:@"v%@", app.versionString ?: @"1.0"];

        _pinBadge.frame = CGRectMake(w - 24, 8, 16, 16);
    } else {
        // 4-column classic home-screen icon grid
        _cardContainer.backgroundColor = [UIColor clearColor];
        _cardContainer.layer.borderWidth = 0.0;
        _bgWatermarkView.hidden = YES;

        CGFloat iconSize = MIN(62.0, w - 14.0);
        _iconView.frame = CGRectMake((w - iconSize) * 0.5, 4, iconSize, iconSize);
        _iconView.layer.cornerRadius = 14.5;

        _titleLabel.frame = CGRectMake(2, iconSize + 9, w - 4, 18);
        _titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 1;
        _titleLabel.text = app.displayName;

        _versionLabel.hidden = YES;
        _pinBadge.frame = CGRectMake((w + iconSize) * 0.5 - 12, 2, 16, 16);
    }
}

@end

#pragma mark - LCATAppDesktopOverlay Implementation

@interface LCATAppDesktopOverlay () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UITextFieldDelegate>
@end

@implementation LCATAppDesktopOverlay {
    __weak UIWindow         *_window;
    UIView                  *_desktopContainer;     // Covers content area ABOVE TabBar ONLY on App tab
    UIButton                *_restoreClassicBtn;    // Small restore pill when user clicks "原版"
    UIView                  *_toolbarPill;
    UITextField             *_searchField;
    UIScrollView            *_categoryScrollView;
    UICollectionView        *_collectionView;
    UILabel                 *_footerCountLabel;

    NSArray<LCATAppEntry *> *_allApps;
    NSArray<LCATAppEntry *> *_filteredApps;
    BOOL                     _jitQuickToggle;
    NSTimer                 *_syncTimer;
}

+ (instancetype)shared {
    static LCATAppDesktopOverlay *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[LCATAppDesktopOverlay alloc] init];
    });
    return inst;
}

- (void)installInWindow:(UIWindow *)window {
    if (!window) return;
    _window = window;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kLCATGridColumnsKey] == nil)      [ud setInteger:4 forKey:kLCATGridColumnsKey];
    if ([ud objectForKey:kLCATSortAscendingKey] == nil)    [ud setBool:YES forKey:kLCATSortAscendingKey];
    if ([ud objectForKey:kLCATSelectedCategoryKey] == nil) [ud setObject:@"全部" forKey:kLCATSelectedCategoryKey];

    if (_desktopContainer && _desktopContainer.superview == window) {
        [self reloadAppsAndLayout];
        [self syncVisibilityWithCurrentTab];
        return;
    }

    [_desktopContainer removeFromSuperview];
    [_restoreClassicBtn removeFromSuperview];

    CGFloat topSafe = window.safeAreaInsets.top > 0 ? window.safeAreaInsets.top : 47.0;
    CGFloat bottomSafe = window.safeAreaInsets.bottom > 0 ? window.safeAreaInsets.bottom : 34.0;
    CGFloat tabBarHeight = 49.0 + bottomSafe;

    // Frame stops strictly ABOVE the bottom UITabBar so tab switching is always 100% native
    CGRect overlayFrame = CGRectMake(0, topSafe + 44.0, window.bounds.size.width, window.bounds.size.height - topSafe - 44.0 - tabBarHeight);
    _desktopContainer = [[UIView alloc] initWithFrame:overlayFrame];
    _desktopContainer.tag = 98100;
    _desktopContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _desktopContainer.backgroundColor = [UIColor clearColor];

    [self buildToolbarInContainer:_desktopContainer];
    [self buildSearchBarInContainer:_desktopContainer];
    [self buildCategoryBarInContainer:_desktopContainer];
    [self buildCollectionViewInContainer:_desktopContainer];

    [window addSubview:_desktopContainer];

    // Small pill shown ONLY when user taps "原版" on the App tab, allowing them to switch back
    _restoreClassicBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _restoreClassicBtn.tag = 98101;
    _restoreClassicBtn.frame = CGRectMake(window.bounds.size.width - 96.0, overlayFrame.origin.y + 4.0, 82.0, 30.0);
    _restoreClassicBtn.backgroundColor = [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.86];
    _restoreClassicBtn.layer.cornerRadius = 15.0;
    _restoreClassicBtn.layer.shadowColor = [UIColor blackColor].CGColor;
    _restoreClassicBtn.layer.shadowOpacity = 0.12;
    _restoreClassicBtn.layer.shadowOffset = CGSizeMake(0, 2);
    _restoreClassicBtn.layer.shadowRadius = 4.0;
    [_restoreClassicBtn setTitle:@"🎨 魔改桌面" forState:UIControlStateNormal];
    [_restoreClassicBtn setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    _restoreClassicBtn.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    [_restoreClassicBtn addTarget:self action:@selector(toggleClassicMode) forControlEvents:UIControlEventTouchUpInside];
    _restoreClassicBtn.hidden = YES;
    [window addSubview:_restoreClassicBtn];

    [self reloadAppsAndLayout];
    [self syncVisibilityWithCurrentTab];

    if (!_syncTimer) {
        _syncTimer = [NSTimer scheduledTimerWithTimeInterval:0.30
                                                          target:self
                                                        selector:@selector(syncVisibilityWithCurrentTab)
                                                        userInfo:nil
                                                         repeats:YES];
    }
}

#pragma mark - UI Construction

- (void)buildToolbarInContainer:(UIView *)container {
    CGFloat w = container.bounds.size.width;
    _toolbarPill = [[UIView alloc] initWithFrame:CGRectMake(14, 4, w - 28, 38)];
    _toolbarPill.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _toolbarPill.backgroundColor = [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.78];
    _toolbarPill.layer.cornerRadius = 19.0;
    _toolbarPill.layer.borderWidth = 0.5;
    _toolbarPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.5].CGColor;
    [container addSubview:_toolbarPill];

    CGFloat btnW = (w - 44.0) / 5.0;
    NSArray<NSString *> *titles = @[@"☰ 原版", @"⊞ 布局", @"⇅ 排序", @"⚡ JIT", @"🖌 主题"];
    for (NSInteger i = 0; i < 5; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(8 + i * btnW, 3, btnW, 32);
        btn.tag = 100 + i;
        [btn setTitle:titles[i] forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
        [btn addTarget:self action:@selector(onToolbarButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_toolbarPill addSubview:btn];
    }
}

- (void)buildSearchBarInContainer:(UIView *)container {
    CGFloat w = container.bounds.size.width;
    UIView *searchBox = [[UIView alloc] initWithFrame:CGRectMake(14, 48, w - 28, 36)];
    searchBox.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    searchBox.backgroundColor = [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.72];
    searchBox.layer.cornerRadius = 18.0;
    [container addSubview:searchBox];

    UILabel *icon = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, 22, 36)];
    icon.text = @"🔍";
    icon.font = [UIFont systemFontOfSize:13.0];
    [searchBox addSubview:icon];

    _searchField = [[UITextField alloc] initWithFrame:CGRectMake(36, 0, w - 74, 36)];
    _searchField.placeholder = @"搜索已安装游戏与应用";
    _searchField.font = [UIFont systemFontOfSize:13.5];
    _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.delegate = self;
    [_searchField addTarget:self action:@selector(onSearchTextChanged) forControlEvents:UIControlEventEditingChanged];
    [searchBox addSubview:_searchField];
}

- (void)buildCategoryBarInContainer:(UIView *)container {
    CGFloat w = container.bounds.size.width;
    _categoryScrollView = [[UIScrollView alloc] initWithFrame:CGRectMake(14, 90, w - 28, 32)];
    _categoryScrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _categoryScrollView.showsHorizontalScrollIndicator = NO;
    [container addSubview:_categoryScrollView];
}

- (void)rebuildCategoryPills {
    for (UIView *sub in _categoryScrollView.subviews) {
        [sub removeFromSuperview];
    }

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *selectedCat = [ud stringForKey:kLCATSelectedCategoryKey] ?: @"全部";
    NSArray<NSString *> *customCats = [ud arrayForKey:kLCATCustomCategoriesKey] ?: @[];

    NSMutableArray<NSString *> *cats = [NSMutableArray arrayWithArray:@[@"全部", @"★ 置顶", @"大型游戏", @"模拟器", @"工具"]];
    [cats addObjectsFromArray:customCats];
    [cats addObject:@"+ 分类"];

    CGFloat x = 0;
    for (NSString *cat in cats) {
        BOOL isSelected = [cat isEqualToString:selectedCat];
        CGSize textSize = [cat sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium]}];
        CGFloat pillW = textSize.width + 22.0;

        UIButton *pill = [UIButton buttonWithType:UIButtonTypeSystem];
        pill.frame = CGRectMake(x, 2, pillW, 28);
        pill.layer.cornerRadius = 14.0;
        pill.backgroundColor = isSelected
            ? [UIColor colorWithRed:0.16 green:0.72 blue:0.44 alpha:0.95]
            : [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.68];

        [pill setTitle:cat forState:UIControlStateNormal];
        [pill setTitleColor:(isSelected ? [UIColor whiteColor] : [UIColor labelColor]) forState:UIControlStateNormal];
        pill.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
        [pill addTarget:self action:@selector(onCategoryPillTapped:) forControlEvents:UIControlEventTouchUpInside];

        [_categoryScrollView addSubview:pill];
        x += pillW + 8.0;
    }
    _categoryScrollView.contentSize = CGSizeMake(x, 32);
}

- (void)buildCollectionViewInContainer:(UIView *)container {
    CGFloat w = container.bounds.size.width;
    CGFloat h = container.bounds.size.height;

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 12.0;
    layout.minimumLineSpacing = 16.0;
    layout.sectionInset = UIEdgeInsetsMake(8, 16, 32, 16);

    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 128, w, h - 152) collectionViewLayout:layout];
    _collectionView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _collectionView.backgroundColor = [UIColor clearColor];
    _collectionView.alwaysBounceVertical = YES;
    _collectionView.dataSource = self;
    _collectionView.delegate = self;
    [_collectionView registerClass:[LCATDesktopAppCell class] forCellWithReuseIdentifier:@"LCATDesktopAppCell"];
    [container addSubview:_collectionView];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onAppCellLongPressed:)];
    [_collectionView addGestureRecognizer:lp];

    _footerCountLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, h - 22, w, 20)];
    _footerCountLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _footerCountLabel.textAlignment = NSTextAlignmentCenter;
    _footerCountLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    _footerCountLabel.textColor = [UIColor secondaryLabelColor];
    [container addSubview:_footerCountLabel];
}

#pragma mark - Visibility Isolation (Strictly App Tab Only!)

- (void)syncVisibilityWithCurrentTab {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_desktopContainer) return;

        BOOL onAppTab = LCATIsCurrentlyOnAppTab();
        BOOL classicMode = [[NSUserDefaults standardUserDefaults] boolForKey:kLCATClassicModeKey];

        if (!onAppTab) {
            // On "源" (Sources), "模块" (Tweaks), "设置" (Settings), or modal sheet:
            // Completely hide desktop overlay so native icons & lists are 100% unobstructed!
            self->_desktopContainer.hidden = YES;
            self->_desktopContainer.userInteractionEnabled = NO;
            self->_restoreClassicBtn.hidden = YES;
            return;
        }

        // Currently on "App" tab
        if (classicMode) {
            self->_desktopContainer.hidden = YES;
            self->_desktopContainer.userInteractionEnabled = NO;
            self->_restoreClassicBtn.hidden = NO;
        } else {
            self->_desktopContainer.hidden = NO;
            self->_desktopContainer.userInteractionEnabled = YES;
            self->_restoreClassicBtn.hidden = YES;
        }
    });
}

#pragma mark - Data Filtering & Layout

- (void)reloadAppsAndLayout {
    _allApps = [[LCATHostBridge shared] scanInstalledContainerApps];
    [self rebuildCategoryPills];
    [self applyFilterAndSort];
}

- (void)applyFilterAndSort {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *selectedCat = [ud stringForKey:kLCATSelectedCategoryKey] ?: @"全部";
    BOOL ascending = [ud boolForKey:kLCATSortAscendingKey];
    NSString *keyword = [[_searchField.text ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];

    NSMutableArray<LCATAppEntry *> *list = [NSMutableArray array];
    for (LCATAppEntry *app in _allApps) {
        if (keyword.length > 0) {
            NSString *haystack = [[NSString stringWithFormat:@"%@ %@", app.displayName, app.bundleId] lowercaseString];
            if (![haystack containsString:keyword]) continue;
        }
        if ([selectedCat isEqualToString:@"全部"]) {
            [list addObject:app];
        } else if ([selectedCat isEqualToString:@"★ 置顶"]) {
            if (app.isPinned) [list addObject:app];
        } else {
            if ([app.category isEqualToString:selectedCat]) [list addObject:app];
        }
    }

    [list sortUsingComparator:^NSComparisonResult(LCATAppEntry *a, LCATAppEntry *b) {
        if (a.isPinned != b.isPinned) {
            return a.isPinned ? NSOrderedAscending : NSOrderedDescending;
        }
        NSComparisonResult cmp = [a.displayName localizedCaseInsensitiveCompare:b.displayName];
        return ascending ? cmp : -cmp;
    }];

    _filteredApps = list;
    _footerCountLabel.text = [NSString stringWithFormat:@"共 %lu 个 App", (unsigned long)_filteredApps.count];
    [_collectionView reloadData];
}

#pragma mark - Actions

- (void)toggleClassicMode {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL current = [ud boolForKey:kLCATClassicModeKey];
    [ud setBool:!current forKey:kLCATClassicModeKey];
    [ud synchronize];
    [self syncVisibilityWithCurrentTab];
}

- (void)onToolbarButtonTapped:(UIButton *)sender {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    switch (sender.tag) {
        case 100: { // 原版
            [self toggleClassicMode];
            break;
        }
        case 101: { // 布局 (4列图标 <-> 2列卡片)
            NSInteger cols = [ud integerForKey:kLCATGridColumnsKey];
            [ud setInteger:(cols == 4 ? 2 : 4) forKey:kLCATGridColumnsKey];
            [ud synchronize];
            [_collectionView reloadData];
            break;
        }
        case 102: { // 排序
            BOOL asc = [ud boolForKey:kLCATSortAscendingKey];
            [ud setBool:!asc forKey:kLCATSortAscendingKey];
            [ud synchronize];
            [self applyFilterAndSort];
            break;
        }
        case 103: { // JIT
            _jitQuickToggle = !_jitQuickToggle;
            [sender setTitleColor:(_jitQuickToggle ? [UIColor systemOrangeColor] : [UIColor labelColor]) forState:UIControlStateNormal];
            [[LCATHostBridge shared] triggerHostJITAction];
            break;
        }
        case 104: { // 主题
            [self presentThemeControlSheetFrom:sender];
            break;
        }
    }
}

- (void)onSearchTextChanged {
    [self applyFilterAndSort];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)onCategoryPillTapped:(UIButton *)sender {
    NSString *title = [sender titleForState:UIControlStateNormal];
    if (!title) return;

    if ([title isEqualToString:@"+ 分类"]) {
        UIViewController *topVC = LCATGetTopViewController(_window.rootViewController);
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"新建自定义分类" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
            tf.placeholder = @"输入分类名称（如：影音、常用）";
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (name.length > 0) {
                NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
                NSMutableArray *cats = [([ud arrayForKey:kLCATCustomCategoriesKey] ?: @[]) mutableCopy];
                if (![cats containsObject:name]) {
                    [cats addObject:name];
                    [ud setObject:cats forKey:kLCATCustomCategoriesKey];
                }
                [ud setObject:name forKey:kLCATSelectedCategoryKey];
                [ud synchronize];
                [self reloadAppsAndLayout];
            }
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [topVC presentViewController:alert animated:YES completion:nil];
        return;
    }

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:title forKey:kLCATSelectedCategoryKey];
    [ud synchronize];
    [self rebuildCategoryPills];
    [self applyFilterAndSort];
}

- (void)onAppCellLongPressed:(UILongPressGestureRecognizer *)lp {
    if (lp.state != UIGestureRecognizerStateBegan) return;
    CGPoint pt = [lp locationInView:_collectionView];
    NSIndexPath *ip = [_collectionView indexPathForItemAtPoint:pt];
    if (!ip || ip.item >= (NSInteger)_filteredApps.count) return;

    LCATAppEntry *app = _filteredApps[ip.item];
    UIViewController *topVC = LCATGetTopViewController(_window.rootViewController);

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:app.displayName
                                                                   message:app.bundleId
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"⚡ 以 JIT 模式启动" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[LCATHostBridge shared] launchContainerApp:app withJIT:YES];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(app.isPinned ? @"取消置顶" : @"★ 置顶此应用") style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSMutableArray *pinned = [([ud arrayForKey:kLCATPinnedAppsKey] ?: @[]) mutableCopy];
        if (app.isPinned) {
            [pinned removeObject:app.bundleId];
        } else {
            [pinned addObject:app.bundleId];
        }
        [ud setObject:pinned forKey:kLCATPinnedAppsKey];
        [ud synchronize];
        [self reloadAppsAndLayout];
    }]];

    for (NSString *cat in @[@"大型游戏", @"模拟器", @"工具", @"全部"]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"移动到分类：%@", cat] style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSMutableDictionary *map = [([ud dictionaryForKey:kLCATAppCategoryMapKey] ?: @{}) mutableCopy];
            map[app.bundleId] = cat;
            [ud setObject:map forKey:kLCATAppCategoryMapKey];
            [ud synchronize];
            [self reloadAppsAndLayout];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [topVC presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Theme & Wallpaper Sheet

- (void)presentThemeControlSheetFrom:(UIView *)sourceView {
    UIViewController *topVC = LCATGetTopViewController(_window.rootViewController);
    if (!topVC) return;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSInteger maskMode = [ud integerForKey:kLCATWallpaperMaskModeKey];
    BOOL sakura = [ud boolForKey:kLCATSakuraEnabledKey];
    BOOL highFPS = [ud boolForKey:kLCAT120HzEnabledKey];
    BOOL hasWP = [[NSFileManager defaultManager] fileExistsAtPath:LCATWallpaperDocumentsPath()];

    NSArray<NSString *> *maskNames = @[@"高清原图 (壁纸无遮罩)", @"轻度柔光 (18%)", @"毛玻璃磨砂", @"薄荷绿渐变背景"];
    NSString *curMask = (maskMode >= 0 && maskMode < (NSInteger)maskNames.count) ? maskNames[maskMode] : maskNames[0];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"LCAnimeTheme 主题与壁纸中心"
                                                                   message:@"已严格隔离「源 / 模块 / 设置」页，仅在「App」页展示魔改桌面，绝不遮挡源图标。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"🖼 导入自定义壁纸 (静态图 / 动态 GIF)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [[LCATWallpaperRenderer shared] presentPhotoPickerFromViewController:topVC];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"✨ 背景遮罩模式：%@", curMask]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        NSInteger next = (maskMode + 1) % 4;
        [ud setInteger:next forKey:kLCATWallpaperMaskModeKey];
        [ud synchronize];
        [[LCATWallpaperRenderer shared] reloadAppearance];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(sakura ? @"🌸 樱花粒子特效：已开启" : @"🌸 樱花粒子特效：已关闭")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [ud setBool:!sakura forKey:kLCATSakuraEnabledKey];
        [ud synchronize];
        [[LCATWallpaperRenderer shared] reloadAppearance];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(highFPS ? @"⚡️ 120Hz 高刷驱动：已开启" : @"⚡️ 120Hz 高刷驱动：已关闭")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull action) {
        [ud setBool:!highFPS forKey:kLCAT120HzEnabledKey];
        [ud synchronize];
        [[LCATWallpaperRenderer shared] reloadAppearance];
    }]];

    if (hasWP) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"🗑 删除已导入的自定义壁纸"
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(UIAlertAction * _Nonnull action) {
            [[LCATWallpaperRenderer shared] clearSavedWallpaper];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController && sourceView) {
        sheet.popoverPresentationController.sourceView = sourceView;
        sheet.popoverPresentationController.sourceRect = sourceView.bounds;
    }

    [topVC presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - UICollectionViewDataSource & Delegate

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return _filteredApps.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    LCATDesktopAppCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"LCATDesktopAppCell" forIndexPath:indexPath];
    BOOL isCard = ([[NSUserDefaults standardUserDefaults] integerForKey:kLCATGridColumnsKey] == 2);
    [cell configureWithApp:_filteredApps[indexPath.item] isCardMode:isCard];
    return cell;
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger cols = [[NSUserDefaults standardUserDefaults] integerForKey:kLCATGridColumnsKey];
    CGFloat width = collectionView.bounds.size.width;
    if (cols == 2) {
        CGFloat itemW = floor((width - 16*2 - 12) / 2.0);
        return CGSizeMake(itemW, 108.0);
    } else {
        CGFloat itemW = floor((width - 16*2 - 12*3) / 4.0);
        return CGSizeMake(itemW, 92.0);
    }
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.item >= (NSInteger)_filteredApps.count) return;
    LCATAppEntry *app = _filteredApps[indexPath.item];
    [[LCATHostBridge shared] launchContainerApp:app withJIT:_jitQuickToggle];
}

@end
