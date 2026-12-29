#import "XPAppScale.h"
#import "XPPreferences.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// Cách áp tỉ lệ: với cửa sổ nằm trên màn hình ngoài (CarPlay), đặt
// bounds lớn/nhỏ nghịch đảo với transform co giãn. Ví dụ 60%: bounds
// rộng gấp 1/0.6 rồi thu nhỏ 0.6 -> giao diện nhỏ lại, thấy được
// nhiều nội dung hơn, vẫn phủ kín màn xe; chạm vẫn khớp vì UIKit
// đổi tọa độ qua transform. 100% khôi phục nguyên trạng.
// Cửa sổ trên màn iPhone không bao giờ bị đụng tới.

static NSString *const XPYoutubeBundleID = @"com.google.ios.youtube";
static BOOL XPScaleInstalled = NO;
static BOOL XPWideHooksInstalled = NO;
// Kích thước gốc (theo scene) của từng cửa sổ đã chỉnh, để khôi phục.
static NSMapTable<UIWindow *, NSValue *> *XPOriginalBounds(void) {
    static NSMapTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMapTable weakToStrongObjectsMapTable];
    });
    return table;
}

static BOOL XPIsYoutube(void) {
    return [NSBundle.mainBundle.bundleIdentifier.lowercaseString
        isEqualToString:XPYoutubeBundleID];
}

// App này có được phép chỉnh tỉ lệ không (công tắc tổng + App Bridge
// + nằm trong danh sách đưa lên xe). Đọc prefs thô, không xét bản
// quyền ở đây để tránh ghi prefs bản quyền từ tiến trình app lạ;
// bản quyền hết hạn đã tắt App Bridge ở phía SpringBoard/CarPlay.
static BOOL XPScaleAllowed(void) {
    XPPreferences *prefs = XPPreferences.sharedPreferences;
    [prefs reload];
    if (!prefs.rawEnabled || !prefs.appBridgeEnabled) return NO;
    return [prefs isBundleIDBridged:NSBundle.mainBundle.bundleIdentifier];
}

static BOOL XPHasExternalScreen(void) {
    @try {
        for (UIScreen *screen in UIScreen.screens)
            if (screen != UIScreen.mainScreen) return YES;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.screen && ws.screen != UIScreen.mainScreen) return YES;
            NSString *role = ws.session.role;
            if ([role containsString:@"CarPlay"] ||
                [role containsString:@"External"]) return YES;
        }
    } @catch (NSException *e) {}
    return NO;
}

static BOOL XPWindowOnCarScreen(UIWindow *window) {
    @try {
        UIWindowScene *ws = window.windowScene;
        if (!ws) return NO;
        if (ws.screen && ws.screen != UIScreen.mainScreen) return YES;
        NSString *role = ws.session.role;
        return [role containsString:@"CarPlay"] ||
               [role containsString:@"External"];
    } @catch (NSException *e) {
        return NO;
    }
}

static void XPApplyScaleToWindow(UIWindow *window, NSInteger percent) {
    if (!window || !XPWindowOnCarScreen(window)) return;
    @try {
        CGRect sceneBounds = window.windowScene.coordinateSpace.bounds;
        if (CGRectIsEmpty(sceneBounds)) sceneBounds = window.windowScene.screen.bounds;
        if (CGRectIsEmpty(sceneBounds)) return;
        if (![XPOriginalBounds() objectForKey:window])
            [XPOriginalBounds() setObject:[NSValue valueWithCGRect:sceneBounds]
                                   forKey:window];
        CGFloat factor = percent / 100.0;
        if (percent == 100) {
            window.transform = CGAffineTransformIdentity;
            window.bounds = CGRectMake(0, 0, sceneBounds.size.width,
                                       sceneBounds.size.height);
            window.center = CGPointMake(CGRectGetMidX(sceneBounds),
                                        CGRectGetMidY(sceneBounds));
            return;
        }
        // Bounds nghịch đảo + transform: phủ kín màn, nội dung co/giãn.
        window.bounds = CGRectMake(0, 0, sceneBounds.size.width / factor,
                                   sceneBounds.size.height / factor);
        window.center = CGPointMake(CGRectGetMidX(sceneBounds),
                                    CGRectGetMidY(sceneBounds));
        window.transform = CGAffineTransformMakeScale(factor, factor);
        [window setNeedsLayout];
        [window layoutIfNeeded];
    } @catch (NSException *e) {}
}

static void XPApplyScale(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ XPApplyScale(); });
        return;
    }
    @try {
        BOOL allowed = XPScaleAllowed();
        NSInteger percent = allowed
            ? [XPPreferences.sharedPreferences
                  appSizePercentForBundleID:NSBundle.mainBundle.bundleIdentifier]
            : 100;
        NSMutableSet<UIWindow *> *windows = [NSMutableSet set];
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                [windows addObject:w];
        }
        for (UIWindow *w in windows) XPApplyScaleToWindow(w, percent);
    } @catch (NSException *e) {}
}

static void XPApplyScaleDelayed(void) {
    XPApplyScale();
    // Scene/cửa sổ CarPlay thường dựng xong sau vài nhịp; áp lại vài
    // lần ngắn để chắc chắn, không chạy vòng lặp thường trực.
    for (NSNumber *delay in @[@0.3, @1.0, @2.5]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{ XPApplyScale(); });
    }
}

// ---------- YouTube giao diện rộng như iPad (chỉ trên màn xe) ----------
static BOOL XPWideActive(void) {
    if (!XPIsYoutube()) return NO;
    // YouTube hỏi idiom/size class rất thường xuyên: đệm kết quả 1 giây.
    static BOOL cached = NO;
    static NSTimeInterval cachedAt = 0;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - cachedAt < 1.0) return cached;
    cachedAt = now;
    cached = NO;
    @try {
        XPPreferences *prefs = XPPreferences.sharedPreferences;
        if (!prefs.rawEnabled || !prefs.youtubeWide) return NO;
        if (![prefs isBundleIDBridged:XPYoutubeBundleID]) return NO;
        cached = XPHasExternalScreen();
        return cached;
    } @catch (NSException *e) {
        return NO;
    }
}

static UIUserInterfaceIdiom (*XPOrigIdiom)(id, SEL);
static UIUserInterfaceIdiom XPIdiom(id self, SEL _cmd) {
    if (XPWideActive()) return UIUserInterfaceIdiomPad;
    return XPOrigIdiom ? XPOrigIdiom(self, _cmd) : UIUserInterfaceIdiomPhone;
}
static UIUserInterfaceSizeClass (*XPOrigHSizeClass)(id, SEL);
static UIUserInterfaceSizeClass XPHSizeClass(id self, SEL _cmd) {
    if (XPWideActive()) return UIUserInterfaceSizeClassRegular;
    return XPOrigHSizeClass ? XPOrigHSizeClass(self, _cmd)
                            : UIUserInterfaceSizeClassUnspecified;
}
static UIUserInterfaceSizeClass (*XPOrigVSizeClass)(id, SEL);
static UIUserInterfaceSizeClass XPVSizeClass(id self, SEL _cmd) {
    if (XPWideActive()) return UIUserInterfaceSizeClassRegular;
    return XPOrigVSizeClass ? XPOrigVSizeClass(self, _cmd)
                            : UIUserInterfaceSizeClassUnspecified;
}

static void XPInstallWideHooks(void) {
    if (XPWideHooksInstalled || !XPIsYoutube()) return;
    XPWideHooksInstalled = YES;
    @try {
        Method m = class_getInstanceMethod([UIDevice class],
                                           @selector(userInterfaceIdiom));
        if (m) XPOrigIdiom = (void *)method_setImplementation(m, (IMP)XPIdiom);
        m = class_getInstanceMethod([UITraitCollection class],
                                    @selector(horizontalSizeClass));
        if (m) XPOrigHSizeClass = (void *)method_setImplementation(m, (IMP)XPHSizeClass);
        m = class_getInstanceMethod([UITraitCollection class],
                                    @selector(verticalSizeClass));
        if (m) XPOrigVSizeClass = (void *)method_setImplementation(m, (IMP)XPVSizeClass);
    } @catch (NSException *e) {}
}

static void XPPrefsChanged(CFNotificationCenterRef center, void *observer,
                           CFStringRef name, const void *object,
                           CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [XPPreferences.sharedPreferences reload];
        // Người dùng vừa bật app này lên xe / bật giao diện rộng:
        // cài hook nếu chưa có, rồi áp tỉ lệ ngay.
        [XPAppScale installIfNeeded];
        XPApplyScaleDelayed();
    });
}

@implementation XPAppScale

+ (void)installIfNeeded {
    @try {
        NSString *bid = NSBundle.mainBundle.bundleIdentifier;
        if (!bid.length) return;
        if ([bid isEqualToString:@"com.apple.springboard"] ||
            [bid isEqualToString:@"com.apple.CarPlayApp"] ||
            [bid isEqualToString:XPPreferencesDomain]) return;
        if (!XPScaleAllowed() && !XPIsYoutube()) return;
        XPInstallWideHooks();
        if (XPScaleInstalled) return;
        XPScaleInstalled = YES;
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), NULL, XPPrefsChanged,
            (__bridge CFStringRef)XPPreferencesChangedNotification,
            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        for (NSString *name in @[UISceneDidActivateNotification,
                                 UISceneWillEnterForegroundNotification,
                                 UIWindowDidBecomeKeyNotification,
                                 UIScreenDidConnectNotification,
                                 UIApplicationDidBecomeActiveNotification]) {
            [nc addObserverForName:name object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *note) {
                            XPApplyScaleDelayed();
                        }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ XPApplyScaleDelayed(); });
    } @catch (NSException *e) {}
}

@end
