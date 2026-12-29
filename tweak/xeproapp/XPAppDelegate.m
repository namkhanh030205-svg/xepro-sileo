#import "XPAppDelegate.h"
#import "../Sources/XPPreferences.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>

// App điều khiển XePro viết gốc: 3 tab Trang chủ / Ứng dụng / Cài đặt,
// dùng chung cấu hình com.xepro.carplay với tweak.
static void XPSetPref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
        (__bridge CFPropertyListRef)value, (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
    [XPPreferences.sharedPreferences reload];
}
static BOOL XPLicenseOK(void) {
    [XPPreferences.sharedPreferences reload];
    NSString *key = XPPreferences.sharedPreferences.licenseKey.uppercaseString;
    if ([key hasPrefix:@"XEPRO-"] && key.length >= 11) return YES;
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("trialStart"),
        (__bridge CFStringRef)XPPreferencesDomain);
    double start = v ? [(__bridge NSNumber *)v doubleValue] : 0;
    if (v) CFRelease(v);
    if (start == 0) { XPSetPref(@"trialStart", @([NSDate date].timeIntervalSince1970)); return YES; }
    return [NSDate date].timeIntervalSince1970 - start < 7 * 24 * 3600;
}

@interface XPHomeController : UITableViewController <SFSpeechRecognizerDelegate>
@property (nonatomic, strong) SFSpeechRecognizer *recognizer;
@property (nonatomic, strong) AVAudioEngine *engine;
@property (nonatomic, strong) SFSpeechAudioBufferRecognitionRequest *request;
@end
@implementation XPHomeController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"XePro";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self; self.tableView.delegate = self;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 2 : (s == 1 ? 4 : (s == 2 ? 3 : 1));
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"", @"Chức năng", @"Ra lệnh giọng nói", @"Cần giúp đỡ?"][s];
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                reuseIdentifier:nil];
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    if (ip.section == 0 && ip.row == 0) {
        c.textLabel.text = @"Bật XePro";
        UISwitch *sw = [[UISwitch alloc] init]; sw.on = p.enabled;
        [sw addTarget:self action:@selector(masterChanged:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    } else if (ip.section == 0) {
        c.textLabel.text = XPLicenseOK() ? @"Bản quyền: đang dùng thử / đã kích hoạt"
                                         : @"Bản quyền: hết hạn dùng thử";
        c.detailTextLabel.text = @"Nhập key trong tab Cài đặt";
    } else if (ip.section == 1) {
        NSArray *rows = @[
            @[@"Đưa ứng dụng lên xe", [NSString stringWithFormat:@"Đã chọn %lu ứng dụng",
                (unsigned long)p.bridgedBundleIDs.count]],
            @[@"Chia đôi màn hình", p.splitEnabled ? @"Đang bật" : @"Đang tắt"],
            @[@"Bong bóng tốc độ", p.speedBubbleEnabled ? @"Đang bật (GPS)" : @"Đang tắt"],
            @[@"Mã QR nhận tiền", p.qrEnabled ? @"Đang bật" : @"Đang tắt"]];
        c.textLabel.text = rows[ip.row][0];
        c.detailTextLabel.text = rows[ip.row][1];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 2) {
        c.textLabel.text = @[@"Mở nhạc", @"Mở bản đồ", @"Hỏi đáp / nghe lệnh"][ip.row];
        c.detailTextLabel.text = @"Chạm để nói lệnh tiếng Việt";
    } else {
        c.textLabel.text = @"Hướng dẫn & hỗ trợ";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}
- (void)masterChanged:(UISwitch *)sw { XPSetPref(@"enabled", @(sw.isOn)); }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 && ip.row == 0) {
        self.tabBarController.selectedIndex = 1;
    } else if (ip.section == 1 && ip.row == 1) {
        XPSetPref(@"splitEnabled", @(!XPPreferences.sharedPreferences.splitEnabled));
        [t reloadData];
    } else if (ip.section == 1 && ip.row == 2) {
        XPSetPref(@"speedBubbleEnabled", @(!XPPreferences.sharedPreferences.speedBubbleEnabled));
        [t reloadData];
    } else if (ip.section == 1 && ip.row == 3) {
        XPSetPref(@"qrEnabled", @(!XPPreferences.sharedPreferences.qrEnabled));
        [t reloadData];
    } else if (ip.section == 2) {
        [self listenForCommand];
    } else if (ip.section == 3) {
        [self showText:@"Hướng dẫn" body:@"1. Bật XePro ở Trang chủ.\n2. Tab Ứng dụng: chọn app đưa lên xe (mở Cài đặt → XePro để chọn đầy đủ kèm logo).\n3. Respring rồi cắm CarPlay.\n4. QR, hình nền, âm chào chỉnh trong tab Cài đặt hoặc Cài đặt → XePro.\nChỉ thao tác khi xe dừng hoặc để hành khách làm."];
    }
}
- (void)showText:(NSString *)title body:(NSString *)body {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:body
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)listenForCommand {
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                [self showText:@"Giọng nói" body:@"Chưa được cấp quyền nhận dạng giọng nói/micro."];
                return;
            }
            @try {
                self.recognizer = [[SFSpeechRecognizer alloc]
                    initWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi-VN"]];
                self.engine = [[AVAudioEngine alloc] init];
                self.request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
                AVAudioInputNode *input = self.engine.inputNode;
                [input installTapOnBus:0 bufferSize:1024 format:[input outputFormatForBus:0]
                                 block:^(AVAudioPCMBuffer *buf, AVAudioTime *when) {
                    [self.request appendAudioPCMBuffer:buf];
                }];
                [self.engine prepare];
                NSError *err = nil;
                [self.engine startAndReturnError:&err];
                __weak typeof(self) weak = self;
                [self.recognizer recognitionTaskWithRequest:self.request
                    resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
                    NSString *text = result.bestTranscription.formattedString.lowercaseString ?: @"";
                    if (result.isFinal || error) {
                        [weak.engine stop];
                        [weak.engine.inputNode removeTapOnBus:0];
                        [weak handleCommand:text];
                    }
                }];
                [self showText:@"Đang nghe…" body:@"Nói: mở nhạc / mở bản đồ / mở YouTube"];
            } @catch (NSException *e) {
                [self showText:@"Giọng nói" body:@"Không khởi động được nhận dạng giọng nói."];
            }
        });
    }];
}
- (void)handleCommand:(NSString *)text {
    NSString *url = nil;
    if ([text containsString:@"nhạc"]) url = @"music://";
    else if ([text containsString:@"bản đồ"] || [text containsString:@"chỉ đường"]) url = @"maps://";
    else if ([text containsString:@"youtube"]) url = @"youtube://";
    else if ([text containsString:@"tiktok"]) url = @"tiktok://";
    if (url) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
    } else if (text.length) {
        [self showText:@"Đã nghe" body:text];
    }
}
@end

@interface XPAppsController : UITableViewController
@end
@implementation XPAppsController
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Ứng dụng";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self; self.tableView.delegate = self;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    [XPPreferences.sharedPreferences reload];
    return s == 0 ? 3 : MAX((NSInteger)XPPreferences.sharedPreferences.bridgedBundleIDs.count, 1);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Đang có trên xe" : @"Ứng dụng đã chọn";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                                reuseIdentifier:nil];
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    if (ip.section == 0) {
        c.textLabel.text = @[@"Mã QR", @"Lên Xe", @"Xuống Xe"][ip.row];
        c.detailTextLabel.text = @[@"QR nhận tiền", @"Âm chào khách lên xe", @"Âm chào khách xuống xe"][ip.row];
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = ip.row == 0 ? p.qrEnabled : p.greetingEnabled;
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(pseudoChanged:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    } else {
        NSArray *ids = [p.bridgedBundleIDs.allObjects sortedArrayUsingSelector:@selector(compare:)];
        c.textLabel.text = ids.count ? ids[ip.row] : @"Chưa chọn ứng dụng nào";
        c.detailTextLabel.text = @"Chọn thêm trong Cài đặt → XePro → Chọn app hiện lên CarPlay (có logo, tìm kiếm, đổi cỡ/thứ tự)";
    }
    return c;
}
- (void)pseudoChanged:(UISwitch *)sw {
    XPSetPref(sw.tag == 0 ? @"qrEnabled" : @"greetingEnabled", @(sw.isOn));
    [self.tableView reloadData];
}
@end

@interface XPSettingsController : UITableViewController
@end
static NSString *XPConvertTelex(NSString *input) {
    NSMutableString *s = [input mutableCopy];
    NSArray *pairs = @[
        @[@"aa", @"â"], @[@"aw", @"ă"], @[@"ee", @"ê"], @[@"oo", @"ô"],
        @[@"ow", @"ơ"], @[@"uw", @"ư"], @[@"dd", @"đ"],
        @[@"AA", @"Â"], @[@"AW", @"Ă"], @[@"EE", @"Ê"], @[@"OO", @"Ô"],
        @[@"OW", @"Ơ"], @[@"UW", @"Ư"], @[@"DD", @"Đ"]];
    for (NSArray *pair in pairs)
        [s replaceOccurrencesOfString:pair[0] withString:pair[1]
                              options:0 range:NSMakeRange(0, s.length)];
    // Dấu thanh đơn giản: s/f/r/x/j cuối âm tiết -> bỏ ký tự dấu, thêm dấu
    // tổ hợp (combining) sau nguyên âm cuối. Đủ dùng cho bảng chữ trên xe.
    NSDictionary *tones = @{@"s": @"\u0301", @"f": @"\u0300", @"r": @"\u0309",
                            @"x": @"\u0303", @"j": @"\u0323"};
    NSMutableString *out = [NSMutableString string];
    NSArray *words = [s componentsSeparatedByString:@" "];
    for (NSString *word in words) {
        NSMutableString *w = [word mutableCopy];
        if (w.length > 2) {
            NSString *last = [w substringFromIndex:w.length - 1].lowercaseString;
            NSString *tone = tones[last];
            if (tone) {
                [w deleteCharactersInRange:NSMakeRange(w.length - 1, 1)];
                [w appendString:tone];
            }
        }
        if (out.length) [out appendString:@" "];
        [out appendString:w];
    }
    return out;
}
@implementation XPSettingsController
- (void)mousePan:(UIPanGestureRecognizer *)g { [self mouseMove:[g locationInView:g.view] inView:g.view]; }
- (void)mouseTap:(UITapGestureRecognizer *)g { [self mouseMove:[g locationInView:g.view] inView:g.view]; }
- (void)mouseMove:(CGPoint)pt inView:(UIView *)view {
    if (view.bounds.size.width == 0) return;
    XPSetPref(@"mouseX", @(pt.x / view.bounds.size.width));
    XPSetPref(@"mouseY", @(pt.y / view.bounds.size.height));
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Cài đặt";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self; self.tableView.delegate = self;
}
- (NSArray *)rows {
    return @[
        @[@"Màn hình xe", @[@"Hình nền CarPlay", @"Ẩn tên ứng dụng", @"Chia đôi màn hình", @"Bàn phím Telex", @"Con trỏ chuột"]],
        @[@"Lời chào", @[@"Âm chào Lên/Xuống Xe", @"Màn chào khi kết nối (QR)"]],
        @[@"Sự cố", @[@"Khởi động lại giao diện", @"Gửi nhật ký lỗi"]],
        @[@"Giới thiệu", @[@"Ngôn ngữ: Tiếng Việt", @"Có gì mới", @"Giới thiệu XePro", @"Nhập key bản quyền"]],
    ];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.rows.count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return [self.rows[s][1] count];
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return self.rows[s][0]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                reuseIdentifier:nil];
    c.textLabel.text = self.rows[ip.section][1][ip.row];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)alert:(NSString *)title body:(NSString *)body {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:body
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSString *label = self.rows[ip.section][1][ip.row];
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    if ([label isEqualToString:@"Hình nền CarPlay"]) {
        XPSetPref(@"wallpaperEnabled", @(!p.wallpaperEnabled));
        [self alert:label body:@"Đã đổi trạng thái hình nền. Chọn màu/ảnh và độ mờ trong Cài đặt → XePro."];
    } else if ([label isEqualToString:@"Ẩn tên ứng dụng"]) {
        XPSetPref(@"gridHideNames", @(!p.gridHideNames));
    } else if ([label isEqualToString:@"Chia đôi màn hình"]) {
        XPSetPref(@"splitEnabled", @(!p.splitEnabled));
    } else if ([label isEqualToString:@"Bàn phím Telex"]) {
        XPSetPref(@"telexEnabled", @YES);
        UIAlertController *a = [UIAlertController alertControllerWithTitle:label
            message:@"Gõ Telex, chữ tiếng Việt hiện trên màn xe" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"Ví dụ: Xin chaof, lais xe an toanf";
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Gửi lên xe" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *act) {
                XPSetPref(@"telexText", XPConvertTelex(a.textFields.firstObject.text ?: @""));
            }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    } else if ([label isEqualToString:@"Con trỏ chuột"]) {
        XPSetPref(@"mouseEnabled", @YES);
        UIViewController *pad = [[UIViewController alloc] init];
        pad.title = @"Bàn di chuột — chạm/kéo";
        pad.view.backgroundColor = UIColor.systemBackgroundColor;
        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, 320, 80)];
        hint.numberOfLines = 0;
        hint.text = @"Chạm và kéo trên màn hình này, con trỏ vàng trên màn xe sẽ di chuyển theo.";
        [pad.view addSubview:hint];
        [pad.view addGestureRecognizer:[[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(mousePan:)]];
        [pad.view addGestureRecognizer:[[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(mouseTap:)]];
        [self.navigationController pushViewController:pad animated:YES];
    } else if ([label hasPrefix:@"Âm chào"]) {
        XPSetPref(@"greetingEnabled", @(!p.greetingEnabled));
    } else if ([label hasPrefix:@"Màn chào"]) {
        XPSetPref(@"qrShowOnConnect", @(!p.qrShowOnConnect));
        XPSetPref(@"qrEnabled", @YES);
    } else if ([label isEqualToString:@"Khởi động lại giao diện"]) {
        [self alert:label body:@"Hãy respring bằng Dopamine/Sileo (Restart SpringBoard) rồi cắm lại CarPlay."];
    } else if ([label isEqualToString:@"Gửi nhật ký lỗi"]) {
        NSString *log = [NSString stringWithFormat:@"XePro log\nEnabled:%d Bridge:%d QR:%d Greeting:%d\nApps:%@",
            p.enabled, p.appBridgeEnabled, p.qrEnabled, p.greetingEnabled,
            [p.bridgedBundleIDs.allObjects componentsJoinedByString:@","]];
        UIActivityViewController *share = [[UIActivityViewController alloc]
            initWithActivityItems:@[log] applicationActivities:nil];
        [self presentViewController:share animated:YES completion:nil];
    } else if ([label isEqualToString:@"Nhập key bản quyền"]) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:label
            message:@"Nhập key dạng XEPRO-XXXX-XXXX" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"XEPRO-"; }];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *act) {
                XPSetPref(@"licenseKey", a.textFields.firstObject.text ?: @"");
                [self alert:@"Bản quyền" body:XPLicenseOK() ? @"Đã kích hoạt." : @"Key chưa đúng định dạng."];
            }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    } else if ([label isEqualToString:@"Có gì mới"]) {
        [self alert:label body:@"Bản mới nhất: chọn app kèm logo (mọi app kể cả hệ thống), hình nền, QR VietQR/chọn ảnh, âm chào, chia màn hình, Telex, chuột, giọng nói, app điều khiển 3 tab."];
    } else {
        [self alert:label body:@"XePro — tweak CarPlay viết gốc cho iPhone jailbreak rootless, iOS 15–18. Chỉ dùng khi xe dừng hoặc cho hành khách."];
    }
}
@end

@implementation XPAppDelegate
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UITabBarController *tabs = [[UITabBarController alloc] init];
    XPHomeController *home = [[XPHomeController alloc] init];
    home.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Trang chủ"
        image:[UIImage systemImageNamed:@"house"] tag:0];
    XPAppsController *apps = [[XPAppsController alloc] init];
    apps.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Ứng dụng"
        image:[UIImage systemImageNamed:@"square.grid.2x2"] tag:1];
    XPSettingsController *settings = [[XPSettingsController alloc] init];
    settings.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Cài đặt"
        image:[UIImage systemImageNamed:@"gearshape"] tag:2];
    tabs.viewControllers = @[
        [[UINavigationController alloc] initWithRootViewController:home],
        [[UINavigationController alloc] initWithRootViewController:apps],
        [[UINavigationController alloc] initWithRootViewController:settings]];
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    (void)XPLicenseOK();
    return YES;
}
@end
