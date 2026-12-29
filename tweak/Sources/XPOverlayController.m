#import "XPOverlayController.h"
#import "XPPreferences.h"
#import "XPSpeedBubbleView.h"
#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import "XPVietQR.h"

/// Window that only receives touches landing on the bubble itself,
/// so the rest of the CarPlay UI stays fully tappable.
@interface XPOverlayWindow : UIWindow
@property (nonatomic, weak) UIView *touchTarget;
@property (nonatomic, weak) UIView *qrCard;
@end

@implementation XPOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *target in @[self.qrCard ?: [NSNull null], self.touchTarget ?: [NSNull null]]) {
        if (![target isKindOfClass:[UIView class]] || target.hidden || target.alpha < 0.05) continue;
        CGPoint tp = [self convertPoint:point toView:target];
        if ([target pointInside:tp withEvent:event]) return target;
    }
    return nil;
}
@end

@interface XPOverlayController () <CLLocationManagerDelegate>
@end

static void XPPreferencesChangedCallback(CFNotificationCenterRef center, void *observer,
                                         CFStringRef name, const void *object,
                                         CFDictionaryRef userInfo);

@implementation XPOverlayController {
    XPOverlayWindow *_window;
    XPSpeedBubbleView *_bubble;
    UIImageView *_wallpaperView;
    UIView *_qrCard;
    UIImageView *_qrImageView;
    UILabel *_qrLabel;
    AVSpeechSynthesizer *_synth;
    BOOL _wasConnected;
    BOOL _qrDismissed;
    CLLocationManager *_locationManager;
    NSTimer *_sceneTimer;
    double _lastSpeedKmh;
    BOOL _started;
}

+ (instancetype)sharedController {
    static XPOverlayController *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lastSpeedKmh = -1;
    }
    return self;
}

- (void)start {
    if (_started) return;
    _started = YES;
    NSLog(@"[XePro] starting in %@", NSBundle.mainBundle.bundleIdentifier);

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(sceneDidChange:)
                   name:UISceneDidActivateNotification object:nil];
    [center addObserver:self selector:@selector(sceneDidChange:)
                   name:UISceneDidDisconnectNotification object:nil];
    [center addObserver:self selector:@selector(sceneDidChange:)
                   name:UIApplicationDidBecomeActiveNotification object:nil];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    XPPreferencesChangedCallback,
                                    (__bridge CFStringRef)XPPreferencesChangedNotification,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    [self startLocationUpdates];
    [self refreshOverlay];

    // The CarPlay scene may not exist yet when the tweak loads.
    [self startSceneTimer];
}

static void XPPreferencesChangedCallback(CFNotificationCenterRef center, void *observer,
                                         CFStringRef name, const void *object,
                                         CFDictionaryRef userInfo) {
    XPOverlayController *controller = (__bridge XPOverlayController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [XPPreferences.sharedPreferences reload];
        [controller refreshOverlay];
    });
}

- (void)startSceneTimer {
    if (_sceneTimer) return;
    _sceneTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(refreshOverlay)
                                                 userInfo:nil
                                                  repeats:YES];
}

- (void)speak:(NSString *)text {
    @try {
        XPPreferences *prefs = XPPreferences.sharedPreferences;
        if (!prefs.enabled || !prefs.greetingEnabled || text.length == 0) return;
        if (!_synth) _synth = [[AVSpeechSynthesizer alloc] init];
        AVSpeechUtterance *u = [AVSpeechUtterance speechUtteranceWithString:text];
        u.voice = [AVSpeechSynthesisVoice voiceWithLanguage:@"vi-VN"];
        u.rate = 0.48;
        [_synth speakUtterance:u];
    } @catch (NSException *e) {}
}
- (void)sceneDidChange:(NSNotification *)notification {
    XPPreferences *prefs = XPPreferences.sharedPreferences;
    if ([notification.name isEqualToString:UISceneDidDisconnectNotification]) {
        [self startSceneTimer];
        if (_wasConnected) [self speak:prefs.greetingDisconnectText];
        _wasConnected = NO;
        _qrDismissed = NO;
    } else if ([self carPlayScene]) {
        if (!_wasConnected) {
            _wasConnected = YES;
            [self speak:prefs.greetingConnectText];
            if (prefs.qrEnabled && prefs.qrShowOnConnect) _qrDismissed = NO;
        }
    }
    [self refreshOverlay];
}
- (UIColor *)colorFromHex:(NSString *)hex {
    unsigned v = 0;
    NSString *h = [[hex stringByReplacingOccurrencesOfString:@"#" withString:@""]
                   stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (![[NSScanner scannerWithString:h] scanHexInt:&v]) return UIColor.systemBlueColor;
    return [UIColor colorWithRed:((v>>16)&0xFF)/255.0 green:((v>>8)&0xFF)/255.0
                            blue:(v&0xFF)/255.0 alpha:1.0];
}
- (UIImage *)qrImageForPayload:(NSString *)payload size:(CGFloat)size {
    @try {
        if (payload.length == 0) return nil;
        CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
        [f setValue:[payload dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
        [f setValue:@"M" forKey:@"inputCorrectionLevel"];
        CIImage *ci = f.outputImage;
        if (!ci) return nil;
        CGFloat scale = size / ci.extent.size.width;
        ci = [ci imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        CIContext *ctx = [CIContext contextWithOptions:nil];
        CGImageRef cg = [ctx createCGImage:ci fromRect:ci.extent];
        UIImage *img = cg ? [UIImage imageWithCGImage:cg] : nil;
        if (cg) CGImageRelease(cg);
        return img;
    } @catch (NSException *e) { return nil; }
}
- (void)qrCardTapped { _qrDismissed = YES; [self refreshOverlay]; }

- (UIWindowScene *)carPlayScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState == UISceneActivationStateForegroundActive) {
            return windowScene;
        }
        fallback = fallback ?: windowScene;
    }
    return fallback;
}

- (void)refreshOverlay {
    XPPreferences *prefs = XPPreferences.sharedPreferences;
    BOOL bubbleOn = prefs.enabled && prefs.speedBubbleEnabled;
    BOOL wallpaperOn = prefs.enabled && prefs.wallpaperEnabled;
    BOOL qrOn = prefs.enabled && prefs.qrEnabled && !_qrDismissed &&
                (prefs.qrShowOnConnect ? _wasConnected : YES);
    UIWindowScene *scene = [self carPlayScene];
    if ((!bubbleOn && !wallpaperOn && !qrOn) || !scene) {
        _window.hidden = YES;
        return;
    }
    if (!_window || _window.windowScene != scene) {
        _window = [[XPOverlayWindow alloc] initWithWindowScene:scene];
        _window.windowLevel = UIWindowLevelAlert + 1;
        _window.backgroundColor = UIColor.clearColor;
        _window.rootViewController = [[UIViewController alloc] init];
        _window.rootViewController.view.backgroundColor = UIColor.clearColor;
        UIView *root = _window.rootViewController.view;
        _wallpaperView = [[UIImageView alloc] init];
        _wallpaperView.contentMode = UIViewContentModeScaleAspectFill;
        _wallpaperView.clipsToBounds = YES;
        _wallpaperView.userInteractionEnabled = NO;
        [root addSubview:_wallpaperView];
        _bubble = [[XPSpeedBubbleView alloc] initWithFrame:CGRectZero];
        __weak typeof(self) weakSelf = self;
        _bubble.didFinishDragging = ^(CGPoint normalizedCenter) {
            [XPPreferences.sharedPreferences saveBubbleCenter:normalizedCenter];
            [weakSelf updateBubbleText];
        };
        [root addSubview:_bubble];
        _window.touchTarget = _bubble;
        // Thẻ QR nhận tiền, chạm để đóng.
        _qrCard = [[UIView alloc] init];
        _qrCard.backgroundColor = UIColor.whiteColor;
        _qrCard.layer.cornerRadius = 20;
        _qrCard.layer.shadowColor = UIColor.blackColor.CGColor;
        _qrCard.layer.shadowOpacity = 0.35;
        _qrCard.layer.shadowRadius = 16;
        _qrImageView = [[UIImageView alloc] init];
        _qrImageView.contentMode = UIViewContentModeScaleAspectFit;
        _qrLabel = [[UILabel alloc] init];
        _qrLabel.textAlignment = NSTextAlignmentCenter;
        _qrLabel.numberOfLines = 3;
        _qrLabel.font = [UIFont boldSystemFontOfSize:17];
        _qrLabel.textColor = UIColor.blackColor;
        [_qrCard addSubview:_qrImageView];
        [_qrCard addSubview:_qrLabel];
        [_qrCard addGestureRecognizer:
            [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(qrCardTapped)]];
        [root addSubview:_qrCard];
        _window.qrCard = _qrCard;
    }
    _window.frame = scene.coordinateSpace.bounds;
    _window.rootViewController.view.frame = _window.bounds;
    CGRect bounds = _window.bounds;
    // Hình nền: lớp phủ màu/ảnh với độ mờ tùy chỉnh nằm trên giao diện
    // CarPlay (không chèn được xuống dưới lưới app một cách chắc chắn),
    // mặc định tắt + mờ thấp để không che nội dung.
    _wallpaperView.frame = bounds;
    _wallpaperView.hidden = !wallpaperOn;
    if (wallpaperOn) {
        _wallpaperView.alpha = prefs.wallpaperOpacity;
        if (prefs.wallpaperStyle == 1 && prefs.wallpaperImageData) {
            _wallpaperView.image = [UIImage imageWithData:prefs.wallpaperImageData];
            _wallpaperView.backgroundColor = UIColor.clearColor;
        } else {
            _wallpaperView.image = nil;
            _wallpaperView.backgroundColor = [self colorFromHex:prefs.wallpaperColorHex];
        }
    }
    _bubble.hidden = !bubbleOn;
    if (bubbleOn) {
        [_bubble applySize:prefs.bubbleSize inBounds:bounds normalizedCenter:prefs.bubbleCenter];
    }
    _qrCard.hidden = !qrOn;
    if (qrOn) {
        NSString *payload = [XPVietQR payloadWithBankBIN:prefs.qrBankBIN
                                                 account:prefs.qrAccount
                                                    name:prefs.qrName
                                                  amount:prefs.qrAmount
                                                    note:prefs.qrNote];
        CGFloat cardW = MIN(bounds.size.width * 0.52, 420.0);
        CGFloat cardH = cardW + 92;
        _qrCard.frame = CGRectMake((bounds.size.width - cardW) / 2,
                                   (bounds.size.height - cardH) / 2, cardW, cardH);
        _qrImageView.frame = CGRectMake(24, 20, cardW - 48, cardW - 48);
        _qrImageView.image = prefs.qrImageData ? [UIImage imageWithData:prefs.qrImageData] : [self qrImageForPayload:payload size:(cardW - 48) * 3];
        _qrLabel.frame = CGRectMake(12, cardW - 16, cardW - 24, 96);
        _qrLabel.text = (payload || prefs.qrImageData)
            ? [NSString stringWithFormat:@"%@\n%@%@\nChạm để đóng",
               prefs.qrName.length ? prefs.qrName : @"Quét mã để chuyển khoản",
               prefs.qrAccount,
               prefs.qrAmount.length ? [NSString stringWithFormat:@" • %@ đ", prefs.qrAmount] : @""]
            : @"Chưa nhập đủ mã ngân hàng / số tài khoản trong Cài đặt → XePro";
    }
    _window.hidden = NO;
    [_sceneTimer invalidate];
    _sceneTimer = nil;
    [self updateBubbleText];
}

- (void)updateBubbleText {
    XPPreferences *prefs = XPPreferences.sharedPreferences;
    [_bubble updateSpeedKmh:_lastSpeedKmh
                 speedLimit:prefs.speedLimit
             warnOverspeed:prefs.warnOverspeed];
}

#pragma mark - Location

- (void)startLocationUpdates {
    _locationManager = [[CLLocationManager alloc] init];
    _locationManager.delegate = self;
    _locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation;
    _locationManager.distanceFilter = 1.0;
    _locationManager.activityType = CLActivityTypeAutomotiveNavigation;
    _locationManager.pausesLocationUpdatesAutomatically = NO;

    CLAuthorizationStatus status = _locationManager.authorizationStatus;
    NSLog(@"[XePro] location authorization status: %d", (int)status);
    if (status == kCLAuthorizationStatusNotDetermined) {
        [_locationManager requestWhenInUseAuthorization];
    }
    [_locationManager startUpdatingLocation];
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    CLLocation *location = locations.lastObject;
    if (!location) return;
    // CLLocation.speed is m/s, negative when invalid.
    _lastSpeedKmh = location.speed >= 0 ? location.speed * 3.6 : -1;
    [self updateBubbleText];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    NSLog(@"[XePro] location error: %@", error.localizedDescription);
}

- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    NSLog(@"[XePro] location authorization changed: %d", (int)manager.authorizationStatus);
    [manager startUpdatingLocation];
}

@end
