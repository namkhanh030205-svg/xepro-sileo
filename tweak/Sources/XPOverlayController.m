#import "XPOverlayController.h"
#import "XPPreferences.h"
#import "XPSpeedBubbleView.h"
#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>

/// Window that only receives touches landing on the bubble itself,
/// so the rest of the CarPlay UI stays fully tappable.
@interface XPOverlayWindow : UIWindow
@property (nonatomic, weak) UIView *touchTarget;
@end

@implementation XPOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.touchTarget || self.touchTarget.hidden) return nil;
    CGPoint targetPoint = [self convertPoint:point toView:self.touchTarget];
    return [self.touchTarget pointInside:targetPoint withEvent:event] ? self.touchTarget : nil;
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

- (void)sceneDidChange:(NSNotification *)notification {
    if ([notification.name isEqualToString:UISceneDidDisconnectNotification]) {
        // Wait for the next CarPlay connection without polling forever
        // once the overlay is up (matters on older devices like iPhone 7).
        [self startSceneTimer];
    }
    [self refreshOverlay];
}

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
    BOOL shouldShow = prefs.enabled && prefs.speedBubbleEnabled;
    UIWindowScene *scene = [self carPlayScene];

    if (!shouldShow || !scene) {
        _window.hidden = YES;
        return;
    }

    if (!_window || _window.windowScene != scene) {
        _window = [[XPOverlayWindow alloc] initWithWindowScene:scene];
        _window.windowLevel = UIWindowLevelAlert + 1;
        _window.backgroundColor = UIColor.clearColor;
        _window.rootViewController = [[UIViewController alloc] init];
        _window.rootViewController.view.backgroundColor = UIColor.clearColor;

        _bubble = [[XPSpeedBubbleView alloc] initWithFrame:CGRectZero];
        __weak typeof(self) weakSelf = self;
        _bubble.didFinishDragging = ^(CGPoint normalizedCenter) {
            [XPPreferences.sharedPreferences saveBubbleCenter:normalizedCenter];
            [weakSelf updateBubbleText];
        };
        [_window.rootViewController.view addSubview:_bubble];
        _window.touchTarget = _bubble;
    }

    _window.frame = scene.coordinateSpace.bounds;
    _window.rootViewController.view.frame = _window.bounds;
    [_bubble applySize:prefs.bubbleSize
              inBounds:_window.bounds
      normalizedCenter:prefs.bubbleCenter];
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
