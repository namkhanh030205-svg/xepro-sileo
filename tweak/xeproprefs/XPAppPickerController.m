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
@end

@implementation XPAppInfo
@end

@interface XPAppPickerController () <UISearchResultsUpdating, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<XPAppInfo *> *allApps;
@property (nonatomic, strong) NSArray<XPAppInfo *> *visibleApps;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedIDs;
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
        return;
    }
    XPAppInfo *info = [[XPAppInfo alloc] init];
    info.name = cleanName;
    info.bundleID = lowerID;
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
        NSString *lowerID = bundleID.lowercaseString;
        NSString *type = [self callObject:proxy
                                 selector:NSSelectorFromString(@"applicationType")];
        NSString *lowerType = [type isKindOfClass:[NSString class]]
            ? type.lowercaseString : @"";
        // Chỉ bỏ app hệ thống của Apple (đã có sẵn trên CarPlay).
        // KHÔNG bắt buộc applicationType == "User": LaunchServices có thể
        // báo kiểu khác cho một số app cài từ App Store/sideload, lọc chặt
        // kiểu cũ làm mất app thật (vd YouTube) khỏi danh sách.
        if ([lowerType isEqualToString:@"system"] &&
            [lowerID hasPrefix:@"com.apple."]) {
            continue;
        }
        // App ẩn chỉ bỏ khi không phải app người dùng.
        if ([self callBool:proxy selector:NSSelectorFromString(@"isHidden")] &&
            ![lowerType isEqualToString:@"user"]) {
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
        [self addAppWithName:name bundleID:lowerID into:apps];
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
        if (![bundleID isKindOfClass:[NSString class]] ||
            [bundleID.lowercaseString hasPrefix:@"com.apple."]) {
            return;
        }
        NSString *name = info[@"CFBundleDisplayName"];
        if (![name isKindOfClass:[NSString class]] || name.length == 0) {
            name = info[@"CFBundleName"];
        }
        [self addAppWithName:name bundleID:bundleID into:apps];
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
        [self addAppWithName:knownNames[bundleID] bundleID:bundleID into:byID];
    }

    NSMutableArray<XPAppInfo *> *apps = [byID.allValues mutableCopy];
    [apps sortUsingComparator:^NSComparisonResult(XPAppInfo *a, XPAppInfo *b) {
        return [a.name localizedStandardCompare:b.name];
    }];
    return apps;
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
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text.lowercaseString ?: @"";
    if (query.length == 0) {
        self.visibleApps = self.allApps;
    } else {
        NSMutableArray<XPAppInfo *> *filtered = [NSMutableArray array];
        for (XPAppInfo *app in self.allApps) {
            if ([app.name.lowercaseString containsString:query] ||
                [app.bundleID containsString:query]) {
                [filtered addObject:app];
            }
        }
        self.visibleApps = filtered;
    }
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return MAX((NSInteger)self.visibleApps.count, 1);
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    return @"Bật app nào thì app đó hiện trên lưới CarPlay. "
           @"Đổi xong hãy respring rồi cắm lại CarPlay. "
           @"Chỉ dùng khi xe dừng hoặc cho hành khách.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:XPAppPickerCellID];
    if (!cell) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleSubtitle
          reuseIdentifier:XPAppPickerCellID];
    }
    if (self.visibleApps.count == 0) {
        cell.textLabel.text = self.allApps.count == 0
            ? @"Không đọc được danh sách app"
            : @"Không tìm thấy app";
        cell.detailTextLabel.text = self.allApps.count == 0
            ? @"Hãy dùng ô nhập tay bundle ID hoặc bật Hiện mọi app ở trang trước."
            : nil;
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    XPAppInfo *app = self.visibleApps[indexPath.row];
    cell.textLabel.text = app.name;
    cell.detailTextLabel.text = app.bundleID;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    UISwitch *toggle = [[UISwitch alloc] init];
    toggle.on = [self.selectedIDs containsObject:app.bundleID];
    toggle.tag = indexPath.row;
    [toggle addTarget:self
               action:@selector(toggleChanged:)
     forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)toggleChanged:(UISwitch *)toggle {
    if (toggle.tag < 0 || toggle.tag >= (NSInteger)self.visibleApps.count) {
        return;
    }
    XPAppInfo *app = self.visibleApps[toggle.tag];
    if (toggle.isOn) {
        [self.selectedIDs addObject:app.bundleID];
    } else {
        [self.selectedIDs removeObject:app.bundleID];
    }
    [self saveSelectedIDs];
}

@end
