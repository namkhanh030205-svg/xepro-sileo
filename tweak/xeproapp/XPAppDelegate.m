#import "XPAppDelegate.h"
#import "../Sources/XPPreferences.h"
#import "../Sources/XPVietQR.h"
#import "../Sources/XPLicense.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

// App điều khiển XePro 0.5.0 viết gốc: 3 tab Trang chủ / Ứng dụng / Cài đặt,
// các trang chi tiết dùng chung cấu hình com.xepro.carplay với tweak.
// Mọi khóa mới đọc/ghi trực tiếp qua CFPreferences (không phụ thuộc
// property của XPPreferences), ghi xong phát Darwin notification.

// ---------- Đọc/ghi prefs theo khóa thô ----------
static void XPSetPref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
        (__bridge CFPropertyListRef)value, (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
    [XPPreferences.sharedPreferences reload];
}
static id XPGetPref(NSString *key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
        (__bridge CFStringRef)XPPreferencesDomain);
    return v ? (__bridge_transfer id)v : nil;
}
static BOOL XPBool(NSString *key, BOOL def) {
    id v = XPGetPref(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : def;
}
static double XPDouble(NSString *key, double def) {
    id v = XPGetPref(key);
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : def;
}
static NSString *XPString(NSString *key, NSString *def) {
    id v = XPGetPref(key);
    return [v isKindOfClass:[NSString class]] ? v : def;
}
static NSData *XPData(NSString *key) {
    id v = XPGetPref(key);
    return [v isKindOfClass:[NSData class]] ? v : nil;
}
static UIColor *XPColorFromHex(NSString *hex, UIColor *fallback) {
    NSString *h = [[hex stringByReplacingOccurrencesOfString:@"#" withString:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    unsigned int v = 0;
    if (h.length != 6 || ![[NSScanner scannerWithString:h] scanHexInt:&v]) return fallback;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1];
}
// 0 = chưa có/hết hạn, 1 = đang dùng thử, 2 = đã kích hoạt.
static NSInteger XPLicenseState(void) {
    XPLicenseStatus st = XPLicense.currentInfo.status;
    if (st == XPLicenseStatusActive) return 2;
    if (st == XPLicenseStatusTrial || st == XPLicenseStatusGrace) return 1;
    return 0;
}
static BOOL XPLicenseOK(void) { return XPLicense.currentInfo.allowsUse; }
static NSString *XPLicenseText(void) { return XPLicense.currentInfo.statusText; }

// ---------- Mô hình dòng cho trang chi tiết dùng chung ----------
static NSDictionary *XPRow(NSString *type, NSString *title, NSDictionary *extra) {
    NSMutableDictionary *d = [@{@"type": type, @"title": title} mutableCopy];
    if (extra) [d addEntriesFromDictionary:extra];
    return d;
}
static NSDictionary *XPToggle(NSString *t, NSString *k, BOOL def, NSString *sub) {
    return XPRow(@"toggle", t, @{@"key": k, @"def": @(def), @"sub": sub ?: @""});
}
static NSDictionary *XPToggleR(NSString *t, NSString *k, BOOL def, NSString *sub) {
    return XPRow(@"toggle", t, @{@"key": k, @"def": @(def), @"sub": sub ?: @"",
                                 @"reload": @YES});
}
static NSDictionary *XPPicker(NSString *t, NSString *k, id def,
                              NSArray *labels, NSArray *values, NSString *sub) {
    return XPRow(@"picker", t, @{@"key": k, @"def": def, @"labels": labels,
                                 @"values": values, @"sub": sub ?: @""});
}
static NSDictionary *XPSeg(NSString *t, NSString *k, id def,
                           NSArray *labels, NSArray *values) {
    return XPRow(@"segmented", t, @{@"key": k, @"def": def, @"labels": labels,
                                    @"values": values, @"reload": @YES});
}
static NSDictionary *XPSlider(NSString *t, NSString *k, double def,
                              double mn, double mx, NSString *fmt, double mult) {
    return XPRow(@"slider", t, @{@"key": k, @"def": @(def), @"min": @(mn),
                                 @"max": @(mx), @"fmt": fmt, @"mult": @(mult)});
}
static NSDictionary *XPBtn(NSString *t, NSString *action, NSString *sub) {
    return XPRow(@"button", t, @{@"action": action, @"sub": sub ?: @""});
}
static NSDictionary *XPBtnX(NSString *t, NSString *action, NSString *sub,
                            NSDictionary *extra) {
    NSMutableDictionary *d = [XPBtn(t, action, sub) mutableCopy];
    [d addEntriesFromDictionary:extra];
    return d;
}
static NSDictionary *XPNav(NSString *t, NSString *page, NSString *sub) {
    return XPRow(@"nav", t, @{@"page": page, @"sub": sub ?: @""});
}
static NSDictionary *XPInfo(NSString *t, NSString *sub) {
    return XPRow(@"info", t, @{@"sub": sub ?: @""});
}
static NSDictionary *XPEdit(NSString *t, NSString *k, NSString *def,
                            NSString *placeholder, NSString *sub) {
    return XPRow(@"edit", t, @{@"key": k, @"def": def ?: @"",
                               @"placeholder": placeholder ?: @"",
                               @"sub": sub ?: @""});
}
static NSDictionary *XPRadio(NSString *t, NSString *k, NSString *value, NSString *sub) {
    return XPRow(@"radio", t, @{@"key": k, @"value": value, @"sub": sub ?: @""});
}
static NSDictionary *XPSec(NSString *header, NSString *footer, NSArray *rows) {
    return @{@"header": header ?: @"", @"footer": footer ?: @"", @"rows": rows};
}
static NSDictionary *XPSecPreview(NSString *kind, NSArray *rows) {
    return @{@"preview": kind, @"header": @"", @"footer": @"", @"rows": rows};
}
static char XPRowAssocKey;
static void XPAttachRow(id control, NSDictionary *row) {
    objc_setAssociatedObject(control, &XPRowAssocKey, row,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static NSDictionary *XPAttachedRow(id control) {
    return objc_getAssociatedObject(control, &XPRowAssocKey);
}

// ---------- Khung xem trước: chia màn / bong bóng / lưới ----------
@interface XPPreviewView : UIView
@property (nonatomic, copy) NSString *kind; // split | bubble | grid
@end
@implementation XPPreviewView
- (UILabel *)box:(CGRect)f color:(UIColor *)c text:(NSString *)text font:(CGFloat)size {
    UILabel *l = [[UILabel alloc] initWithFrame:f];
    l.backgroundColor = c;
    l.text = text;
    l.textColor = UIColor.whiteColor;
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
    l.layer.cornerRadius = 10;
    l.clipsToBounds = YES;
    [self addSubview:l];
    return l;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    if (w < 50 || h < 50) return;
    if ([self.kind isEqualToString:@"split"]) {
        // Dọc: hai ô cạnh nhau hẹp; Ngang: hai ô rộng bên dưới.
        [self box:CGRectMake(16, 8, 90, 20) color:UIColor.clearColor
             text:@"Dọc" font:13].textColor = UIColor.secondaryLabelColor;
        CGFloat pw = (w * 0.42 - 24) / 2;
        [self box:CGRectMake(16, 32, pw, h - 48) color:UIColor.systemBlueColor
             text:@"Bản đồ" font:13];
        [self box:CGRectMake(20 + pw, 32, pw, h - 48) color:UIColor.systemRedColor
             text:@"YouTube" font:13];
        CGFloat lx = w * 0.46, lw = (w - lx - 20) / 2;
        [self box:CGRectMake(lx, 8, 90, 20) color:UIColor.clearColor
             text:@"Ngang" font:13].textColor = UIColor.secondaryLabelColor;
        [self box:CGRectMake(lx, 32, lw, h - 48) color:UIColor.systemBlueColor
             text:@"Bản đồ" font:13];
        [self box:CGRectMake(lx + lw + 4, 32, lw, h - 48) color:UIColor.systemRedColor
             text:@"YouTube" font:13];
    } else if ([self.kind isEqualToString:@"bubble"]) {
        BOOL horizontal = XPDouble(@"bubbleShape", 0) == 1;
        UIColor *bg = XPColorFromHex(XPString(@"bubbleColorHex", @"101820"),
                                     UIColor.darkGrayColor);
        if (XPBool(@"bubbleTransparent", NO)) bg = [bg colorWithAlphaComponent:0.35];
        CGFloat pw = horizontal ? MIN(w - 40, 300) : 104;
        CGFloat ph = horizontal ? 92 : h - 24;
        UIView *pill = [[UIView alloc] initWithFrame:
            CGRectMake((w - pw) / 2, (h - ph) / 2, pw, ph)];
        pill.backgroundColor = bg;
        pill.layer.cornerRadius = MIN(pw, ph) / 2.6;
        [self addSubview:pill];
        UILabel *speed = [[UILabel alloc] initWithFrame:
            horizontal ? CGRectMake(8, 8, pw * 0.34, ph - 16)
                       : CGRectMake(4, 10, pw - 8, 62)];
        speed.numberOfLines = 2;
        speed.textAlignment = NSTextAlignmentCenter;
        speed.textColor = UIColor.whiteColor;
        speed.attributedText = [[NSAttributedString alloc] initWithString:@"58\nkm/h"
            attributes:@{NSFontAttributeName:
                [UIFont monospacedDigitSystemFontOfSize:30 weight:UIFontWeightBold]}];
        [pill addSubview:speed];
        CGFloat badge = 46;
        CGRect bf = horizontal
            ? CGRectMake(pw * 0.42, (ph - badge) / 2, badge, badge)
            : CGRectMake((pw - badge) / 2, 80, badge, badge);
        UILabel *limit = [[UILabel alloc] initWithFrame:bf];
        limit.backgroundColor = UIColor.whiteColor;
        limit.textColor = UIColor.blackColor;
        limit.text = @"60";
        limit.textAlignment = NSTextAlignmentCenter;
        limit.font = [UIFont systemFontOfSize:19 weight:UIFontWeightBold];
        limit.layer.cornerRadius = badge / 2;
        limit.layer.borderWidth = 5;
        limit.layer.borderColor = UIColor.systemRedColor.CGColor;
        limit.clipsToBounds = YES;
        [pill addSubview:limit];
        UILabel *cam = [[UILabel alloc] initWithFrame:
            horizontal ? CGRectMake(pw * 0.42 + badge + 6, 14, pw - pw * 0.42 - badge - 14, ph - 28)
                       : CGRectMake(4, 134, pw - 8, 44)];
        cam.numberOfLines = 2;
        cam.textAlignment = NSTextAlignmentCenter;
        cam.textColor = UIColor.whiteColor;
        cam.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        cam.text = @"Camera\n260m";
        [pill addSubview:cam];
    } else if ([self.kind isEqualToString:@"grid"]) {
        BOOL wide = XPBool(@"gridPreviewWide", NO);
        NSInteger cols = (NSInteger)XPDouble(@"gridColumns", 0);
        NSInteger rows = (NSInteger)XPDouble(@"gridRows", 0);
        if (cols < 3) cols = 5;
        if (rows < 1) rows = 2;
        CGFloat areaW = wide ? w - 24 : MIN(w - 24, 300);
        CGFloat x0 = (w - areaW) / 2;
        CGFloat cellW = areaW / cols, cellH = (h - 20) / rows;
        double scale = [@[@0.62, @0.78, @1.0, @1.18][
            MIN(3, MAX(0, (NSInteger)XPDouble(@"gridIconSize", 2)))] doubleValue];
        NSArray *colors = @[UIColor.systemBlueColor, UIColor.systemGreenColor,
            UIColor.systemOrangeColor, UIColor.systemPurpleColor,
            UIColor.systemRedColor, UIColor.systemTealColor,
            UIColor.systemIndigoColor, UIColor.systemPinkColor];
        for (NSInteger r = 0; r < rows; r++)
            for (NSInteger c = 0; c < cols; c++) {
                CGFloat s = MIN(cellW, cellH) * 0.72 * scale;
                [self box:CGRectMake(x0 + c * cellW + (cellW - s) / 2,
                                     10 + r * cellH + (cellH - s) / 2, s, s)
                    color:colors[(NSUInteger)((r * cols + c) % (NSInteger)colors.count)]
                     text:XPBool(@"gridHideNames", NO) ? @"" : @"App" font:11];
            }
    }
}
@end

// ---------- Quét QR bằng camera ----------
@interface XPQRScanController : UIViewController <AVCaptureMetadataOutputObjectsDelegate>
@property (nonatomic, copy) void (^onCode)(NSString *text);
@property (nonatomic, strong) AVCaptureSession *session;
@property (nonatomic, strong) AVCaptureVideoPreviewLayer *preview;
@end
@implementation XPQRScanController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Quét mã QR";
    self.view.backgroundColor = UIColor.blackColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                             target:self action:@selector(cancel)];
    AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    NSError *err = nil;
    AVCaptureDeviceInput *input = device
        ? [AVCaptureDeviceInput deviceInputWithDevice:device error:&err] : nil;
    if (!input) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectInset(self.view.bounds, 24, 120)];
        l.numberOfLines = 0;
        l.textColor = UIColor.whiteColor;
        l.textAlignment = NSTextAlignmentCenter;
        l.text = @"Không mở được camera (chưa cấp quyền hoặc máy không có camera).\nHãy dùng “Chọn ảnh QR” hoặc nhập key thủ công.";
        [self.view addSubview:l];
        return;
    }
    self.session = [[AVCaptureSession alloc] init];
    [self.session addInput:input];
    AVCaptureMetadataOutput *out = [[AVCaptureMetadataOutput alloc] init];
    [self.session addOutput:out];
    [out setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
    if ([out.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode])
        out.metadataObjectTypes = @[AVMetadataObjectTypeQRCode];
    self.preview = [AVCaptureVideoPreviewLayer layerWithSession:self.session];
    self.preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [self.view.layer addSublayer:self.preview];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.preview.frame = self.view.bounds;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.session && !self.session.isRunning)
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self.session startRunning];
        });
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.session.isRunning) [self.session stopRunning];
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)captureOutput:(AVCaptureOutput *)output
    didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)objects
              fromConnection:(AVCaptureConnection *)connection {
    for (AVMetadataObject *o in objects) {
        if ([o isKindOfClass:[AVMetadataMachineReadableCodeObject class]]) {
            NSString *text = [(AVMetadataMachineReadableCodeObject *)o stringValue];
            if (text.length) {
                void (^cb)(NSString *) = self.onCode;
                [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(text); }];
                return;
            }
        }
    }
}
@end

// ---------- Trang chi tiết dùng chung ----------
@interface XPDetailController : UITableViewController
    <UIDocumentPickerDelegate, UIImagePickerControllerDelegate,
     UINavigationControllerDelegate, UITextFieldDelegate>
@property (nonatomic, copy) NSString *pageID;
@property (nonatomic, strong) NSArray *sections;
@property (nonatomic, strong) SFSpeechRecognizer *recognizer;
@property (nonatomic, strong) AVAudioEngine *engine;
@property (nonatomic, strong) SFSpeechAudioBufferRecognitionRequest *request;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) AVSpeechSynthesizer *synthesizer;
@property (nonatomic, copy) NSString *docDataKey;
@property (nonatomic, copy) NSString *docNameKey;
@property (nonatomic, copy) NSString *networkStatus;
+ (instancetype)page:(NSString *)pageID title:(NSString *)title;
- (void)rebuild;
- (void)showText:(NSString *)title body:(NSString *)body;
@end

@interface XPDetailController ()
- (void)performAction:(NSString *)action row:(NSDictionary *)row;
- (void)listenForCommand;
- (void)handleCommand:(NSString *)text;
- (void)stopAudio;
- (void)pickAudioForRow:(NSDictionary *)row;
- (void)playAudioRow:(NSDictionary *)row greeting:(BOOL)greeting;
- (void)checkNetwork;
- (void)applyLicenseText:(NSString *)raw;
- (void)showBuyQR:(NSString *)amount note:(NSString *)note title:(NSString *)title;
@end
@implementation XPDetailController
+ (instancetype)page:(NSString *)pageID title:(NSString *)title {
    XPDetailController *c = [[self alloc] init];
    c.pageID = pageID;
    c.title = title;
    return c;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self rebuild];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuild];
}
- (void)rebuild {
    self.sections = [self buildSections];
    [self.tableView reloadData];
}
- (void)showText:(NSString *)title body:(NSString *)body {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
        message:body preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK"
        style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (NSArray *)audioSections:(NSString *)dataKey nameKey:(NSString *)nameKey
                     title:(NSString *)title {
    NSString *name = XPString(nameKey, @"");
    BOOL has = XPData(dataKey).length > 0;
    NSDictionary *extra = @{@"dataKey": dataKey, @"nameKey": nameKey};
    return @[XPSec(title,
        @"Định dạng hỗ trợ: mp3, m4a, aac, wav, flac, amr, ogg, mp4, mov. Tối đa 20MB, nên dưới 30 giây.",
        @[XPInfo(has ? (name.length ? name : @"Đã chọn tệp âm thanh")
                     : @"Chưa chọn tệp âm thanh",
                 has ? @"Phát trên xe khi sự kiện xảy ra" : @"Chạm “Chọn tệp” để thêm"),
          XPBtnX(@"Chọn tệp âm thanh", @"pickAudio", @"", extra),
          XPBtnX(@"Nghe thử / Dừng", @"playAudio", @"", extra),
          XPBtnX(@"Xóa tệp đã chọn", @"clearAudio", @"", extra)])];
}

- (NSArray *)buildSections {
    NSString *p = self.pageID;
    if ([p isEqualToString:@"voice"]) {
        NSMutableArray *rows = [NSMutableArray arrayWithObject:
            XPToggleR(@"Ra lệnh giọng nói", @"voiceEnabled", NO,
                      @"Đang thử nghiệm, mặc định tắt")];
        NSMutableArray *secs = [NSMutableArray arrayWithObject:XPSec(@"Giọng nói",
            @"Cần cấp quyền micro và nhận dạng giọng nói. Chỉ nói lệnh khi xe dừng hoặc để hành khách thao tác.",
            rows)];
        if (XPBool(@"voiceEnabled", NO)) {
            [secs addObject:XPSec(@"Tính năng", nil, @[
                XPToggle(@"Hey Siri", @"voiceHeySiri", YES, @"Đánh thức bằng câu “Hey Siri”"),
                XPToggle(@"Nút vô lăng", @"voiceSteering", YES, @"Giữ nút giọng nói trên vô lăng để ra lệnh"),
                XPToggle(@"Trợ lý AI", @"voiceAI", NO, @"Hỏi đáp bằng trợ lý AI"),
                XPToggle(@"Giọng đọc", @"voiceReading", YES, @"Đọc to phản hồi và thông báo")])];
            [secs addObject:XPSec(@"Thử ngay", nil, @[
                XPBtn(@"Nghe lệnh", @"listen", @"Nói: mở nhạc / mở bản đồ / mở YouTube")])];
        }
        return secs;
    }
    if ([p isEqualToString:@"split"]) {
        NSArray *apps = @[@"Bản đồ", @"YouTube", @"Spotify", @"Zing MP3",
            @"Vietmap Live", @"GOFA", @"WYN", @"Navitel", @"AI Maps",
            @"TikTok", @"Zalo", @"Điện thoại", @"Nhạc"];
        NSMutableArray *fav2 = [NSMutableArray array];
        NSMutableArray *fav3 = [NSMutableArray array];
        for (NSString *a in apps) for (NSString *b in apps)
            if (![a isEqualToString:b])
                [fav2 addObject:[NSString stringWithFormat:@"%@ + %@", a, b]];
        for (NSString *a in @[@"Bản đồ", @"YouTube", @"Nhạc", @"Spotify", @"Vietmap Live"])
            for (NSString *b in @[@"YouTube", @"Nhạc", @"Spotify", @"Zalo"])
                for (NSString *c in @[@"Nhạc", @"Zalo", @"Điện thoại", @"TikTok"])
                    if (![a isEqualToString:b] && ![b isEqualToString:c] &&
                        ![a isEqualToString:c])
                        [fav3 addObject:[NSString stringWithFormat:@"%@ + %@ + %@", a, b, c]];
        return @[
            XPSecPreview(@"split", @[
                XPToggle(@"Chia đôi màn hình", @"splitEnabled", NO, @"Hai/ ba ứng dụng cùng hiện trên màn xe")]),
            XPSec(@"Bộ ứng dụng yêu thích", nil, @[
                XPPicker(@"Chọn bộ 2 ô", @"splitFavorite2", @"Bản đồ + YouTube",
                         fav2, fav2, @""),
                XPPicker(@"Chọn bộ 3 ô", @"splitFavorite3", @"Bản đồ + YouTube + Nhạc",
                         fav3, fav3, @""),
                XPToggle(@"Nhớ độ lớn và chỗ", @"splitRemember", YES,
                         @"Giữ tỉ lệ và vị trí các ô cho lần sau")]),
            XPSec(@"Mở bảng bố cục", nil, @[
                XPToggle(@"Chạm 2 lần bong bóng", @"splitOpenDoubleTap", YES, @""),
                XPToggle(@"Giữ nút chia", @"splitOpenHold", YES, @""),
                XPToggle(@"Thêm nút nổi", @"splitFloatingButton", NO,
                         @"Nút nổi trên màn xe để mở nhanh bảng bố cục")]),
            XPSec(@"Cách dùng", nil, @[
                XPInfo(@"Chạm nút chia", @"Trên màn xe, chạm nút chia màn hình"),
                XPInfo(@"Chọn app cho mỗi ô", @"Chạm vào ô rồi chọn ứng dụng muốn hiện"),
                XPInfo(@"Kéo thanh giữa", @"Kéo thanh ngăn cách để đổi độ lớn hai ô"),
                XPInfo(@"Chạm 2 lần để đổi chỗ", @"Chạm hai lần vào một ô để hoán đổi vị trí"),
                XPInfo(@"Kéo mép để toàn màn", @"Kéo thanh ngăn cách sát mép để một ô chiếm toàn màn"),
                XPInfo(@"Chia 3 ô", @"Chọn bộ 3 ô yêu thích hoặc thêm ô trong bảng bố cục")])];
    }
    if ([p isEqualToString:@"bubble"]) {
        return @[
            XPSecPreview(@"bubble", @[
                XPToggle(@"Hiện bong bóng tốc độ", @"speedBubbleEnabled", NO,
                         @"Tốc độ, giới hạn và camera phía trước")]),
            XPSec(@"Nguồn tốc độ",
                @"Mở ứng dụng nguồn một lần sau khi cài/cập nhật để XePro nhận được dữ liệu tốc độ và cảnh báo.",
                @[XPPicker(@"Lấy tốc độ từ", @"speedSource", @"GPS",
                    @[@"GPS", @"Vietmap Live", @"GOFA", @"WYN", @"Navitel",
                      @"VML V2", @"AI Maps"],
                    @[@"GPS", @"Vietmap Live", @"GOFA", @"WYN", @"Navitel",
                      @"VML V2", @"AI Maps"], @"")]),
            XPSec(@"Cảnh báo quá tốc độ", nil, @[
                XPSlider(@"Ngưỡng cảnh báo", @"overspeedThreshold", 0, 0, 20,
                         @"%@ km/h", 1),
                XPPicker(@"Kiểu cảnh báo", @"overspeedStyle", @0,
                    @[@"Đổi màu", @"Đổi màu và nhấp nháy"], @[@0, @1], @""),
                XPBtn(@"Chạy thử 30 giây", @"bubbleTest",
                      @"Hiện bong bóng mẫu trên màn xe trong 30 giây")]),
            XPSec(@"Hình dáng", nil, @[
                XPSeg(@"Kiểu viên thuốc", @"bubbleShape", @0,
                      @[@"Dọc", @"Ngang"], @[@0, @1]),
                XPSlider(@"Kích thước", @"bubbleSizePercent", 100, 50, 150,
                         @"%@%%", 1),
                XPPicker(@"Màu nền", @"bubbleColorHex", @"101820",
                    @[@"Than chì", @"Đen", @"Xanh dương", @"Đỏ"],
                    @[@"3A3A3C", @"000000", @"0A84FF", @"FF3B30"],
                    @"Hoặc nhập mã màu tự chọn ở mục Nâng cao")]),
            XPSec(@"Vị trí", nil, @[
                XPSlider(@"Ngang (X)", @"bubbleCenterX", 0.5, 0, 1, @"%@%%", 100),
                XPSlider(@"Dọc (Y)", @"bubbleCenterY", 0.5, 0, 1, @"%@%%", 100),
                XPBtn(@"Đưa về giữa màn hình", @"bubbleCenterReset", @"")]),
            XPSec(@"Hiện thêm", nil, @[
                XPToggle(@"Biển cảnh báo", @"bubbleShowWarningSign", YES,
                         @"Biển giới hạn tốc độ"),
                XPToggle(@"Hướng rẽ và khoảng cách", @"bubbleShowTurn", YES,
                         @"Camera và khoảng cách phía trước")]),
            XPSec(@"", nil, @[
                XPNav(@"Nâng cao", @"bubbleAdvanced",
                      @"Trong suốt, độ đậm, màu tự chọn, chạy ngầm")])];
    }
    if ([p isEqualToString:@"bubbleAdvanced"]) {
        return @[XPSec(@"Nâng cao", nil, @[
            XPToggle(@"Nền trong suốt", @"bubbleTransparent", NO, @""),
            XPSlider(@"Độ đậm", @"bubbleOpacity", 1, 0.1, 1, @"%@%%", 100),
            XPEdit(@"Màu tự chọn (mã hex)", @"bubbleColorHex", @"101820",
                   @"Ví dụ: 0A84FF", @"6 ký tự hex, không cần dấu #"),
            XPToggle(@"Tự chạy ngầm khi nối xe", @"bubbleAutoRun", YES, @""),
            XPToggle(@"Tự đóng khi ngắt xe", @"bubbleAutoClose", YES, @"")])];
    }
    if ([p isEqualToString:@"language"]) {
        return @[XPSec(@"Ngôn ngữ", @"Thay đổi áp dụng cho app điều khiển và màn hình xe; có thể cần kết nối lại CarPlay.", @[
            XPRadio(@"Tự động", @"language", @"auto", @"Theo ngôn ngữ của iPhone"),
            XPRadio(@"Tiếng Việt", @"language", @"vi", @""),
            XPRadio(@"English", @"language", @"en", @"")])];
    }
    if ([p isEqualToString:@"grid"]) {
        return @[
            XPSecPreview(@"grid", @[
                XPSeg(@"Kiểu màn hình xem trước", @"gridPreviewWide", @0,
                      @[@"Màn thường", @"Màn dài"], @[@0, @1])]),
            XPSec(@"Lưới ứng dụng trên xe", nil, @[
                XPToggleR(@"Ẩn tên ứng dụng", @"gridHideNames", NO,
                          @"Chỉ hiện biểu tượng"),
                XPSeg(@"Cỡ biểu tượng", @"gridIconSize", @2,
                      @[@"Rất nhỏ", @"Nhỏ", @"Mặc định", @"Lớn"],
                      @[@0, @1, @2, @3]),
                XPSeg(@"Số cột", @"gridColumns", @0,
                      @[@"Mặc định", @"5", @"6", @"7", @"8"],
                      @[@0, @5, @6, @7, @8]),
                XPSeg(@"Số hàng", @"gridRows", @0,
                      @[@"Mặc định", @"2", @"3", @"4", @"5"],
                      @[@0, @2, @3, @4, @5])]),
            XPSec(@"", @"Màn xe có thể trống vài giây khi áp dụng. Chỉ thực hiện khi xe đã dừng hẳn.", @[
                XPBtn(@"Áp dụng ngay trên xe", @"gridApply",
                      @"Làm mới lưới ứng dụng trên màn xe")])];
    }
    if ([p isEqualToString:@"greeting"]) {
        NSString *name = XPString(@"greetAudioName", @"");
        BOOL has = XPData(@"greetAudioData").length > 0;
        NSDictionary *extra = @{@"dataKey": @"greetAudioData",
                                @"nameKey": @"greetAudioName"};
        return @[
            XPSec(@"Màn chào", nil, @[
                XPToggle(@"Hiện màn chào", @"greetScreenEnabled", NO,
                         @"Khi kết nối CarPlay"),
                XPToggle(@"Hiện lời chào cá nhân", @"greetPersonal", YES, @""),
                XPEdit(@"Tên của bạn", @"greetName", @"", @"Ví dụ: Anh Nam", @""),
                XPEdit(@"Lời chào trên màn hình", @"greetScreenText",
                       @"Chúc bạn một hành trình thật tuyệt vời!",
                       @"Nhập lời chào", @"")]),
            XPSec(@"Âm thanh lời chào",
                @"Tệp âm thanh/video tối đa 20MB, nên dưới 30 giây.",
                @[XPToggle(@"Âm khởi động", @"greetStartupSound", YES, @""),
                  XPToggle(@"Phát lời chào", @"greetSpeak", NO,
                           @"Đọc lời chào bằng giọng nói"),
                  XPPicker(@"Nguồn lời chào", @"greetVoiceSource",
                      @"Giọng Việt của iPhone",
                      @[@"Giọng Việt của iPhone", @"Tệp âm thanh tự chọn"],
                      @[@"Giọng Việt của iPhone", @"Tệp âm thanh tự chọn"], @""),
                  XPPicker(@"Phong cách giọng", @"greetVoiceStyle", @"Ấm áp",
                      @[@"Ấm áp", @"Nhẹ nhàng", @"Vui vẻ", @"Trang trọng"],
                      @[@"Ấm áp", @"Nhẹ nhàng", @"Vui vẻ", @"Trang trọng"], @""),
                  XPInfo(has ? (name.length ? name : @"Đã chọn tệp âm thanh")
                             : @"Đang dùng âm thanh mặc định", @""),
                  XPBtnX(@"Chọn file âm thanh", @"pickAudio", @"", extra),
                  XPBtnX(@"Dùng âm thanh mặc định", @"clearAudio", @"", extra),
                  XPSlider(@"Âm lượng", @"greetingVolume", 1, 0, 1, @"%@%%", 100),
                  XPBtnX(@"Nghe thử / Dừng", @"playGreeting", @"", extra)])];
    }
    if ([p isEqualToString:@"lenXe"])
        return [self audioSections:@"lenXeAudioData" nameKey:@"lenXeAudioName"
                             title:@"Âm thanh Lên Xe"];
    if ([p isEqualToString:@"xuongXe"])
        return [self audioSections:@"xuongXeAudioData" nameKey:@"xuongXeAudioName"
                             title:@"Âm thanh Xuống Xe"];
    if ([p isEqualToString:@"network"]) {
        return @[
            XPSec(@"Trạng thái", nil, @[
                XPInfo(self.networkStatus ?: @"Chưa kiểm tra kết nối",
                       @"Chạm “Kiểm tra kết nối” để thử tải trang")]),
            XPSec(@"Quyền mạng",
                @"Nếu XePro bị chặn mạng, hãy cho phép “WLAN & Dữ liệu di động” trong Cài đặt của iPhone. Máy bản CH/A có thể bị giới hạn WLAN theo quy định khu vực.",
                @[XPBtn(@"Cho phép WLAN & Di động", @"networkAllow",
                        @"Mở trang Cài đặt của XePro"),
                  XPBtn(@"Kiểm tra kết nối", @"networkCheck",
                        @"Thử kết nối tới youtube.com")])];
    }
    if ([p isEqualToString:@"license"]) {
        [XPLicense ensureDeviceCodeWithSeed:[UIDevice currentDevice].identifierForVendor.UUIDString];
        NSString *device = XPLicense.deviceCode;
        return @[
            XPSec(@"Bản quyền", nil, @[
                XPInfo(XPLicenseText(),
                       XPLicenseState() == 2 ? @"Cảm ơn bạn đã ủng hộ XePro"
                       : @"Dùng thử miễn phí 7 ngày, hoặc kích hoạt bằng key"),
                XPBtn(@"Dùng thử miễn phí 7 ngày", @"licenseTrial",
                      XPDouble(@"trialStart", 0) > 0 ? @"Đã bắt đầu dùng thử"
                                                     : @"Bắt đầu ngay, không cần key")]),
            XPSec(@"Kích hoạt bằng key", nil, @[
                XPEdit(@"Key bản quyền", @"licenseKey", @"",
                       @"XEP-XXXX-XXXX-... (dán nguyên key)", @""),
                XPBtn(@"Kích hoạt", @"licenseActivate", @""),
                XPBtn(@"Quét mã QR", @"licenseScan", @"Quét QR chứa key bằng camera"),
                XPBtn(@"Chọn ảnh QR", @"licensePickImage", @"Đọc key từ ảnh chụp màn hình")]),
            XPSec(@"Mua bản quyền", nil, @[
                XPBtn(@"1 năm — 100.000đ", @"buy1", @"Chạm để hiện mã QR thanh toán"),
                XPBtn(@"Vĩnh viễn — 300.000đ", @"buyForever", @"Chạm để hiện mã QR thanh toán"),
                XPBtn(@"Liên hệ mua", @"licenseContact",
                      @"Gửi mã thiết bị cho người bán để nhận key")]),
            XPSec(@"Công cụ hỗ trợ", nil, @[
                XPBtn(@"Mã thiết bị", @"deviceCode",
                      device.length ? device : @"Không đọc được mã thiết bị"),
                XPBtn(@"Nhập giấy phép thủ công", @"licenseManual",
                      @"Dán key nhận được từ người bán")])];
    }
    if ([p isEqualToString:@"wallpaper"]) {
        return @[XPSec(@"Hình nền CarPlay",
            @"Chọn ảnh nền chi tiết trong Cài đặt → XePro. Tại đây bật/tắt, chọn màu và độ mờ.",
            @[XPToggle(@"Hiện hình nền", @"wallpaperEnabled", NO, @""),
              XPPicker(@"Kiểu hình nền", @"wallpaperStyle", @0,
                  @[@"Màu", @"Ảnh"], @[@0, @1], @""),
              XPEdit(@"Màu nền (mã hex)", @"wallpaperColorHex", @"0A84FF",
                     @"Ví dụ: 0A84FF", @""),
              XPSlider(@"Độ mờ", @"wallpaperOpacity", 0.35, 0, 1, @"%@%%", 100)])];
    }
    return @[XPSec(@"", nil, @[XPInfo(@"Chưa có nội dung", @"")])];
}

// ---------- Bảng ----------
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return (NSInteger)self.sections.count;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)[self.sections[(NSUInteger)s][@"rows"] count];
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    NSString *h = self.sections[(NSUInteger)s][@"header"];
    return h.length ? h : nil;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    NSString *f = self.sections[(NSUInteger)s][@"footer"];
    return f.length ? f : nil;
}
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s {
    NSString *kind = self.sections[(NSUInteger)s][@"preview"];
    if (!kind) return nil;
    XPPreviewView *v = [[XPPreviewView alloc] initWithFrame:
        CGRectMake(0, 0, t.bounds.size.width, [self tableView:t heightForHeaderInSection:s])];
    v.kind = kind;
    return v;
}
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s {
    NSString *kind = self.sections[(NSUInteger)s][@"preview"];
    if ([kind isEqualToString:@"split"]) return 150;
    if ([kind isEqualToString:@"bubble"])
        return XPDouble(@"bubbleShape", 0) == 1 ? 130 : 215;
    if ([kind isEqualToString:@"grid"]) return 170;
    return UITableViewAutomaticDimension;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *row = self.sections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    NSString *type = row[@"type"];
    if ([type isEqualToString:@"slider"] || [type isEqualToString:@"segmented"])
        return 82;
    if ([type isEqualToString:@"edit"]) return 82;
    return UITableViewAutomaticDimension;
}
- (NSString *)pickerLabelForRow:(NSDictionary *)row {
    id current = XPGetPref(row[@"key"]) ?: row[@"def"];
    NSArray *values = row[@"values"], *labels = row[@"labels"];
    for (NSUInteger i = 0; i < values.count; i++)
        if ([values[i] isEqual:current] ||
            ([values[i] respondsToSelector:@selector(stringValue)] &&
             [[values[i] stringValue] isEqualToString:[current description]]))
            return labels[i];
    return [current description] ?: @"";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *row = self.sections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    NSString *type = row[@"type"];
    UITableViewCell *c = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.text = row[@"title"];
    c.textLabel.numberOfLines = 0;
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.text = row[@"sub"];
    CGFloat w = t.bounds.size.width > 0 ? t.bounds.size.width : 375;
    if ([type isEqualToString:@"slider"] || [type isEqualToString:@"segmented"] ||
        [type isEqualToString:@"edit"]) {
        // Không dùng textLabel của cell (UIKit căn giữa toàn chiều cao, đè lên
        // điều khiển bên dưới). Tự vẽ tiêu đề ở trên, điều khiển ở dưới.
        c.textLabel.text = nil;
        c.detailTextLabel.text = nil;
        UILabel *title = [[UILabel alloc]
            initWithFrame:CGRectMake(20, 8, w - 160, 24)];
        title.text = row[@"title"];
        title.font = [UIFont systemFontOfSize:17];
        title.adjustsFontSizeToFitWidth = YES;
        title.minimumScaleFactor = 0.8;
        title.lineBreakMode = NSLineBreakByTruncatingTail;
        [c.contentView addSubview:title];
    }
    if ([type isEqualToString:@"toggle"]) {
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = XPBool(row[@"key"], [row[@"def"] boolValue]);
        XPAttachRow(sw, row);
        [sw addTarget:self action:@selector(toggleChanged:)
            forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"picker"]) {
        NSString *label = [self pickerLabelForRow:row];
        c.detailTextLabel.text = [row[@"sub"] length]
            ? [NSString stringWithFormat:@"%@\n%@", label, row[@"sub"]] : label;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([type isEqualToString:@"nav"] || [type isEqualToString:@"button"]) {
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        if ([type isEqualToString:@"button"])
            c.textLabel.textColor = self.view.tintColor;
    } else if ([type isEqualToString:@"radio"]) {
        BOOL on = [XPString(row[@"key"], @"auto") isEqualToString:row[@"value"]];
        c.accessoryType = on ? UITableViewCellAccessoryCheckmark
                             : UITableViewCellAccessoryNone;
    } else if ([type isEqualToString:@"info"]) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"slider"]) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        double value = XPDouble(row[@"key"], [row[@"def"] doubleValue]);
        UILabel *val = [[UILabel alloc] initWithFrame:CGRectMake(w - 110, 8, 74, 22)];
        val.textAlignment = NSTextAlignmentRight;
        val.textColor = UIColor.secondaryLabelColor;
        val.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
        val.tag = 77;
        val.text = [NSString stringWithFormat:row[@"fmt"],
            [NSString stringWithFormat:@"%.0f", value * [row[@"mult"] doubleValue]]];
        [c.contentView addSubview:val];
        UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(20, 40, w - 72, 32)];
        sl.minimumValue = (float)[row[@"min"] doubleValue];
        sl.maximumValue = (float)[row[@"max"] doubleValue];
        sl.value = (float)value;
        XPAttachRow(sl, row);
        [sl addTarget:self action:@selector(sliderChanged:)
            forControlEvents:UIControlEventValueChanged];
        [c.contentView addSubview:sl];
        c.detailTextLabel.text = nil;
    } else if ([type isEqualToString:@"segmented"]) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UISegmentedControl *seg = [[UISegmentedControl alloc]
            initWithItems:row[@"labels"]];
        seg.frame = CGRectMake(20, 40, w - 72, 32);
        [seg setTitleTextAttributes:@{NSFontAttributeName:
            [UIFont systemFontOfSize:13]} forState:UIControlStateNormal];
        id current = XPGetPref(row[@"key"]) ?: row[@"def"];
        seg.selectedSegmentIndex = 0;
        NSArray *values = row[@"values"];
        for (NSUInteger i = 0; i < values.count; i++)
            if ([[values[i] stringValue] isEqualToString:[current description]])
                seg.selectedSegmentIndex = (NSInteger)i;
        XPAttachRow(seg, row);
        [seg addTarget:self action:@selector(segmentedChanged:)
            forControlEvents:UIControlEventValueChanged];
        [c.contentView addSubview:seg];
        c.detailTextLabel.text = nil;
    } else if ([type isEqualToString:@"edit"]) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UITextField *tf = [[UITextField alloc]
            initWithFrame:CGRectMake(20, 40, w - 72, 32)];
        tf.text = XPString(row[@"key"], row[@"def"]);
        tf.placeholder = row[@"placeholder"];
        tf.borderStyle = UITextBorderStyleRoundedRect;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.returnKeyType = UIReturnKeyDone;
        tf.delegate = self;
        XPAttachRow(tf, row);
        [tf addTarget:self action:@selector(editEnded:)
            forControlEvents:UIControlEventEditingDidEnd];
        [c.contentView addSubview:tf];
        c.detailTextLabel.text = nil;
    }
    return c;
}
- (void)toggleChanged:(UISwitch *)sw {
    NSDictionary *row = XPAttachedRow(sw);
    XPSetPref(row[@"key"], @(sw.isOn));
    if ([row[@"reload"] boolValue]) [self rebuild];
}
- (void)sliderChanged:(UISlider *)sl {
    NSDictionary *row = XPAttachedRow(sl);
    double value = sl.value;
    // Ngưỡng quá tốc độ và cỡ bong bóng lưu số nguyên cho dễ đọc.
    if ([row[@"key"] isEqualToString:@"overspeedThreshold"] ||
        [row[@"key"] isEqualToString:@"bubbleSizePercent"])
        value = llround(value);
    XPSetPref(row[@"key"], @(value));
    if ([row[@"key"] isEqualToString:@"bubbleSizePercent"])
        XPSetPref(@"bubbleSize", @(84.0 * value / 100.0));
    UILabel *val = (UILabel *)[sl.superview viewWithTag:77];
    val.text = [NSString stringWithFormat:row[@"fmt"],
        [NSString stringWithFormat:@"%.0f", value * [row[@"mult"] doubleValue]]];
}
- (void)segmentedChanged:(UISegmentedControl *)seg {
    NSDictionary *row = XPAttachedRow(seg);
    if (seg.selectedSegmentIndex < 0) return;
    XPSetPref(row[@"key"], row[@"values"][(NSUInteger)seg.selectedSegmentIndex]);
    if ([row[@"reload"] boolValue]) [self rebuild];
}
- (void)editEnded:(UITextField *)tf {
    NSDictionary *row = XPAttachedRow(tf);
    NSString *text = [tf.text stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([(NSString *)row[@"key"] hasSuffix:@"ColorHex"])
        text = [text stringByReplacingOccurrencesOfString:@"#" withString:@""].uppercaseString;
    XPSetPref(row[@"key"], text ?: @"");
    if ([self.pageID isEqualToString:@"bubbleAdvanced"]) [self rebuild];
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf {
    [tf resignFirstResponder];
    return YES;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    [self.view endEditing:YES];
    NSDictionary *row = self.sections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    NSString *type = row[@"type"];
    if ([type isEqualToString:@"nav"]) {
        [self.navigationController pushViewController:
            [XPDetailController page:row[@"page"] title:row[@"title"]] animated:YES];
    } else if ([type isEqualToString:@"radio"]) {
        XPSetPref(row[@"key"], row[@"value"]);
        [self rebuild];
    } else if ([type isEqualToString:@"picker"]) {
        [self showPicker:row source:[t cellForRowAtIndexPath:ip]];
    } else if ([type isEqualToString:@"button"]) {
        [self performAction:row[@"action"] row:row];
    }
}
- (void)showPicker:(NSDictionary *)row source:(UIView *)source {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:row[@"title"]
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *labels = row[@"labels"], *values = row[@"values"];
    __weak typeof(self) weak = self;
    for (NSUInteger i = 0; i < labels.count; i++) {
        id value = values[i];
        [a addAction:[UIAlertAction actionWithTitle:labels[i]
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                XPSetPref(row[@"key"], value);
                [weak rebuild];
            }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Hủy"
        style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = source ?: self.view;
    a.popoverPresentationController.sourceRect = source ? source.bounds : self.view.bounds;
    [self presentViewController:a animated:YES completion:nil];
}

// ---------- Hành động của trang chi tiết ----------
- (void)performAction:(NSString *)action row:(NSDictionary *)row {
    if ([action isEqualToString:@"listen"]) {
        [self listenForCommand];
    } else if ([action isEqualToString:@"bubbleTest"]) {
        XPSetPref(@"speedBubbleEnabled", @YES);
        XPSetPref(@"bubbleTestUntil", @([NSDate date].timeIntervalSince1970 + 30));
        [self showText:@"Chạy thử bong bóng"
                  body:@"Bong bóng mẫu sẽ hiện trên màn xe trong 30 giây. Hãy cắm CarPlay (chỉ thao tác khi xe dừng)."];
        [self rebuild];
    } else if ([action isEqualToString:@"bubbleCenterReset"]) {
        XPSetPref(@"bubbleCenterX", @0.5);
        XPSetPref(@"bubbleCenterY", @0.5);
        [self rebuild];
    } else if ([action isEqualToString:@"gridApply"]) {
        XPSetPref(@"gridApplyStamp", @([NSDate date].timeIntervalSince1970));
        [self showText:@"Áp dụng lưới ứng dụng"
                  body:@"Đã gửi yêu cầu làm mới lưới trên màn xe. Màn hình có thể trống vài giây — chỉ thực hiện khi xe đã dừng hẳn."];
    } else if ([action isEqualToString:@"pickAudio"]) {
        [self pickAudioForRow:row];
    } else if ([action isEqualToString:@"playAudio"]) {
        [self playAudioRow:row greeting:NO];
    } else if ([action isEqualToString:@"playGreeting"]) {
        [self playAudioRow:row greeting:YES];
    } else if ([action isEqualToString:@"clearAudio"]) {
        [self stopAudio];
        XPSetPref(row[@"dataKey"], nil);
        XPSetPref(row[@"nameKey"], @"");
        [self rebuild];
    } else if ([action isEqualToString:@"networkAllow"]) {
        XPSetPref(@"networkAllowedStamp", @([NSDate date].timeIntervalSince1970));
        NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
        [[UIApplication sharedApplication] openURL:url options:@{}
                                 completionHandler:nil];
    } else if ([action isEqualToString:@"networkCheck"]) {
        [self checkNetwork];
    } else if ([action isEqualToString:@"licenseTrial"]) {
        if (XPDouble(@"trialStart", 0) == 0) {
            XPSetPref(@"trialStart", @([NSDate date].timeIntervalSince1970));
            [self showText:@"Dùng thử" body:@"Đã bắt đầu dùng thử miễn phí 7 ngày."];
        } else {
            [self showText:@"Dùng thử" body:XPLicenseText()];
        }
        [self rebuild];
    } else if ([action isEqualToString:@"licenseActivate"]) {
        [self applyLicenseText:XPString(@"licenseKey", @"")];
    } else if ([action isEqualToString:@"licenseManual"]) {
        UIAlertController *a = [UIAlertController
            alertControllerWithTitle:@"Nhập giấy phép thủ công"
            message:@"Dán nguyên key người bán gửi (dạng XEP-XXXX-XXXX-...)"
            preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"XEP-XXXX-XXXX-...";
            tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        }];
        __weak typeof(self) weak = self;
        [a addAction:[UIAlertAction actionWithTitle:@"Kích hoạt"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                [weak applyLicenseText:((UITextField *)a.textFields.firstObject).text ?: @""];
            }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Hủy"
            style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    } else if ([action isEqualToString:@"licenseScan"]) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo
            completionHandler:^(BOOL granted) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!granted) {
                        [self showText:@"Quét mã QR"
                                  body:@"Chưa được cấp quyền camera. Hãy dùng “Chọn ảnh QR” hoặc nhập key thủ công."];
                        return;
                    }
                    XPQRScanController *scan = [[XPQRScanController alloc] init];
                    __weak typeof(self) weak = self;
                    scan.onCode = ^(NSString *text) { [weak applyLicenseText:text]; };
                    UINavigationController *nav = [[UINavigationController alloc]
                        initWithRootViewController:scan];
                    [self presentViewController:nav animated:YES completion:nil];
                });
            }];
    } else if ([action isEqualToString:@"licensePickImage"]) {
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } else if ([action isEqualToString:@"buy1"]) {
        [self showBuyQR:@"100000" note:@"XEPRO 1NAM" title:@"Bản quyền 1 năm — 100.000đ"];
    } else if ([action isEqualToString:@"buyForever"]) {
        [self showBuyQR:@"300000" note:@"XEPRO VINHVIEN" title:@"Bản quyền vĩnh viễn — 300.000đ"];
    } else if ([action isEqualToString:@"licenseContact"] ||
               [action isEqualToString:@"deviceCode"]) {
        [XPLicense ensureDeviceCodeWithSeed:[UIDevice currentDevice].identifierForVendor.UUIDString];
        NSString *device = XPLicense.deviceCode;
        if (device.length) [UIPasteboard generalPasteboard].string = device;
        [self showText:@"Liên hệ mua bản quyền"
                  body:[NSString stringWithFormat:
                      @"Mã thiết bị (đã sao chép):\n%@\n\nGửi mã này cho người bán kèm gói muốn mua (1 năm 100.000đ / vĩnh viễn 300.000đ) để nhận key kích hoạt.", device]];
    }
}

// ----- Giọng nói -----
- (void)listenForCommand {
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                [self showText:@"Giọng nói"
                          body:@"Chưa được cấp quyền nhận dạng giọng nói/micro."];
                return;
            }
            @try {
                self.recognizer = [[SFSpeechRecognizer alloc]
                    initWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi-VN"]];
                self.engine = [[AVAudioEngine alloc] init];
                self.request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
                AVAudioInputNode *input = self.engine.inputNode;
                [input installTapOnBus:0 bufferSize:1024
                                format:[input outputFormatForBus:0]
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
                [self showText:@"Đang nghe…"
                          body:@"Nói: mở nhạc / mở bản đồ / mở YouTube"];
            } @catch (NSException *e) {
                [self showText:@"Giọng nói"
                          body:@"Không khởi động được nhận dạng giọng nói."];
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
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:url]
                                           options:@{} completionHandler:nil];
    } else if (text.length) {
        [self showText:@"Đã nghe" body:text];
    }
}

// ----- Âm thanh -----
- (void)stopAudio {
    [self.player stop];
    self.player = nil;
    [self.synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
}
- (void)pickAudioForRow:(NSDictionary *)row {
    self.docDataKey = row[@"dataKey"];
    self.docNameKey = row[@"nameKey"];
    NSMutableArray<UTType *> *types = [NSMutableArray arrayWithObjects:
        UTTypeAudio, UTTypeMovie, nil];
    for (NSString *uti in @[@"public.mp3", @"com.apple.m4a-audio",
             @"public.aac-audio", @"com.microsoft.waveform-audio",
             @"org.xiph.flac", @"org.3gpp.adaptive-multi-rate-audio",
             @"org.xiph.ogg-audio", @"com.apple.quicktime-movie",
             @"public.mpeg-4"]) {
        UTType *type = [UTType typeWithIdentifier:uti];
        if (type) [types addObject:type];
    }
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url || !self.docDataKey) return;
    NSArray *allowed = @[@"mp3", @"m4a", @"aac", @"wav", @"flac", @"amr",
                         @"ogg", @"mp4", @"mov"];
    NSString *ext = url.pathExtension.lowercaseString;
    BOOL greeting = [self.docDataKey isEqualToString:@"greetAudioData"];
    if (!greeting && ext.length && ![allowed containsObject:ext]) {
        [self showText:@"Định dạng chưa hỗ trợ"
                  body:@"Hãy chọn tệp mp3, m4a, aac, wav, flac, amr, ogg, mp4 hoặc mov."];
        return;
    }
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *err = nil;
    NSData *data = [NSData dataWithContentsOfURL:url
                                         options:NSDataReadingMappedIfSafe
                                           error:&err];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!data.length) {
        [self showText:@"Không đọc được tệp" body:err.localizedDescription ?: @""];
        return;
    }
    if (data.length > 20 * 1024 * 1024) {
        [self showText:@"Tệp quá lớn" body:@"Tệp âm thanh tối đa 20MB."];
        return;
    }
    XPSetPref(self.docDataKey, data);
    XPSetPref(self.docNameKey, url.lastPathComponent ?: @"");
    AVAudioPlayer *probe = [[AVAudioPlayer alloc] initWithData:data error:nil];
    if (probe && probe.duration > 30)
        [self showText:@"Đã lưu tệp"
                  body:@"Lưu ý: tệp dài hơn 30 giây, nên cắt ngắn để phát gọn trên xe."];
    [self rebuild];
}
- (void)playAudioRow:(NSDictionary *)row greeting:(BOOL)greeting {
    if (self.player.isPlaying || self.synthesizer.isSpeaking) {
        [self stopAudio];
        return;
    }
    NSData *data = XPData(row[@"dataKey"]);
    if (data.length) {
        NSError *err = nil;
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback
                                               error:nil];
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        self.player = [[AVAudioPlayer alloc] initWithData:data error:&err];
        if (!self.player) {
            [self showText:@"Không phát được" body:err.localizedDescription ?: @""];
            return;
        }
        self.player.volume = (float)XPDouble(@"greetingVolume", 1);
        [self.player prepareToPlay];
        [self.player play];
        return;
    }
    if (greeting) {
        NSString *name = XPString(@"greetName", @"");
        NSString *text = XPString(@"greetScreenText",
            @"Chúc bạn một hành trình thật tuyệt vời!");
        if (XPBool(@"greetPersonal", YES) && name.length)
            text = [NSString stringWithFormat:@"Xin chào %@. %@", name, text];
        AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:text];
        u.voice = [AVSpeechSynthesisVoice voiceWithLanguage:@"vi-VN"];
        NSString *style = XPString(@"greetVoiceStyle", @"Ấm áp");
        u.rate = [style isEqualToString:@"Vui vẻ"] ? 0.55f
               : [style isEqualToString:@"Nhẹ nhàng"] ? 0.42f
               : [style isEqualToString:@"Trang trọng"] ? 0.45f : 0.5f;
        u.pitchMultiplier = [style isEqualToString:@"Vui vẻ"] ? 1.15f : 1.0f;
        u.volume = (float)XPDouble(@"greetingVolume", 1);
        if (!self.synthesizer) self.synthesizer = [[AVSpeechSynthesizer alloc] init];
        [self.synthesizer speakUtterance:u];
    } else {
        [self showText:@"Chưa có tệp" body:@"Hãy chọn tệp âm thanh trước khi nghe thử."];
    }
}

// ----- Mạng -----
- (void)checkNetwork {
    self.networkStatus = @"Đang kiểm tra kết nối…";
    [self rebuild];
    NSURL *url = [NSURL URLWithString:@"https://www.youtube.com/"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    req.timeoutInterval = 10;
    __weak typeof(self) weak = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
                weak.networkStatus = err
                    ? [NSString stringWithFormat:@"Không kết nối được: %@",
                       err.localizedDescription]
                    : [NSString stringWithFormat:
                       @"Kết nối tốt (youtube.com trả về %ld, nhận %lu byte)",
                       (long)code, (unsigned long)data.length];
                [weak rebuild];
            });
        }] resume];
}

// ----- Bản quyền -----
- (void)applyLicenseText:(NSString *)raw {
    [XPLicense ensureDeviceCodeWithSeed:[UIDevice currentDevice].identifierForVendor.UUIDString];
    XPLicenseInfo *info = [XPLicense activateWithKey:raw ?: @""];
    [self rebuild];
    NSString *body;
    switch (info.status) {
        case XPLicenseStatusActive:
            body = [NSString stringWithFormat:@"%@. Cảm ơn bạn!", info.statusText];
            break;
        case XPLicenseStatusGrace:
            body = @"Key này đã hết hạn nhưng còn trong 3 ngày ân hạn. Hãy liên hệ người bán để gia hạn.";
            break;
        case XPLicenseStatusExpired:
            body = @"Key này đã hết hạn. Hãy liên hệ người bán để gia hạn.";
            break;
        default:
            body = @"Key không hợp lệ (sai chữ ký hoặc key của thiết bị khác). Hãy kiểm tra lại nguyên văn key, hoặc gửi mã thiết bị cho người bán.";
            break;
    }
    [self showText:@"Bản quyền" body:body];
}
- (void)imagePickerController:(UIImagePickerController *)picker
    didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    __weak typeof(self) weak = self;
    [picker dismissViewControllerAnimated:YES completion:^{
        NSString *found = nil;
        if (image.CGImage) {
            CIImage *ci = [CIImage imageWithCGImage:image.CGImage];
            CIDetector *detector = [CIDetector detectorOfType:CIDetectorTypeQRCode
                context:nil options:@{CIDetectorAccuracy: CIDetectorAccuracyHigh}];
            for (CIFeature *f in [detector featuresInImage:ci])
                if ([f isKindOfClass:[CIQRCodeFeature class]] &&
                    [(CIQRCodeFeature *)f messageString].length) {
                    found = [(CIQRCodeFeature *)f messageString];
                    break;
                }
        }
        if (found) [weak applyLicenseText:found];
        else [weak showText:@"Chọn ảnh QR"
                       body:@"Không tìm thấy mã QR trong ảnh. Hãy chọn ảnh rõ nét chứa mã QR key."];
    }];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}
- (void)showBuyQR:(NSString *)amount note:(NSString *)note title:(NSString *)title {
    NSString *bin = XPString(@"qrBankBIN", @"");
    NSString *account = XPString(@"qrAccount", @"");
    NSString *name = XPString(@"qrName", @"");
    NSString *payload = (bin.length && account.length)
        ? [XPVietQR payloadWithBankBIN:bin account:account name:name
                               amount:amount note:note] : nil;
    if (!payload.length) {
        [self showText:title
                  body:@"Chưa cấu hình tài khoản nhận tiền. Hãy cấu hình BIN ngân hàng, số tài khoản và tên chủ tài khoản trong Cài đặt QR (Cài đặt → XePro → Mã QR nhận tiền), rồi quay lại đây để hiện mã QR thanh toán."];
        return;
    }
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [filter setValue:[payload dataUsingEncoding:NSUTF8StringEncoding]
              forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *ci = [filter outputImage];
    UIImage *qr = nil;
    if (ci) {
        CIImage *scaled = [ci imageByApplyingTransform:
            CGAffineTransformMakeScale(10, 10)];
        CGImageRef cg = [[CIContext context] createCGImage:scaled
                                                  fromRect:scaled.extent];
        if (cg) { qr = [UIImage imageWithCGImage:cg]; CGImageRelease(cg); }
    }
    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = title;
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *label = [[UILabel alloc] initWithFrame:
        CGRectMake(20, 110, vc.view.bounds.size.width - 40, 90)];
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.text = [NSString stringWithFormat:
        @"Quét mã để thanh toán %@đ\nNội dung: %@\nSau khi chuyển, gửi mã thiết bị cho người bán để nhận key.",
        amount, note];
    [vc.view addSubview:label];
    if (qr) {
        UIImageView *iv = [[UIImageView alloc] initWithImage:qr];
        CGFloat side = MIN(vc.view.bounds.size.width - 80, 320);
        iv.frame = CGRectMake((vc.view.bounds.size.width - side) / 2, 220, side, side);
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.layer.magnificationFilter = kCAFilterNearest;
        [vc.view addSubview:iv];
    }
    [self.navigationController pushViewController:vc animated:YES];
}
@end

// ---------- Bàn phím Telex ----------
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
    NSDictionary *tones = @{@"s": @"\u0301", @"f": @"\u0300", @"r": @"\u0309",
                            @"x": @"\u0303", @"j": @"\u0323"};
    NSMutableString *out = [NSMutableString string];
    for (NSString *word in [s componentsSeparatedByString:@" "]) {
        NSMutableString *w = [word mutableCopy];
        if (w.length > 2) {
            NSString *tone = tones[[w substringFromIndex:w.length - 1].lowercaseString];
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
static void XPShowText(UIViewController *from, NSString *title, NSString *body) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
        message:body preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK"
        style:UIAlertActionStyleDefault handler:nil]];
    [from presentViewController:a animated:YES completion:nil];
}
static void XPPushPage(UIViewController *from, NSString *page, NSString *title) {
    [from.navigationController pushViewController:
        [XPDetailController page:page title:title] animated:YES];
}


// ---------- Icon màu bo góc cho các dòng Trang chủ / Cài đặt ----------
static UIImage *XPIconTile(NSString *symbol, UIColor *bg) {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [symbol stringByAppendingFormat:@"|%@", bg];
    UIImage *hit = cache[key];
    if (hit) return hit;
    CGFloat side = 30;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc]
        initWithSize:CGSizeMake(side, side)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [bg setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side)
                                    cornerRadius:7] fill];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration
            configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold];
        UIImage *glyph = [UIImage systemImageNamed:symbol withConfiguration:cfg];
        if (!glyph) glyph = [UIImage systemImageNamed:@"questionmark" withConfiguration:cfg];
        glyph = [glyph imageWithTintColor:UIColor.whiteColor
                            renderingMode:UIImageRenderingModeAlwaysOriginal];
        CGSize gs = glyph.size;
        [glyph drawInRect:CGRectMake((side - gs.width) / 2,
                                     (side - gs.height) / 2, gs.width, gs.height)];
    }];
    if (img) cache[key] = img;
    return img;
}
static void XPSetTile(UITableViewCell *c, NSString *symbol, UIColor *bg) {
    c.imageView.image = XPIconTile(symbol, bg);
    c.imageView.layer.cornerRadius = 7;
    c.imageView.clipsToBounds = YES;
}
static UIColor *XPRGB(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithRed:r/255.0 green:g/255.0 blue:b/255.0 alpha:1];
}

// ---------- Tab Trang chủ ----------
@interface XPHomeController : UITableViewController
@end
@implementation XPHomeController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"XePro";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 2 : (s == 1 ? 5 : 1);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"", @"Bạn muốn làm gì?", @""][(NSUInteger)s];
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    if (ip.section == 0 && ip.row == 0) {
        c.textLabel.text = p.rawEnabled ? @"XePro đang bật" : @"XePro đang tắt";
        c.detailTextLabel.text = @"Bật để dùng trên xe";
        XPSetTile(c, @"power", XPRGB(142,142,147));
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = p.rawEnabled;
        [sw addTarget:self action:@selector(masterChanged:)
            forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 0) {
        NSInteger ls = XPLicenseState();
        c.textLabel.text = ls == 2 ? @"Đã có bản quyền"
            : ls == 1 ? @"Đang dùng thử" : @"Chưa có bản quyền";
        c.detailTextLabel.text = ls == 0
            ? @"Chạm để dùng thử hoặc nhập key" : XPLicenseText();
        XPSetTile(c, @"key.fill", XPRGB(230,126,34));
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (ip.section == 1) {
        NSArray *rows = @[
            @[@"Đưa ứng dụng lên xe", [NSString stringWithFormat:@"Đã chọn %lu ứng dụng",
                (unsigned long)p.bridgedBundleIDs.count],
              @"square.grid.2x2.fill", XPRGB(10,108,255)],
            @[@"Ra lệnh giọng nói", XPBool(@"voiceEnabled", NO)
                ? @"Đang bật · mở nhạc, bản đồ, hỏi đáp"
                : @"Đang tắt · mở nhạc, bản đồ, hỏi đáp",
              @"mic.fill", XPRGB(215,40,40)],
            @[@"Chia đôi màn hình", p.splitEnabled
                ? @"Đang bật · bộ ưa thích, nhớ vị trí, cách mở"
                : @"Bộ ưa thích, nhớ vị trí, cách mở",
              @"rectangle.split.2x1.fill", XPRGB(94,92,230)],
            @[@"Bong bóng tốc độ", XPBool(@"speedBubbleEnabled", NO)
                ? [NSString stringWithFormat:@"Đang bật · lấy dữ liệu từ %@",
                    XPString(@"speedSource", @"GPS")]
                : @"Đang tắt · tốc độ, giới hạn, camera",
              @"gauge", XPRGB(40,167,69)],
            @[@"Mã QR nhận tiền", p.qrEnabled ? @"Đang bật" : @"Đang tắt",
              @"qrcode", XPRGB(0,150,150)]];
        c.textLabel.text = rows[(NSUInteger)ip.row][0];
        c.detailTextLabel.text = rows[(NSUInteger)ip.row][1];
        XPSetTile(c, rows[(NSUInteger)ip.row][2], rows[(NSUInteger)ip.row][3]);
        if (ip.row == 4) {
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = p.qrEnabled;
            [sw addTarget:self action:@selector(qrChanged:)
                forControlEvents:UIControlEventValueChanged];
            c.accessoryView = sw;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else {
        c.textLabel.text = @"Cần giúp đỡ?";
        c.detailTextLabel.text = @"Sửa lỗi, hướng dẫn, liên hệ";
        XPSetTile(c, @"questionmark", XPRGB(120,120,128));
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}
- (void)masterChanged:(UISwitch *)sw {
    XPSetPref(@"enabled", @(sw.isOn));
    [self.tableView reloadData];
}
- (void)qrChanged:(UISwitch *)sw {
    XPSetPref(@"qrEnabled", @(sw.isOn));
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 1) {
        XPPushPage(self, @"license", @"Bản quyền");
    } else if (ip.section == 1 && ip.row == 0) {
        self.tabBarController.selectedIndex = 1;
    } else if (ip.section == 1 && ip.row == 1) {
        XPPushPage(self, @"voice", @"Ra lệnh giọng nói");
    } else if (ip.section == 1 && ip.row == 2) {
        XPPushPage(self, @"split", @"Chia đôi màn hình");
    } else if (ip.section == 1 && ip.row == 3) {
        XPPushPage(self, @"bubble", @"Bong bóng tốc độ");
    } else if (ip.section == 2) {
        XPShowText(self, @"Hướng dẫn",
            @"1. Bật XePro ở Trang chủ.\n2. Tab Ứng dụng: chọn app đưa lên xe (mở Cài đặt → XePro để chọn đầy đủ kèm logo).\n3. Respring rồi cắm CarPlay.\n4. Chia màn, bong bóng, lời chào, bản quyền chỉnh ngay trong app này.\nChỉ thao tác khi xe dừng hoặc để hành khách làm.");
    }
}
@end

// ---------- Tab Ứng dụng ----------

// ---------- Tên + logo app thật (giữ hoa/thường bundle ID) ----------
static id XPCallObj(id target, NSString *selName) {
    @try {
        SEL sel = NSSelectorFromString(selName);
        if (target && [target respondsToSelector:sel])
            return ((id (*)(id, SEL))objc_msgSend)(target, sel);
    } @catch (NSException *e) {}
    return nil;
}
static id XPProxyForBundleID(NSString *bundleID) {
    @try {
        Class ws = NSClassFromString(@"LSApplicationWorkspace");
        if (!ws) {
            dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
            ws = NSClassFromString(@"LSApplicationWorkspace");
        }
        id workspace = XPCallObj(ws, @"defaultWorkspace");
        SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if ([workspace respondsToSelector:sel])
            return ((id (*)(id, SEL, NSString *))objc_msgSend)(workspace, sel, bundleID);
    } @catch (NSException *e) {}
    return nil;
}
static NSString *XPProperBundleID(NSString *bundleID) {
    // Prefs lưu chữ thường; khôi phục hoa/thường gốc để lấy logo đúng.
    NSDictionary *proper = @{
        @"ph.telegra.telegraph": @"ph.telegra.Telegraph",
        @"com.google.ios.youtube": @"com.google.ios.youtube",
        @"vn.vietmap.live": @"vn.vietmap.live",
        @"com.zhiliaoapp.musically": @"com.zhiliaoapp.musically",
    };
    id proxy = XPProxyForBundleID(bundleID);
    NSString *real = XPCallObj(proxy, @"bundleIdentifier");
    if ([real isKindOfClass:[NSString class]] && real.length) return real;
    return proper[bundleID.lowercaseString] ?: bundleID;
}
static NSString *XPAppDisplayName(NSString *bundleID) {
    NSDictionary *known = @{
        @"com.google.ios.youtube": @"YouTube",
        @"ph.telegra.telegraph": @"Telegram",
        @"vn.vietmap.live": @"VIETMAP LIVE",
        @"com.zhiliaoapp.musically": @"TikTok",
    };
    id proxy = XPProxyForBundleID(bundleID);
    for (NSString *g in @[@"localizedName", @"shortName", @"itemName", @"bundleName"]) {
        NSString *n = XPCallObj(proxy, g);
        if ([n isKindOfClass:[NSString class]] && n.length) return n;
    }
    return known[bundleID.lowercaseString] ?: bundleID;
}
static UIImage *XPPlaceholderIcon(NSString *name) {
    CGFloat size = 40, scale = UIScreen.mainScreen.scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    [[UIColor colorWithWhite:0.85 alpha:1] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,size,size) cornerRadius:9] fill];
    NSString *letter = name.length ? [name substringToIndex:1].uppercaseString : @"?";
    NSDictionary *attrs = @{NSFontAttributeName:[UIFont boldSystemFontOfSize:18],
                            NSForegroundColorAttributeName:UIColor.darkGrayColor};
    CGSize ts = [letter sizeWithAttributes:attrs];
    [letter drawAtPoint:CGPointMake((size-ts.width)/2,(size-ts.height)/2) withAttributes:attrs];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}
static UIImage *XPAppIcon(NSString *bundleID, NSString *name) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [[NSCache alloc] init]; });
    NSString *proper = XPProperBundleID(bundleID);
    UIImage *cached = [cache objectForKey:proper];
    if (cached) return cached;
    UIImage *best = nil;
    @try {
        SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
        if ([UIImage respondsToSelector:sel]) {
            for (NSInteger f = 0; f <= 12; f++) {
                UIImage *img = ((UIImage * (*)(id, SEL, NSString *, NSInteger, CGFloat))objc_msgSend)(
                    [UIImage class], sel, proper, f, UIScreen.mainScreen.scale);
                if ([img isKindOfClass:[UIImage class]] && img.size.width >= 20) {
                    if (!best || img.size.width > best.size.width) best = img;
                    if (best.size.width >= 60) break;
                }
            }
        }
    } @catch (NSException *e) {}
    if (!best) { // dự phòng: icon từ proxy / file trong .app
        @try {
            id proxy = XPProxyForBundleID(bundleID);
            for (NSString *s in @[@"iconDataForVariant:", @"_iconDataForVariant:"]) {
                SEL sel = NSSelectorFromString(s);
                if (![proxy respondsToSelector:sel]) continue;
                for (NSInteger v = 0; v <= 4 && !best; v++) {
                    id data = ((id (*)(id, SEL, NSInteger))objc_msgSend)(proxy, sel, v);
                    if ([data isKindOfClass:[NSData class]] && [(NSData *)data length])
                        best = [UIImage imageWithData:data];
                }
                if (best) break;
            }
            if (!best) {
                NSURL *url = XPCallObj(proxy, @"bundleURL");
                NSString *path = [url isKindOfClass:[NSURL class]] ? url.path : nil;
                for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:NULL] ?: @[]) {
                    NSString *lf = f.lowercaseString;
                    if (([lf hasPrefix:@"appicon"] || [lf hasPrefix:@"icon"]) && [lf hasSuffix:@".png"]) {
                        UIImage *img = [UIImage imageWithContentsOfFile:[path stringByAppendingPathComponent:f]];
                        if (img && (!best || img.size.width > best.size.width)) best = img;
                    }
                }
            }
        } @catch (NSException *e) {}
    }
    if (!best) return XPPlaceholderIcon(name);
    CGFloat size = 40, scale = UIScreen.mainScreen.scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    [best drawInRect:CGRectMake(0, 0, size, size)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    out = out ?: best;
    [cache setObject:out forKey:proper];
    return out;
}
static UIImage *XPPseudoIcon(NSInteger row) {
    NSArray *symbols = @[@"qrcode", @"person.crop.circle.badge.checkmark",
                         @"person.crop.circle.badge.xmark"];
    NSArray *colors = @[UIColor.systemTealColor, UIColor.systemGreenColor,
                        UIColor.systemOrangeColor];
    CGFloat size = 40, scale = UIScreen.mainScreen.scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    [(UIColor *)colors[(NSUInteger)row] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,size,size) cornerRadius:9] fill];
    UIImage *sym = [UIImage systemImageNamed:symbols[(NSUInteger)row]
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20
            weight:UIImageSymbolWeightSemibold]];
    sym = [sym imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    [sym drawInRect:CGRectMake(8, 8, 24, 24)];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}
static NSArray<NSDictionary *> *XPAllInstalledApps(void) {
    NSMutableDictionary *byID = [NSMutableDictionary dictionary];
    @try {
        Class ws = NSClassFromString(@"LSApplicationWorkspace");
        if (!ws) {
            dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
            ws = NSClassFromString(@"LSApplicationWorkspace");
        }
        id workspace = XPCallObj(ws, @"defaultWorkspace");
        for (NSString *g in @[@"allApplications", @"allInstalledApplications"]) {
            id proxies = XPCallObj(workspace, g);
            if (![proxies isKindOfClass:[NSArray class]]) continue;
            for (id proxy in proxies) {
                @try {
                    NSString *bid = XPCallObj(proxy, @"bundleIdentifier");
                    if (![bid isKindOfClass:[NSString class]] || !bid.length) continue;
                    NSString *type = XPCallObj(proxy, @"applicationType");
                    BOOL hidden = NO;
                    SEL hs = NSSelectorFromString(@"isHidden");
                    if ([proxy respondsToSelector:hs])
                        hidden = ((BOOL (*)(id, SEL))objc_msgSend)(proxy, hs);
                    if (hidden && [type isKindOfClass:[NSString class]] &&
                        [type.lowercaseString isEqualToString:@"system"]) continue;
                    NSString *name = nil;
                    for (NSString *getter in @[@"localizedName", @"shortName", @"itemName", @"bundleName"]) {
                        name = XPCallObj(proxy, getter);
                        if ([name isKindOfClass:[NSString class]] && name.length) break;
                        name = nil;
                    }
                    byID[bid.lowercaseString] = @{@"id": bid, @"name": name ?: bid};
                } @catch (NSException *e) {}
            }
        }
    } @catch (NSException *e) {}
    NSMutableArray *apps = [byID.allValues mutableCopy];
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    return apps;
}

// ---------- Chi tiết từng app: hiện trên xe + độ to nhỏ ----------
// Chạm app trong "Đang có trên xe" (hoặc "Thêm ứng dụng") mở trang này:
// công tắc Hiện trên xe, thanh kéo Độ to nhỏ 40-120% áp dụng ngay trên
// màn xe (không cần respring), Về cỡ ban đầu; riêng YouTube có thêm
// Giao diện rộng như iPad.
static NSInteger XPAppSizePercent(NSString *bundleID) {
    NSInteger size = 100;
    for (NSString *part in [XPString(@"appSizes", @"") componentsSeparatedByString:@","]) {
        NSArray *kv = [part componentsSeparatedByString:@":"];
        if (kv.count == 2 && [((NSString *)kv[0]).lowercaseString
                isEqualToString:bundleID.lowercaseString])
            size = [kv[1] integerValue];
    }
    return MIN(MAX(size, 40), 120);
}
static void XPSetAppSizePercent(NSInteger size, NSString *bundleID) {
    NSMutableDictionary *sizes = [NSMutableDictionary dictionary];
    for (NSString *part in [XPString(@"appSizes", @"") componentsSeparatedByString:@","]) {
        NSArray *kv = [part componentsSeparatedByString:@":"];
        if (kv.count == 2) sizes[((NSString *)kv[0]).lowercaseString] = kv[1];
    }
    if (size == 100) [sizes removeObjectForKey:bundleID.lowercaseString];
    else sizes[bundleID.lowercaseString] =
        [NSString stringWithFormat:@"%ld", (long)MIN(MAX(size, 40), 120)];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *k in sizes)
        [parts addObject:[NSString stringWithFormat:@"%@:%@", k, sizes[k]]];
    XPSetPref(@"appSizes", [parts componentsJoinedByString:@","]);
}
static NSMutableArray<NSString *> *XPSelectedIDsMutable(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *part in [XPString(@"bridgedBundleIDs", @"")
            componentsSeparatedByString:@","]) {
        NSString *bid = [part stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet].lowercaseString;
        if (bid.length && ![out containsObject:bid]) [out addObject:bid];
    }
    return out;
}

@interface XPAppDetailController : UITableViewController
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, strong) UILabel *percentLabel;
@property (nonatomic, strong) UISlider *sizeSlider;
@end
@implementation XPAppDetailController
- (BOOL)isYoutube {
    return [self.bundleID.lowercaseString
        isEqualToString:@"com.google.ios.youtube"];
}
- (BOOL)isOnCar {
    return [XPSelectedIDsMutable() containsObject:self.bundleID.lowercaseString];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.appName;
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    // Tiêu đề lớn kèm logo app như app mẫu.
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 76)];
    UIImageView *icon = [[UIImageView alloc]
        initWithFrame:CGRectMake(20, 10, 56, 56)];
    icon.image = XPAppIcon(self.bundleID, self.appName);
    icon.layer.cornerRadius = 13;
    icon.clipsToBounds = YES;
    [header addSubview:icon];
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(90, 22, 260, 34)];
    name.text = self.appName;
    name.font = [UIFont boldSystemFontOfSize:28];
    name.adjustsFontSizeToFitWidth = YES;
    name.minimumScaleFactor = 0.6;
    [header addSubview:name];
    self.tableView.tableHeaderView = header;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return self.isYoutube ? 3 : 2;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 1 ? 2 : 1;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return @"Độ to nhỏ";
    if (s == 2) return @"Riêng cho YouTube";
    return nil;
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 1)
        return @"Kéo khi ứng dụng đang mở trên xe để thấy thay đổi ngay. Không cần respring.";
    if (s == 2)
        return @"Chỉ áp dụng trên xe, không đổi trên iPhone. Nếu chưa đổi, đóng YouTube trên xe rồi mở lại.";
    return nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    return (ip.section == 1 && ip.row == 0) ? 104 : 56;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        c.textLabel.text = @"Hiện trên xe";
        c.detailTextLabel.text = @"Có biểu tượng trên màn hình CarPlay";
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = self.isOnCar;
        [sw addTarget:self action:@selector(onCarChanged:)
            forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        return c;
    }
    if (ip.section == 2) {
        c.textLabel.text = @"Giao diện rộng như iPad";
        c.detailTextLabel.text = @"Chỉ áp dụng trên xe, không đổi trên iPhone";
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = XPBool(@"youtubeWide", NO);
        [sw addTarget:self action:@selector(wideChanged:)
            forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        return c;
    }
    if (ip.row == 1) {
        c.textLabel.text = @"Về cỡ ban đầu";
        c.textLabel.textColor = UIColor.systemBlueColor;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        return c;
    }
    // Hàng thanh kéo: % ở giữa, nhãn nhỏ/to hai đầu.
    CGFloat w = t.bounds.size.width - 40;
    self.percentLabel = [[UILabel alloc]
        initWithFrame:CGRectMake(20, 6, w, 34)];
    self.percentLabel.textAlignment = NSTextAlignmentCenter;
    self.percentLabel.font = [UIFont boldSystemFontOfSize:26];
    self.percentLabel.text = [NSString stringWithFormat:@"%ld%%",
        (long)XPAppSizePercent(self.bundleID)];
    [c.contentView addSubview:self.percentLabel];
    self.sizeSlider = [[UISlider alloc]
        initWithFrame:CGRectMake(20, 44, w, 32)];
    self.sizeSlider.minimumValue = 40;
    self.sizeSlider.maximumValue = 120;
    self.sizeSlider.value = XPAppSizePercent(self.bundleID);
    self.sizeSlider.continuous = YES;
    [self.sizeSlider addTarget:self action:@selector(sizeChanged:)
        forControlEvents:UIControlEventValueChanged];
    [c.contentView addSubview:self.sizeSlider];
    UILabel *small = [[UILabel alloc] initWithFrame:CGRectMake(20, 76, w / 2, 20)];
    small.text = @"Nhỏ, xem được nhiều";
    small.font = [UIFont systemFontOfSize:13];
    small.textColor = UIColor.secondaryLabelColor;
    [c.contentView addSubview:small];
    UILabel *big = [[UILabel alloc]
        initWithFrame:CGRectMake(20 + w / 2, 76, w / 2, 20)];
    big.text = @"To, dễ nhìn";
    big.font = [UIFont systemFontOfSize:13];
    big.textColor = UIColor.secondaryLabelColor;
    big.textAlignment = NSTextAlignmentRight;
    [c.contentView addSubview:big];
    return c;
}
- (void)onCarChanged:(UISwitch *)sw {
    NSMutableArray *ids = XPSelectedIDsMutable();
    NSString *bid = self.bundleID.lowercaseString;
    if (sw.isOn) { if (![ids containsObject:bid]) [ids addObject:bid]; }
    else [ids removeObject:bid];
    XPSetPref(@"bridgedBundleIDs", [ids componentsJoinedByString:@","]);
}
- (void)wideChanged:(UISwitch *)sw {
    XPSetPref(@"youtubeWide", @(sw.isOn));
}
- (void)sizeChanged:(UISlider *)slider {
    NSInteger percent = (NSInteger)lround(slider.value);
    self.percentLabel.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
    // Ghi ngay từng nấc % để màn xe đổi theo tay kéo, không cần respring.
    if (percent != XPAppSizePercent(self.bundleID))
        XPSetAppSizePercent(percent, self.bundleID);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 && ip.row == 1) {
        XPSetAppSizePercent(100, self.bundleID);
        self.sizeSlider.value = 100;
        self.percentLabel.text = @"100%";
    }
}
@end

@interface XPReorderController : UITableViewController
@property (nonatomic, weak) id parentApps;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *items;
@end
@interface XPAppsController : UITableViewController <UISearchResultsUpdating, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *allApps;
@property (nonatomic, copy) NSString *query;
- (NSArray<NSDictionary *> *)selectedApps;
- (NSInteger)sizeForBundleID:(NSString *)bundleID;
@end
@implementation XPAppsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Ứng dụng";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    UISearchController *search = [[UISearchController alloc]
        initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"Tìm ứng dụng";
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *apps = XPAllInstalledApps();
        dispatch_async(dispatch_get_main_queue(), ^{
            self.allApps = apps;
            [self.tableView reloadData];
        });
    });
}
- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    self.query = sc.searchBar.text;
    [self.tableView reloadData];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}
- (NSArray<NSString *> *)selectedIDs {
    [XPPreferences.sharedPreferences reload];
    // Giữ đúng thứ tự người dùng đã sắp xếp trong pref (chuỗi cách nhau dấu phẩy).
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *part in [XPString(@"bridgedBundleIDs", @"") componentsSeparatedByString:@","]) {
        NSString *bid = [part stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet].lowercaseString;
        if (bid.length && ![out containsObject:bid]) [out addObject:bid];
    }
    for (NSString *bid in XPPreferences.sharedPreferences.bridgedBundleIDs)
        if (![out containsObject:bid.lowercaseString]) [out addObject:bid.lowercaseString];
    return out;
}
- (NSInteger)sizeForBundleID:(NSString *)bundleID {
    NSInteger size = 100;
    for (NSString *part in [XPString(@"appSizes", @"") componentsSeparatedByString:@","]) {
        NSArray *kv = [part componentsSeparatedByString:@":"];
        if (kv.count == 2 && [((NSString *)kv[0]).lowercaseString
                isEqualToString:bundleID.lowercaseString])
            size = [kv[1] integerValue];
    }
    return MIN(MAX(size, 40), 120);
}
- (void)setSize:(NSInteger)size forBundleID:(NSString *)bundleID {
    XPSetAppSizePercent(size, bundleID);
}
- (NSArray<NSDictionary *> *)pseudoApps {
    NSArray *all = @[
        @{@"name": @"Lên Xe", @"sub": @"Âm chào khách", @"row": @1},
        @{@"name": @"Xuống Xe", @"sub": @"Âm chào khách", @"row": @2},
        @{@"name": @"Mã QR", @"sub": XPData(@"qrImageData").length
            ? @"Mã QR nhận tiền · đã chọn ảnh" : @"Mã QR nhận tiền · chưa chọn ảnh",
          @"row": @0}];
    if (!self.query.length) return all;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in all)
        if ([d[@"name"] localizedCaseInsensitiveContainsString:self.query]) [out addObject:d];
    return out;
}
- (NSArray<NSDictionary *> *)filtered:(NSArray<NSDictionary *> *)apps {
    if (!self.query.length) return apps;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *a in apps)
        if ([a[@"name"] localizedCaseInsensitiveContainsString:self.query] ||
            [a[@"id"] localizedCaseInsensitiveContainsString:self.query])
            [out addObject:a];
    return out;
}
- (NSArray<NSDictionary *> *)selectedApps {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *bid in self.selectedIDs)
        [out addObject:@{@"id": XPProperBundleID(bid),
                         @"name": XPAppDisplayName(bid)}];
    return [self filtered:out];
}
- (NSArray<NSDictionary *> *)addApps {
    NSSet *sel = [NSSet setWithArray:
        [self.selectedIDs valueForKey:@"lowercaseString"]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *a in self.allApps ?: @[])
        if (![sel containsObject:[a[@"id"] lowercaseString]]) [out addObject:a];
    return [self filtered:out];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return (NSInteger)self.pseudoApps.count + (NSInteger)self.selectedApps.count;
    if (s == 1) return self.query.length ? 0 : 2;
    return MAX((NSInteger)self.addApps.count, 1);
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s == 1 && self.query.length) return nil;
    return @[@"Đang có trên xe", @"", @"Thêm ứng dụng"][(NSUInteger)s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Chạm vào ứng dụng để chỉnh to nhỏ. Với Lên Xe và Xuống Xe là để chọn âm chào, với Mã QR là để chọn ảnh.";
    if (s == 1 && !self.query.length)
        return @"Trong Cài đặt CarPlay, chọn xe của bạn rồi chạm Tùy chỉnh.";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    [XPPreferences.sharedPreferences reload];
    if (ip.section == 0 && ip.row < (NSInteger)self.pseudoApps.count) {
        NSDictionary *d = self.pseudoApps[(NSUInteger)ip.row];
        NSInteger row = [d[@"row"] integerValue];
        c.textLabel.text = d[@"name"];
        c.detailTextLabel.text = d[@"sub"];
        c.imageView.image = XPPseudoIcon(row);
        c.imageView.layer.cornerRadius = 9;
        c.imageView.clipsToBounds = YES;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    if (ip.section == 1) {
        if (ip.row == 0) {
            c.textLabel.text = @"Đổi thứ tự ứng dụng";
            c.imageView.image = XPPseudoIcon(1);
            // Icon xám mũi tên lên/xuống như app mẫu.
            CGFloat size = 40, scale = UIScreen.mainScreen.scale;
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
            [UIColor.systemGrayColor setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,size,size) cornerRadius:9] fill];
            UIImage *sym = [[UIImage systemImageNamed:@"arrow.up.arrow.down"
                withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18
                    weight:UIImageSymbolWeightSemibold]]
                imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            [sym drawInRect:CGRectMake(9, 9, 22, 22)];
            c.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        } else {
            c.textLabel.text = @"Cài đặt CarPlay của iPhone";
            c.detailTextLabel.text = @"Thêm, bớt, sắp xếp app trên xe";
            CGFloat size = 40, scale = UIScreen.mainScreen.scale;
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
            [UIColor.systemGreenColor setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0,0,size,size) cornerRadius:9] fill];
            UIImage *sym = [[UIImage systemImageNamed:@"car.fill"
                withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18
                    weight:UIImageSymbolWeightSemibold]]
                imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            [sym drawInRect:CGRectMake(8, 11, 24, 18)];
            c.imageView.image = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }
        c.imageView.layer.cornerRadius = 9;
        c.imageView.clipsToBounds = YES;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    BOOL selectedSection = ip.section == 0;
    NSArray *apps = selectedSection ? self.selectedApps : self.addApps;
    NSInteger appRow = selectedSection
        ? ip.row - (NSInteger)self.pseudoApps.count : ip.row;
    if (!apps.count || appRow < 0 || appRow >= (NSInteger)apps.count) {
        c.textLabel.text = self.allApps ? @"Không còn ứng dụng để thêm"
            : @"Đang tải danh sách app…";
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *app = apps[(NSUInteger)appRow];
    c.textLabel.text = app[@"name"];
    c.detailTextLabel.text = selectedSection
        ? [NSString stringWithFormat:@"Cỡ %ld%%", (long)[self sizeForBundleID:app[@"id"]]]
        : app[@"id"];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = XPAppIcon(app[@"id"], app[@"name"]);
    c.imageView.layer.cornerRadius = 9;
    c.imageView.clipsToBounds = YES;
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = selectedSection;
    sw.accessibilityIdentifier = app[@"id"];
    [sw addTarget:self action:@selector(appSwitchChanged:)
        forControlEvents:UIControlEventValueChanged];
    c.accessoryView = selectedSection ? nil : (UIView *)sw;
    c.accessoryType = selectedSection
        ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    return c;
}
- (void)appSwitchChanged:(UISwitch *)sw {
    NSMutableArray *ids = [self.selectedIDs mutableCopy];
    NSString *bid = sw.accessibilityIdentifier.lowercaseString;
    if (sw.isOn) { if (![ids containsObject:bid]) [ids addObject:bid]; }
    else [ids removeObject:bid];
    XPSetPref(@"bridgedBundleIDs", [ids componentsJoinedByString:@","]);
    [self.tableView reloadData];
}
- (void)pseudoChanged:(UISwitch *)sw {
    XPSetPref(sw.tag == 0 ? @"qrEnabled" : @"greetingEnabled", @(sw.isOn));
    [self.tableView reloadData];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row < (NSInteger)self.pseudoApps.count) {
        NSInteger row = [self.pseudoApps[(NSUInteger)ip.row][@"row"] integerValue];
        if (row == 1) XPPushPage(self, @"lenXe", @"Âm chào Lên Xe");
        else if (row == 2) XPPushPage(self, @"xuongXe", @"Âm chào Xuống Xe");
        else {
            UIImagePickerController *picker = [[UIImagePickerController alloc] init];
            picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
            picker.delegate = self;
            [self presentViewController:picker animated:YES completion:nil];
        }
        return;
    }
    if (ip.section == 0) {
        NSInteger appRow = ip.row - (NSInteger)self.pseudoApps.count;
        if (appRow < 0 || appRow >= (NSInteger)self.selectedApps.count) return;
        NSDictionary *app = self.selectedApps[(NSUInteger)appRow];
        XPAppDetailController *vc = [[XPAppDetailController alloc] init];
        vc.bundleID = app[@"id"];
        vc.appName = app[@"name"];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 2) {
        if (ip.row < 0 || ip.row >= (NSInteger)self.addApps.count) return;
        NSDictionary *app = self.addApps[(NSUInteger)ip.row];
        XPAppDetailController *vc = [[XPAppDetailController alloc] init];
        vc.bundleID = app[@"id"];
        vc.appName = app[@"name"];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if (ip.section == 1 && ip.row == 0) {
        XPReorderController *vc = [[XPReorderController alloc] init];
        vc.parentApps = self;
        [self.navigationController pushViewController:vc animated:YES];
    } else if (ip.section == 1 && ip.row == 1) {
        // Nhảy thẳng tới Cài đặt → Cài đặt chung → CarPlay.
        // URL đúng iOS 15-18: App-prefs:root=General&path=CARPLAY
        // (scheme trong app là "App-prefs:", ngoài app/Shortcuts là "prefs:").
        // KHÔNG gác bằng canOpenURL: scheme chưa khai báo trong
        // LSApplicationQueriesSchemes sẽ trả NO dù openURL vẫn mở được.
        NSArray *urls = @[@"App-prefs:root=General&path=CARPLAY",
                          @"prefs:root=General&path=CARPLAY",
                          @"App-Prefs:root=General&path=CARPLAY",
                          @"App-prefs:root=General",
                          UIApplicationOpenSettingsURLString];
        __block void (^tryNext)(NSUInteger);
        void (^attempt)(NSUInteger) = ^(NSUInteger i) {
            if (i >= urls.count) {
                XPShowText(self, @"Cài đặt CarPlay của iPhone",
                    @"Mở Cài đặt → Cài đặt chung → CarPlay, chọn xe của bạn rồi chạm Tùy chỉnh để thêm, bớt, sắp xếp app trên xe.");
                return;
            }
            NSURL *url = [NSURL URLWithString:urls[i]];
            if (!url) { tryNext(i + 1); return; }
            // Ưu tiên LSApplicationWorkspace (app jailbreak, không bị sandbox chặn scheme)
            Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
            id ws = [wsClass respondsToSelector:@selector(defaultWorkspace)]
                ? [wsClass performSelector:@selector(defaultWorkspace)] : nil;
            SEL sel = NSSelectorFromString(@"openURL:withOptions:");
            if (ws && [ws respondsToSelector:sel]) {
                BOOL ok = NO;
                @try {
                    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:
                        [ws methodSignatureForSelector:sel]];
                    inv.target = ws; inv.selector = sel;
                    NSDictionary *opts = @{};
                    [inv setArgument:&url atIndex:2];
                    [inv setArgument:&opts atIndex:3];
                    [inv invoke];
                    [inv getReturnValue:&ok];
                } @catch (NSException *e) { ok = NO; }
                if (ok) return;
            }
            [[UIApplication sharedApplication] openURL:url options:@{}
                completionHandler:^(BOOL ok) {
                    if (!ok) dispatch_async(dispatch_get_main_queue(),
                                            ^{ tryNext(i + 1); });
                }];
        };
        tryNext = attempt;
        attempt(0);
    }
}
- (void)imagePickerController:(UIImagePickerController *)picker
    didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:^{
        if (image) {
            NSData *data = UIImageJPEGRepresentation(image, 0.85);
            if (data.length) {
                XPSetPref(@"qrImageData", data);
                XPSetPref(@"qrEnabled", @YES);
            }
        }
        [self.tableView reloadData];
    }];
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}
@end

// ---------- Đổi thứ tự ứng dụng ----------
@implementation XPReorderController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Đổi thứ tự ứng dụng";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.items = [[self.parentApps selectedApps] mutableCopy];
    self.navigationItem.rightBarButtonItem = self.editButtonItem;
    [self setEditing:YES animated:NO];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return MAX((NSInteger)self.items.count, 1);
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return @"Kéo biểu tượng ba gạch để đổi thứ tự. Thứ tự mới lưu ngay, respring rồi cắm lại CarPlay.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (!self.items.count) {
        c.textLabel.text = @"Chưa chọn ứng dụng nào";
        return c;
    }
    NSDictionary *app = self.items[(NSUInteger)ip.row];
    c.textLabel.text = app[@"name"];
    c.detailTextLabel.text = [NSString stringWithFormat:@"Cỡ %ld%%",
        (long)[self.parentApps sizeForBundleID:app[@"id"]]];
    c.imageView.image = XPAppIcon(app[@"id"], app[@"name"]);
    c.imageView.layer.cornerRadius = 9;
    c.imageView.clipsToBounds = YES;
    c.showsReorderControl = YES;
    return c;
}
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)ip {
    return self.items.count > 1;
}
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from
      toIndexPath:(NSIndexPath *)to {
    NSDictionary *app = self.items[(NSUInteger)from.row];
    [self.items removeObjectAtIndex:(NSUInteger)from.row];
    [self.items insertObject:app atIndex:(NSUInteger)to.row];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *a in self.items) [ids addObject:[a[@"id"] lowercaseString]];
    XPSetPref(@"bridgedBundleIDs", [ids componentsJoinedByString:@","]);
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t
    editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return UITableViewCellEditingStyleNone;
}
- (BOOL)tableView:(UITableView *)t shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip {
    return NO;
}
@end

// ---------- Tab Cài đặt ----------
@interface XPSettingsController : UITableViewController
@end
@implementation XPSettingsController
- (void)mousePan:(UIPanGestureRecognizer *)g {
    [self mouseMove:[g locationInView:g.view] inView:g.view];
}
- (void)mouseTap:(UITapGestureRecognizer *)g {
    [self mouseMove:[g locationInView:g.view] inView:g.view];
}
- (void)mouseMove:(CGPoint)pt inView:(UIView *)view {
    if (view.bounds.size.width == 0 || view.bounds.size.height == 0) return;
    XPSetPref(@"mouseX", @(pt.x / view.bounds.size.width));
    XPSetPref(@"mouseY", @(pt.y / view.bounds.size.height));
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Cài đặt";
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
                                                  style:UITableViewStyleInsetGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
}
// Mỗi dòng: [tiêu đề, trang chi tiết hoặc hành động]
- (NSArray *)rows {
    return @[
        @[@"Màn hình xe", @[
            @[@"Hình nền CarPlay", @"wallpaper", @"photo.fill", XPRGB(10,132,255)],
            @[@"Lưới biểu tượng", @"grid", @"square.grid.3x3.fill", XPRGB(94,92,230)],
            @[@"Chia đôi màn hình", @"split", @"rectangle.split.2x1.fill", XPRGB(94,92,230)],
            @[@"Bong bóng tốc độ", @"bubble", @"gauge", XPRGB(40,167,69)],
            @[@"Bàn phím Telex", @"telex", @"keyboard.fill", XPRGB(255,149,0)],
            @[@"Con trỏ chuột", @"mouse", @"cursorarrow", XPRGB(0,150,150)]]],
        @[@"Lời chào & âm thanh", @[
            @[@"Màn chào & lời chào", @"greeting", @"hand.wave.fill", XPRGB(255,45,85)],
            @[@"Âm thanh Lên Xe", @"lenXe", @"person.crop.circle.fill.badge.checkmark", XPRGB(40,167,69)],
            @[@"Âm thanh Xuống Xe", @"xuongXe", @"person.crop.circle.fill.badge.xmark", XPRGB(255,140,0)],
            @[@"Ra lệnh giọng nói", @"voice", @"mic.fill", XPRGB(215,40,40)]]],
        @[@"Kết nối & bản quyền", @[
            @[@"Mạng", @"network", @"wifi", XPRGB(10,108,255)],
            @[@"Bản quyền", @"license", @"key.fill", XPRGB(230,126,34)],
            @[@"Ngôn ngữ", @"language", @"globe", XPRGB(0,150,150)]]],
        @[@"Sự cố", @[
            @[@"Khởi động lại giao diện", @"respring", @"arrow.clockwise", XPRGB(255,59,48)],
            @[@"Gửi nhật ký lỗi", @"log", @"doc.text.fill", XPRGB(142,142,147)]]],
        @[@"Giới thiệu", @[
            @[@"Có gì mới", @"whatsnew", @"sparkles", XPRGB(255,204,0)],
            @[@"Giới thiệu XePro", @"about", @"info.circle.fill", XPRGB(120,120,128)]]],
    ];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t {
    return (NSInteger)self.rows.count;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)[self.rows[(NSUInteger)s][1] count];
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return self.rows[(NSUInteger)s][0];
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc]
        initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSArray *row = self.rows[(NSUInteger)ip.section][1][(NSUInteger)ip.row];
    c.textLabel.text = row[0];
    if ([row[1] isEqualToString:@"language"]) {
        NSString *lang = XPString(@"language", @"auto");
        c.detailTextLabel.text = [lang isEqualToString:@"vi"] ? @"Tiếng Việt"
            : [lang isEqualToString:@"en"] ? @"English" : @"Tự động";
    } else if ([row[1] isEqualToString:@"license"]) {
        c.detailTextLabel.text = XPLicenseText();
    }
    if (row.count > 3) XPSetTile(c, row[2], row[3]);
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    NSArray *row = self.rows[(NSUInteger)ip.section][1][(NSUInteger)ip.row];
    NSString *label = row[0], *dest = row[1];
    NSSet *pages = [NSSet setWithArray:@[@"wallpaper", @"grid", @"split",
        @"bubble", @"greeting", @"lenXe", @"xuongXe", @"voice", @"network",
        @"license", @"language"]];
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    if ([pages containsObject:dest]) {
        XPPushPage(self, dest, label);
    } else if ([dest isEqualToString:@"telex"]) {
        XPSetPref(@"telexEnabled", @YES);
        UIAlertController *a = [UIAlertController alertControllerWithTitle:label
            message:@"Gõ Telex, chữ tiếng Việt hiện trên màn xe"
            preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"Ví dụ: Xin chaof, lais xe an toanf";
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Gửi lên xe"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
                XPSetPref(@"telexText",
                    XPConvertTelex(((UITextField *)a.textFields.firstObject).text ?: @""));
            }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Hủy"
            style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    } else if ([dest isEqualToString:@"mouse"]) {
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
    } else if ([dest isEqualToString:@"respring"]) {
        XPShowText(self, label,
            @"Hãy respring bằng Dopamine/Sileo (Restart SpringBoard) rồi cắm lại CarPlay.");
    } else if ([dest isEqualToString:@"log"]) {
        NSString *log = [NSString stringWithFormat:
            @"XePro 0.5.0 log\nEnabled:%d Bridge:%d QR:%d Greeting:%d License:%ld\nApps:%@",
            p.enabled, p.appBridgeEnabled, p.qrEnabled, p.greetingEnabled,
            (long)XPLicenseState(),
            [p.bridgedBundleIDs.allObjects componentsJoinedByString:@","]];
        UIActivityViewController *share = [[UIActivityViewController alloc]
            initWithActivityItems:@[log] applicationActivities:nil];
        share.popoverPresentationController.sourceView = self.view;
        [self presentViewController:share animated:YES completion:nil];
    } else if ([dest isEqualToString:@"whatsnew"]) {
        XPShowText(self, label,
            @"XePro 0.5.0: trang chi tiết giọng nói, chia màn hình, bong bóng tốc độ (nguồn tốc độ, cảnh báo, hình dáng, vị trí, nâng cao), lưới biểu tượng, màn chào & lời chào, âm Lên/Xuống Xe, mạng, ngôn ngữ và bản quyền (dùng thử 7 ngày, key, quét/chọn ảnh QR, mua qua VietQR).");
    } else {
        XPShowText(self, label,
            @"XePro — tweak CarPlay viết gốc cho iPhone jailbreak rootless, iOS 15–18. Chỉ dùng khi xe dừng hoặc cho hành khách.");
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
