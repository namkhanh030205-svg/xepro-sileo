#import "XPAppPickerController.h"
#import "../Sources/XPPreferences.h"
#import <dlfcn.h>
#import <objc/message.h>

// App picker viết gốc cho XePro: liệt kê app người dùng đã cài qua
// LSApplicationWorkspace (tra cứu runtime, không link framework riêng,
// không phụ thuộc AppList), gạt switch để chọn app hiện lên CarPlay.
// Lựa chọn ghi vào cùng key "bridgedBundleIDs" mà App Bridge đang đọc.

static NSString *const XPAppPickerCellID = @"XPAppPickerCell";
static NSString *const XPDefaultBridgedIDs =
    @"com.google.ios.youtube, com.zhiliaoapp.musically";

@interface XPAppInfo : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *bundlePath;
@property (nonatomic, strong) id proxy;
@end

@implementation XPAppInfo
@end

// Cell riêng: logo app bo góc bên trái, tên + bundle ID, switch bên phải.
@interface XPAppPickerCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, copy) NSString *representedBundleID;
@end

@implementation XPAppPickerCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        _iconView = [[UIImageView alloc] init];
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.clipsToBounds = YES;
        _iconView.layer.cornerRadius = 9.0;
        _iconView.backgroundColor = [UIColor colorWithWhite:0.9 alpha:1.0];
        [self.contentView addSubview:_iconView];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _nameLabel.adjustsFontForContentSizeCategory = YES;
        [self.contentView addSubview:_nameLabel];

        _detailLabel = [[UILabel alloc] init];
        _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        _detailLabel.textColor = UIColor.secondaryLabelColor;
        _detailLabel.adjustsFontForContentSizeCategory = YES;
        [self.contentView addSubview:_detailLabel];

        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:40],
            [_iconView.heightAnchor constraintEqualToConstant:40],
            [_nameLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12],
            [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor constant:-8],
            [_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:8],
            [_detailLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
            [_detailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor constant:-8],
            [_detailLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:1],
            [_detailLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.contentView.bottomAnchor constant:-8],
        ]];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.iconView.image = nil;
    self.nameLabel.text = nil;
    self.detailLabel.text = nil;
    self.representedBundleID = nil;
    self.accessoryView = nil;
}

@end

@interface XPAppPickerController () <UISearchResultsUpdating, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<XPAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<XPAppInfo *> *visibleApps;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedIDs;
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *iconCache;
@end

@implementation XPAppPickerController

#pragma mark - Prefs

- (NSMutableSet<NSString *> *)loadSelectedIDs {
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFPropertyListRef value = CFPreferencesCopyAppValue(
        CFSTR("bridgedBundleIDs"), (__bridge CFStringRef)XPPreferencesDomain);
    NSString *text = XPDefaultBridgedIDs;
    if (value) {
        if (CFGetTypeID(value) == CFStringGetTypeID()) {
            text = (__bridge NSString *)value;
        }
        CFRelease(value);
    }
    NSMutableSet<NSString *> *result = [NSMutableSet set];
    NSCharacterSet *separators =
        [NSCharacterSet characterSetWithCharactersInString:@",; \n\t"];
    for (NSString *part in [text componentsSeparatedByCharactersInSet:separators]) {
        NSString *bundleID = [part stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceCharacterSet].lowercaseString;
        if (bundleID.length > 0) {
            [result addObject:bundleID];
        }
    }
    return result;
}

- (void)saveSelectedIDs {
    NSArray<NSString *> *sorted = [self.selectedIDs.allObjects
        sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    NSString *text = [sorted componentsJoinedByString:@", "];
    CFPreferencesSetAppValue(CFSTR("bridgedBundleIDs"),
                             (__bridge CFPropertyListRef)text,
                             (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification,
        NULL, NULL, YES);
}

#pragma mark - Installed apps (runtime lookup, defensive)

- (id)callObject:(id)target selector:(SEL)selector {
    if (!target || ![target respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

- (BOOL)callBool:(id)target selector:(SEL)selector {
    if (!target || ![target respondsToSelector:selector]) {
        return NO;
    }
    return ((BOOL (*)(id, SEL))objc_msgSend)(target, selector);
}

- (NSArray<XPAppInfo *> *)loadInstalledUserApps {
    @try {
        return [self loadInstalledUserAppsUnsafe];
    } @catch (NSException *exception) {
        NSLog(@"[XePro] App picker enumeration failed: %@", exception);
        return @[];
    }
}

- (void)addAppWithName:(NSString *)name
              bundleID:(NSString *)bundleID
            bundlePath:(NSString *)bundlePath
                  into:(NSMutableDictionary<NSString *, XPAppInfo *> *)apps {
    [self addAppWithName:name bundleID:bundleID bundlePath:bundlePath proxy:nil into:apps];
}
- (void)addAppWithName:(NSString *)name
              bundleID:(NSString *)bundleID
            bundlePath:(NSString *)bundlePath
                 proxy:(id)proxy
                  into:(NSMutableDictionary<NSString *, XPAppInfo *> *)apps {
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) {
        return;
    }
    NSString *lowerID = bundleID.lowercaseString;
    NSString *cleanName = [name isKindOfClass:[NSString class]] && name.length > 0
        ? name : lowerID;
    XPAppInfo *existing = apps[lowerID];
    if (existing) {
        // Ưu tiên tên thật hơn tên tạm bằng bundle ID.
        if ([existing.name isEqualToString:lowerID] &&
            ![cleanName isEqualToString:lowerID]) {
            existing.name = cleanName;
        }
        if (existing.bundlePath.length == 0 &&
            [bundlePath isKindOfClass:[NSString class]] && bundlePath.length > 0) {
            existing.bundlePath = bundlePath;
        }
        if (!existing.proxy && proxy) existing.proxy = proxy;
        // Giữ nguyên hoa/thường gốc của bundle ID: API lấy logo phân biệt
        // hoa thường (ph.telegra.Telegraph), hạ chữ thường sẽ ra ô trống.
        if ([existing.bundleID isEqualToString:lowerID] &&
            ![bundleID isEqualToString:lowerID]) {
            existing.bundleID = bundleID;
        }
        return;
    }
    XPAppInfo *info = [[XPAppInfo alloc] init];
    info.name = cleanName;
    info.bundleID = bundleID; // giữ hoa/thường gốc cho logo
    info.proxy = proxy;
    info.bundlePath = [bundlePath isKindOfClass:[NSString class]] ? bundlePath : nil;
    apps[lowerID] = info;
}

- (void)collectFromProxies:(NSArray *)proxies
                      into:(NSMutableDictionary<NSString *, XPAppInfo *> *)apps {
    if (![proxies isKindOfClass:[NSArray class]]) {
        return;
    }
    for (id proxy in proxies) {
      @try {
        NSString *bundleID = [self callObject:proxy
                                     selector:NSSelectorFromString(@"bundleIdentifier")];
        if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) {
            continue;
        }
        NSString *type = [self callObject:proxy
                                 selector:NSSelectorFromString(@"applicationType")];
        NSString *lowerType = [type isKindOfClass:[NSString class]]
            ? type.lowercaseString : @"";
        // Chỉ bỏ app hệ thống của Apple (đã có sẵn trên CarPlay).
        // KHÔNG bắt buộc applicationType == "User": LaunchServices có thể
        // báo kiểu khác cho một số app cài từ App Store/sideload, lọc chặt
        // kiểu cũ làm mất app thật (vd YouTube) khỏi danh sách.
        // Hiện mọi app đã cài kể cả app hệ thống (Ảnh, Safari, Cài đặt...)
        // như danh sách tham khảo; chỉ bỏ app hệ thống bị ẩn nội bộ.
        if ([self callBool:proxy selector:NSSelectorFromString(@"isHidden")] &&
            [lowerType isEqualToString:@"system"]) {
            continue;
        }
        NSString *name = nil;
        for (NSString *getter in @[@"localizedName", @"shortName",
                                   @"itemName", @"bundleName"]) {
            name = [self callObject:proxy
                           selector:NSSelectorFromString(getter)];
            if ([name isKindOfClass:[NSString class]] && name.length > 0) {
                break;
            }
            name = nil;
        }
        NSString *bundlePath = nil;
        id bundleURL = [self callObject:proxy
                               selector:NSSelectorFromString(@"bundleURL")];
        if ([bundleURL isKindOfClass:[NSURL class]]) {
            bundlePath = [(NSURL *)bundleURL path];
        }
        [self addAppWithName:name bundleID:bundleID bundlePath:bundlePath proxy:proxy into:apps];
      } @catch (NSException *exception) {
        continue;
      }
    }
}

- (void)collectFromAppBundleAtPath:(NSString *)appPath
                              into:(NSMutableDictionary<NSString *, XPAppInfo *> *)apps {
    @try {
        NSString *plistPath = [appPath stringByAppendingPathComponent:@"Info.plist"];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        if (![info isKindOfClass:[NSDictionary class]]) {
            return;
        }
        NSString *bundleID = info[@"CFBundleIdentifier"];
        if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) {
            return;
        }
        NSString *name = info[@"CFBundleDisplayName"];
        if (![name isKindOfClass:[NSString class]] || name.length == 0) {
            name = info[@"CFBundleName"];
        }
        [self addAppWithName:name bundleID:bundleID bundlePath:appPath into:apps];
    } @catch (NSException *exception) {
    }
}

// Nguồn dự phòng: quét thẳng thư mục chứa app. Settings có thể bị sandbox
// chặn đọc một số đường dẫn — lỗi thì bỏ qua, không crash.
- (void)collectFromFilesystemInto:(NSMutableDictionary<NSString *, XPAppInfo *> *)apps {
    NSFileManager *fm = NSFileManager.defaultManager;
    // App cài từ App Store/sideload: mỗi container chứa một thư mục .app.
    NSString *containers = @"/var/containers/Bundle/Application";
    for (NSString *entry in [fm contentsOfDirectoryAtPath:containers error:NULL] ?: @[]) {
        NSString *dir = [containers stringByAppendingPathComponent:entry];
        for (NSString *sub in [fm contentsOfDirectoryAtPath:dir error:NULL] ?: @[]) {
            if ([sub.pathExtension.lowercaseString isEqualToString:@"app"]) {
                [self collectFromAppBundleAtPath:
                    [dir stringByAppendingPathComponent:sub] into:apps];
            }
        }
    }
    // App jailbreak rootless + app hệ thống không phải của Apple.
    for (NSString *base in @[@"/var/jb/Applications", @"/Applications"]) {
        for (NSString *entry in [fm contentsOfDirectoryAtPath:base error:NULL] ?: @[]) {
            if ([entry.pathExtension.lowercaseString isEqualToString:@"app"]) {
                [self collectFromAppBundleAtPath:
                    [base stringByAppendingPathComponent:entry] into:apps];
            }
        }
    }
}

- (NSArray<XPAppInfo *> *)loadInstalledUserAppsUnsafe {
    NSMutableDictionary<NSString *, XPAppInfo *> *byID = [NSMutableDictionary dictionary];

    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!workspaceClass) {
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
               RTLD_LAZY);
        workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    }
    id workspace = [self callObject:workspaceClass
                           selector:NSSelectorFromString(@"defaultWorkspace")];
    for (NSString *getter in @[@"allApplications", @"allInstalledApplications"]) {
        @try {
            [self collectFromProxies:[self callObject:workspace
                                             selector:NSSelectorFromString(getter)]
                                into:byID];
        } @catch (NSException *exception) {
        }
    }

    @try {
        [self collectFromFilesystemInto:byID];
    } @catch (NSException *exception) {
    }

    // Luôn hiện app đang được chọn (kể cả khi không liệt kê được trên máy)
    // để người dùng thấy và tắt được.
    NSDictionary<NSString *, NSString *> *knownNames = @{
        @"com.google.ios.youtube": @"YouTube",
        @"com.zhiliaoapp.musically": @"TikTok",
    };
    for (NSString *bundleID in self.selectedIDs ?: @[]) {
        [self addAppWithName:knownNames[bundleID] bundleID:bundleID bundlePath:nil into:byID];
    }

    NSMutableArray<XPAppInfo *> *apps = [byID.allValues mutableCopy];
    [apps sortUsingComparator:^NSComparisonResult(XPAppInfo *a, XPAppInfo *b) {
        return [a.name localizedStandardCompare:b.name];
    }];
    return apps;
}


#pragma mark - App icons (runtime lookup, cached, crash-safe)

- (UIImage *)placeholderIconForApp:(XPAppInfo *)app {
    @try {
        CGFloat size = 40.0;
        CGFloat scale = UIScreen.mainScreen.scale;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size)
                                                        cornerRadius:9.0];
        [[UIColor colorWithWhite:0.85 alpha:1.0] setFill];
        [path fill];
        NSString *letter = app.name.length > 0
            ? [app.name substringToIndex:1].uppercaseString : @"?";
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:18],
            NSForegroundColorAttributeName: UIColor.darkGrayColor,
        };
        CGSize textSize = [letter sizeWithAttributes:attrs];
        [letter drawAtPoint:CGPointMake((size - textSize.width) / 2.0,
                                        (size - textSize.height) / 2.0)
             withAttributes:attrs];
        UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return image;
    } @catch (NSException *exception) {
        return nil;
    }
}

// Icon hệ thống qua API riêng của UIKit (tra cứu runtime):
// +[UIImage _applicationIconImageForBundleIdentifier:format:scale:]
// format 2 cho icon lớn (~60pt), thử dần 1, 0 nếu không có.
- (UIImage *)systemIconForBundleID:(NSString *)bundleID {
    @try {
        SEL selector = NSSelectorFromString(
            @"_applicationIconImageForBundleIdentifier:format:scale:");
        if (![UIImage respondsToSelector:selector]) {
            return nil;
        }
        CGFloat scale = UIScreen.mainScreen.scale;
        UIImage *best = nil;
        for (NSInteger format = 0; format <= 12; format++) {
            UIImage *image = ((UIImage * (*)(id, SEL, NSString *, NSInteger, CGFloat))objc_msgSend)(
                [UIImage class], selector, bundleID, format, scale);
            if ([image isKindOfClass:[UIImage class]] && image.size.width >= 20) {
                if (!best || image.size.width > best.size.width) best = image;
                if (best.size.width >= 60) break;
            }
        }
        return best;
    } @catch (NSException *exception) {
    }
    return nil;
}

// Dự phòng: đọc file icon PNG ngay trong thư mục .app theo Info.plist.
- (UIImage *)iconFromBundlePath:(NSString *)bundlePath {
    @try {
        if (bundlePath.length == 0) {
            return nil;
        }
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
            [bundlePath stringByAppendingPathComponent:@"Info.plist"]];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        id icons = info[@"CFBundleIcons"];
        if ([icons isKindOfClass:[NSDictionary class]]) {
            id primary = icons[@"CFBundlePrimaryIcon"];
            if ([primary isKindOfClass:[NSDictionary class]] &&
                [primary[@"CFBundleIconFiles"] isKindOfClass:[NSArray class]]) {
                [names addObjectsFromArray:primary[@"CFBundleIconFiles"]];
            }
        }
        if ([info[@"CFBundleIconFiles"] isKindOfClass:[NSArray class]]) {
            [names addObjectsFromArray:info[@"CFBundleIconFiles"]];
        }
        for (NSString *key in @[@"CFBundleIcons~ipad", @"CFBundleIcons~iphone"]) {
            id d = info[key];
            if ([d isKindOfClass:[NSDictionary class]]) {
                id prim = d[@"CFBundlePrimaryIcon"];
                if ([prim isKindOfClass:[NSDictionary class]] &&
                    [prim[@"CFBundleIconFiles"] isKindOfClass:[NSArray class]])
                    [names addObjectsFromArray:prim[@"CFBundleIconFiles"]];
            }
        }
        if ([info[@"CFBundleIconFile"] isKindOfClass:[NSString class]])
            [names addObject:info[@"CFBundleIconFile"]];
        [names addObjectsFromArray:@[@"AppIcon60x60", @"AppIcon76x76", @"AppIcon83.5x83.5", @"AppIcon", @"Icon", @"icon"]];
        // Quét thư mục .app tìm file logo lớn nhất (AppIcon*/Icon*.png).
        @try {
            NSString *bestFile = nil; unsigned long long bestSize = 0;
            for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:bundlePath error:NULL] ?: @[]) {
                NSString *lf = f.lowercaseString;
                if (([lf hasPrefix:@"appicon"] || [lf hasPrefix:@"icon"]) &&
                    [lf hasSuffix:@".png"]) {
                    NSDictionary *attrs = [NSFileManager.defaultManager
                        attributesOfItemAtPath:[bundlePath stringByAppendingPathComponent:f] error:NULL];
                    unsigned long long sz = [attrs[NSFileSize] unsignedLongLongValue];
                    if (sz > bestSize) { bestSize = sz; bestFile = f; }
                }
            }
            if (bestFile) [names insertObject:bestFile atIndex:0];
        } @catch (NSException *e) {}
        NSFileManager *fm = NSFileManager.defaultManager;
        for (NSString *name in names) {
            if (![name isKindOfClass:[NSString class]] || name.length == 0) {
                continue;
            }
            NSString *base = name.stringByDeletingPathExtension;
            for (NSString *suffix in @[@"@3x.png", @"@2x.png", @".png", @"@3x", @"@2x", @""]) {
                NSString *file = [bundlePath stringByAppendingPathComponent:
                                  [base stringByAppendingString:suffix]];
                if ([fm fileExistsAtPath:file]) {
                    UIImage *image = [UIImage imageWithContentsOfFile:file];
                    if (image) {
                        return image;
                    }
                }
            }
        }
    } @catch (NSException *exception) {
    }
    return nil;
}

- (UIImage *)proxyIconForApp:(XPAppInfo *)app {
    @try {
        id proxy = app.proxy;
        if (!proxy) return nil;
        for (NSString *selName in @[@"iconDataForVariant:", @"_iconDataForVariant:"]) {
            SEL sel = NSSelectorFromString(selName);
            if (![proxy respondsToSelector:sel]) continue;
            for (NSInteger v = 0; v <= 4; v++) {
                id data = ((id (*)(id, SEL, NSInteger))objc_msgSend)(proxy, sel, v);
                if ([data isKindOfClass:[NSData class]] && [(NSData *)data length] > 0) {
                    UIImage *img = [UIImage imageWithData:data];
                    if (img) return img;
                }
            }
        }
        for (NSString *selName in @[@"_iconForVariant:", @"iconForVariant:", @"iconImageForVariant:"]) {
            SEL sel = NSSelectorFromString(selName);
            if (![proxy respondsToSelector:sel]) continue;
            for (NSInteger v = 0; v <= 4; v++) {
                id img = ((id (*)(id, SEL, NSInteger))objc_msgSend)(proxy, sel, v);
                if ([img isKindOfClass:[UIImage class]]) return img;
            }
        }
    } @catch (NSException *e) {}
    return nil;
}
- (UIImage *)normalizedIcon:(UIImage *)image {
    if (!image) return nil;
    @try {
        CGFloat size = 40.0, scale = UIScreen.mainScreen.scale;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
        [image drawInRect:CGRectMake(0, 0, size, size)];
        UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return out ?: image;
    } @catch (NSException *e) { return image; }
}
- (UIImage *)loadIconForApp:(XPAppInfo *)app {
    UIImage *image = [self systemIconForBundleID:app.bundleID];
    if (!image) image = [self proxyIconForApp:app];
    if (!image) image = [self iconFromBundlePath:app.bundlePath];
    return [self normalizedIcon:image];
}

- (void)applyIconForApp:(XPAppInfo *)app toCell:(XPAppPickerCell *)cell {
    cell.representedBundleID = app.bundleID;
    UIImage *cached = [self.iconCache objectForKey:app.bundleID];
    if (cached) {
        cell.iconView.image = cached;
        return;
    }
    cell.iconView.image = [self placeholderIconForApp:app];
    NSString *bundleID = app.bundleID;
    __weak XPAppPickerCell *weakCell = cell;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *image = [self loadIconForApp:app];
        if (!image) {
            return;
        }
        [self.iconCache setObject:image forKey:bundleID];
        dispatch_async(dispatch_get_main_queue(), ^{
            XPAppPickerCell *strongCell = weakCell;
            if ([strongCell.representedBundleID isEqualToString:bundleID]) {
                strongCell.iconView.image = image;
            }
        });
    });
}

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn app lên CarPlay";
    self.tableView = [[UITableView alloc]
        initWithFrame:self.view.bounds style:UITableViewStyleInsetGrouped];
    self.tableView.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];
    self.iconCache = [[NSCache alloc] init];
    self.iconCache.countLimit = 200;
    [self.tableView registerClass:[XPAppPickerCell class]
           forCellReuseIdentifier:XPAppPickerCellID];
    self.tableView.rowHeight = 56.0;
    self.selectedIDs = [self loadSelectedIDs];
    self.allApps = [self loadInstalledUserApps];
    self.visibleApps = self.allApps;

    UISearchController *search =
        [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"Tìm app";
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
    self.navigationItem.rightBarButtonItem = self.editButtonItem;
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    [self.tableView setEditing:editing animated:animated];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text.lowercaseString ?: @"";
    if (query.length == 0) {
        self.visibleApps = self.allApps;
    } else {
        NSMutableArray<XPAppInfo *> *filtered = [NSMutableArray array];
        for (XPAppInfo *app in self.allApps) {
            if ([app.name.lowercaseString containsString:query] ||
                [app.bundleID.lowercaseString containsString:query]) {
                [filtered addObject:app];
            }
        }
        self.visibleApps = filtered;
    }
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    return MAX((NSInteger)self.visibleApps.count, 1);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"Đang có trên xe" : @"Thêm ứng dụng";
}
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 1 && self.visibleApps.count > 1;
}
- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from
      toIndexPath:(NSIndexPath *)to {
    NSMutableArray *apps = [self.allApps mutableCopy];
    XPAppInfo *app = self.visibleApps[from.row];
    [apps removeObject:app];
    NSUInteger idx = MIN((NSUInteger)to.row, apps.count);
    [apps insertObject:app atIndex:idx];
    self.allApps = apps;
    self.visibleApps = apps;
    // Lưu thứ tự app đã chọn theo thứ tự mới.
    NSMutableArray *ordered = [NSMutableArray array];
    for (XPAppInfo *a in apps) {
        if ([self.selectedIDs containsObject:a.bundleID.lowercaseString])
            [ordered addObject:a.bundleID.lowercaseString];
    }
    CFPreferencesSetAppValue(CFSTR("bridgedBundleIDs"),
        (__bridge CFPropertyListRef)[ordered componentsJoinedByString:@", "],
        (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"Mã QR, Lên Xe, Xuống Xe là mục đặc biệt của XePro trên màn xe.";
    return @"Bật app nào thì app đó hiện trên lưới CarPlay. Chạm vào app để đổi cỡ 60/80/100%. Bấm Sửa để đổi thứ tự. "
           @"Đổi xong hãy respring rồi cắm lại CarPlay. "
           @"Chỉ dùng khi xe dừng hoặc cho hành khách.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    XPAppPickerCell *cell =
        [tableView dequeueReusableCellWithIdentifier:XPAppPickerCellID
                                        forIndexPath:indexPath];
    if (indexPath.section == 0) {
        NSArray *titles = @[@"Mã QR", @"Lên Xe", @"Xuống Xe"];
        NSArray *subs = @[@"QR nhận tiền trên màn xe", @"Âm chào khi khách lên xe", @"Âm chào khi khách xuống xe"];
        cell.nameLabel.text = titles[indexPath.row];
        cell.detailLabel.text = subs[indexPath.row];
        cell.iconView.image = [self placeholderIconForApp:({
            XPAppInfo *tmp = [[XPAppInfo alloc] init];
            tmp.name = titles[indexPath.row]; tmp;
        })];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [[UISwitch alloc] init];
        [XPPreferences.sharedPreferences reload];
        toggle.on = indexPath.row == 0 ? XPPreferences.sharedPreferences.qrEnabled
                                        : XPPreferences.sharedPreferences.greetingEnabled;
        toggle.tag = 1000 + indexPath.row;
        [toggle addTarget:self action:@selector(pseudoToggleChanged:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }
    if (self.visibleApps.count == 0) {
        cell.nameLabel.text = self.allApps.count == 0
            ? @"Không đọc được danh sách app"
            : @"Không tìm thấy app";
        cell.detailLabel.text = self.allApps.count == 0
            ? @"Hãy dùng ô nhập tay bundle ID hoặc bật Hiện mọi app ở trang trước."
            : nil;
        cell.iconView.image = nil;
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    XPAppInfo *app = self.visibleApps[indexPath.row];
    cell.nameLabel.text = app.name;
    cell.detailLabel.text = [NSString stringWithFormat:@"%@ • Cỡ %ld%%",
        app.bundleID, (long)[self sizeForBundleID:app.bundleID]];
    [self applyIconForApp:app toCell:cell];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = [self.selectedIDs containsObject:app.bundleID.lowercaseString];
    toggle.tag = indexPath.row;
    [toggle addTarget:self
               action:@selector(toggleChanged:)
     forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (NSInteger)sizeForBundleID:(NSString *)bundleID {
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("appSizes"),
        (__bridge CFStringRef)XPPreferencesDomain);
    NSInteger size = 100;
    if (v) {
        NSString *text = (__bridge NSString *)v;
        if ([text isKindOfClass:[NSString class]]) {
            for (NSString *part in [text componentsSeparatedByString:@","]) {
                NSArray *kv = [part componentsSeparatedByString:@":"];
                if (kv.count == 2 && [((NSString *)kv[0]).lowercaseString isEqualToString:bundleID.lowercaseString])
                    size = [kv[1] integerValue];
            }
        }
        CFRelease(v);
    }
    return size == 60 || size == 80 ? size : 100;
}
- (void)setSize:(NSInteger)size forBundleID:(NSString *)bundleID {
    NSMutableDictionary *sizes = [NSMutableDictionary dictionary];
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("appSizes"),
        (__bridge CFStringRef)XPPreferencesDomain);
    if (v) {
        NSString *text = (__bridge NSString *)v;
        if ([text isKindOfClass:[NSString class]]) {
            for (NSString *part in [text componentsSeparatedByString:@","]) {
                NSArray *kv = [part componentsSeparatedByString:@":"];
                if (kv.count == 2) sizes[((NSString *)kv[0]).lowercaseString] = kv[1];
            }
        }
        CFRelease(v);
    }
    sizes[bundleID.lowercaseString] = [NSString stringWithFormat:@"%ld", (long)size];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *k in sizes) [parts addObject:[NSString stringWithFormat:@"%@:%@", k, sizes[k]]];
    CFPreferencesSetAppValue(CFSTR("appSizes"),
        (__bridge CFPropertyListRef)[parts componentsJoinedByString:@","],
        (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1 || indexPath.row >= (NSInteger)self.visibleApps.count) return;
    XPAppInfo *app = self.visibleApps[indexPath.row];
    NSInteger cur = [self sizeForBundleID:app.bundleID];
    NSInteger next = cur == 100 ? 60 : (cur == 60 ? 80 : 100);
    [self setSize:next forBundleID:app.bundleID];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)pseudoToggleChanged:(UISwitch *)toggle {
    NSString *key = toggle.tag == 1000 ? @"qrEnabled" : @"greetingEnabled";
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
        (__bridge CFPropertyListRef)@(toggle.isOn),
        (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
    [self.tableView reloadData];
}
- (void)toggleChanged:(UISwitch *)toggle {
    if (toggle.tag < 0 || toggle.tag >= (NSInteger)self.visibleApps.count) {
        return;
    }
    XPAppInfo *app = self.visibleApps[toggle.tag];
    if (toggle.isOn) {
        [self.selectedIDs addObject:app.bundleID.lowercaseString];
    } else {
        [self.selectedIDs removeObject:app.bundleID.lowercaseString];
    }
    [self saveSelectedIDs];
}

@end
