#import "XPSpeedBubbleView.h"

// Bong bóng tốc độ dạng viên thuốc dọc/ngang viết gốc:
// tốc độ + km/h, biển giới hạn tròn viền đỏ, biển camera + khoảng cách.
@implementation XPSpeedBubbleView {
    UILabel *_speedLabel;
    UILabel *_unitLabel;
    UILabel *_limitLabel;
    UILabel *_cameraLabel;
    UILabel *_distanceLabel;
    CGPoint _dragStartCenter;
    NSInteger _shape;          // 0 dọc, 1 ngang
    CGFloat _sizePercent;
    UIColor *_bgColor;
    BOOL _transparent;
    CGFloat _opacity;
    BOOL _showWarning;
    BOOL _showTurn;
    NSInteger _threshold;
    NSInteger _overspeedStyle; // 0 đổi màu, 1 đổi màu + nhấp nháy
    double _speedKmh;
    NSInteger _speedLimit;
    BOOL _warn;
    NSTimer *_blinkTimer;
    BOOL _blinkOn;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _sizePercent = 100;
    _opacity = 1.0;
    _showWarning = YES;
    _showTurn = YES;
    _bgColor = [UIColor colorWithRed:0x10/255.0 green:0x18/255.0 blue:0x20/255.0 alpha:1];
    _speedKmh = -1;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.35;
    self.layer.shadowRadius = 8;
    self.layer.shadowOffset = CGSizeMake(0, 2);
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Bong bóng tốc độ";

    _speedLabel = [self makeLabel];
    _speedLabel.text = @"--";
    _unitLabel = [self makeLabel];
    _unitLabel.text = @"km/h";
    _unitLabel.textColor = [UIColor colorWithWhite:1 alpha:0.75];
    _limitLabel = [self makeLabel];
    _limitLabel.textColor = UIColor.blackColor;
    _limitLabel.backgroundColor = UIColor.whiteColor;
    _limitLabel.layer.borderColor = UIColor.systemRedColor.CGColor;
    _limitLabel.clipsToBounds = YES;
    _cameraLabel = [self makeLabel];
    _cameraLabel.text = @"📷";
    _cameraLabel.backgroundColor = UIColor.whiteColor;
    _cameraLabel.layer.borderColor = UIColor.systemRedColor.CGColor;
    _cameraLabel.clipsToBounds = YES;
    _distanceLabel = [self makeLabel];
    _distanceLabel.text = @"-- m";

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];
    UITapGestureRecognizer *tap2 = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleDoubleTap)];
    tap2.numberOfTapsRequired = 2;
    [self addGestureRecognizer:tap2];
    [self applyAppearance];
    return self;
}

- (UILabel *)makeLabel {
    UILabel *l = [[UILabel alloc] init];
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = UIColor.whiteColor;
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.45;
    [self addSubview:l];
    return l;
}

- (void)handleDoubleTap {
    if (self.didDoubleTap) self.didDoubleTap();
}

- (UIColor *)colorFromHex:(NSString *)hex {
    unsigned v = 0;
    NSString *h = [[hex ?: @"" stringByReplacingOccurrencesOfString:@"#" withString:@""]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (h.length != 6 || ![[NSScanner scannerWithString:h] scanHexInt:&v]) return nil;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1];
}

- (void)configureShape:(NSInteger)shape sizePercent:(CGFloat)percent colorHex:(NSString *)hex
       transparent:(BOOL)transparent opacity:(CGFloat)opacity
       showWarningSign:(BOOL)showWarning showTurn:(BOOL)showTurn
       overspeedThreshold:(NSInteger)threshold overspeedStyle:(NSInteger)style {
    _shape = shape == 1 ? 1 : 0;
    _sizePercent = MIN(MAX(percent, 50), 150);
    UIColor *c = [self colorFromHex:hex];
    if (c) _bgColor = c;
    _transparent = transparent;
    _opacity = MIN(MAX(opacity, 0.1), 1.0);
    _showWarning = showWarning;
    _showTurn = showTurn;
    _threshold = MIN(MAX(threshold, 0), 20);
    _overspeedStyle = style;
    [self applyAppearance];
    [self refreshTexts];
    [self setNeedsLayout];
}

- (BOOL)isOverspeed {
    return _warn && _speedLimit > 0 && _speedKmh > _speedLimit + _threshold;
}

- (void)applyAppearance {
    BOOL over = [self isOverspeed];
    UIColor *bg = over ? [UIColor colorWithRed:0.55 green:0.05 blue:0.05 alpha:1] : _bgColor;
    CGFloat alpha = _transparent ? 0.12 : _opacity;
    if (over && _overspeedStyle == 1 && _blinkOn) alpha *= 0.45;
    self.backgroundColor = [bg colorWithAlphaComponent:alpha];
    self.layer.borderWidth = over ? 3 : 0;
    self.layer.borderColor = UIColor.systemRedColor.CGColor;
    _speedLabel.textColor = over ? UIColor.systemRedColor : UIColor.whiteColor;
    if (over && _overspeedStyle == 1) {
        if (!_blinkTimer) {
            __weak typeof(self) weak = self;
            _blinkTimer = [NSTimer scheduledTimerWithTimeInterval:0.45 repeats:YES
                block:^(NSTimer *t) {
                    __strong typeof(weak) self2 = weak;
                    if (!self2) { [t invalidate]; return; }
                    self2->_blinkOn = !self2->_blinkOn;
                    [self2 applyAppearance];
                }];
        }
    } else {
        [_blinkTimer invalidate];
        _blinkTimer = nil;
        _blinkOn = NO;
    }
}

- (void)refreshTexts {
    _speedLabel.text = (_speedKmh < 0 || isnan(_speedKmh))
        ? @"--" : [NSString stringWithFormat:@"%ld", (long)lround(_speedKmh)];
    _limitLabel.hidden = !_showWarning || _speedLimit <= 0;
    _limitLabel.text = _speedLimit > 0
        ? [NSString stringWithFormat:@"%ld", (long)_speedLimit] : @"";
    _cameraLabel.hidden = !_showWarning;
    _distanceLabel.hidden = !_showTurn;
    // Chưa có dữ liệu camera/hướng rẽ thật từ app bản đồ: hiện "-- m"
    // thay vì số giả, trừ khi đang chạy thử (overlay đặt tốc độ mẫu).
    if (_distanceLabel.text.length == 0) _distanceLabel.text = @"-- m";
    self.accessibilityValue = _speedLabel.text;
}

- (void)updateSpeedKmh:(double)speedKmh speedLimit:(NSInteger)speedLimit
        warnOverspeed:(BOOL)warnOverspeed {
    _speedKmh = speedKmh;
    _speedLimit = speedLimit;
    _warn = warnOverspeed;
    [self refreshTexts];
    [self applyAppearance];
}

- (CGSize)pillSizeForBase:(CGFloat)base {
    CGFloat scale = _sizePercent / 100.0;
    CGFloat unit = base * 0.72 * scale; // bề ngang viên dọc
    BOOL extra = _showWarning || _showTurn;
    if (_shape == 1) {
        return CGSizeMake(unit * (extra ? 2.9 : 1.7), unit);
    }
    return CGSizeMake(unit, unit * (extra ? 2.9 : 1.7));
}

- (void)applySize:(CGFloat)size inBounds:(CGRect)bounds
        normalizedCenter:(CGPoint)normalizedCenter {
    CGSize pill = [self pillSizeForBase:size];
    CGPoint center;
    if (normalizedCenter.x >= 0 && normalizedCenter.y >= 0) {
        center = CGPointMake(CGRectGetWidth(bounds) * normalizedCenter.x,
                             CGRectGetHeight(bounds) * normalizedCenter.y);
    } else if (!CGRectIsEmpty(self.frame)) {
        center = self.center;
    } else {
        center = CGPointMake(CGRectGetWidth(bounds) - pill.width / 2 - 16,
                             CGRectGetHeight(bounds) - pill.height / 2 - 16);
    }
    self.bounds = CGRectMake(0, 0, pill.width, pill.height);
    self.center = center;
    [self clampInsideBounds:bounds];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    CGFloat unit = MIN(w, h);
    self.layer.cornerRadius = unit / 2;
    BOOL extra = _showWarning || _showTurn;
    _speedLabel.font = [UIFont monospacedDigitSystemFontOfSize:unit * 0.42
                                                        weight:UIFontWeightBold];
    _unitLabel.font = [UIFont systemFontOfSize:unit * 0.17 weight:UIFontWeightSemibold];
    CGFloat badge = unit * 0.58;
    _limitLabel.font = [UIFont monospacedDigitSystemFontOfSize:badge * 0.46
                                                        weight:UIFontWeightBold];
    _limitLabel.layer.borderWidth = MAX(2.5, unit * 0.05);
    _limitLabel.layer.cornerRadius = badge / 2;
    _cameraLabel.font = [UIFont systemFontOfSize:badge * 0.42];
    _cameraLabel.layer.borderWidth = MAX(2.5, unit * 0.05);
    _cameraLabel.layer.cornerRadius = badge / 2;
    _distanceLabel.font = [UIFont monospacedDigitSystemFontOfSize:unit * 0.19
                                                           weight:UIFontWeightSemibold];
    if (_shape == 1) { // ngang: tốc độ | biển giới hạn | camera+khoảng cách
        CGFloat speedW = extra ? w * 0.36 : w;
        _speedLabel.frame = CGRectMake(2, h * 0.10, speedW - 4, h * 0.58);
        _unitLabel.frame = CGRectMake(2, h * 0.66, speedW - 4, h * 0.26);
        _limitLabel.frame = CGRectMake(speedW + (w * 0.30 - badge) / 2,
                                       (h - badge) / 2, badge, badge);
        CGFloat camX = speedW + w * 0.30;
        _cameraLabel.frame = CGRectMake(camX + (w - camX - badge) / 2,
                                        h * 0.06, badge, badge);
        _distanceLabel.frame = CGRectMake(camX, h * 0.70, w - camX, h * 0.26);
    } else { // dọc: tốc độ / biển giới hạn / camera + khoảng cách
        CGFloat speedH = extra ? h * 0.36 : h;
        _speedLabel.frame = CGRectMake(2, speedH * 0.08, w - 4, speedH * 0.62);
        _unitLabel.frame = CGRectMake(2, speedH * 0.70, w - 4, speedH * 0.26);
        _limitLabel.frame = CGRectMake((w - badge) / 2,
                                       speedH + (h * 0.30 - badge) / 2, badge, badge);
        CGFloat camY = speedH + h * 0.30;
        _cameraLabel.frame = CGRectMake((w - badge) / 2, camY + 2, badge, badge);
        _distanceLabel.frame = CGRectMake(2, camY + badge + 2, w - 4, unit * 0.26);
    }
}

- (void)clampInsideBounds:(CGRect)bounds {
    if (CGRectIsEmpty(bounds)) return;
    CGFloat halfW = CGRectGetWidth(self.bounds) / 2;
    CGFloat halfH = CGRectGetHeight(self.bounds) / 2;
    CGPoint center = self.center;
    center.x = MIN(MAX(center.x, halfW + 4), CGRectGetWidth(bounds) - halfW - 4);
    center.y = MIN(MAX(center.y, halfH + 4), CGRectGetHeight(bounds) - halfH - 4);
    self.center = center;
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *container = self.superview;
    if (!container) return;
    if (gesture.state == UIGestureRecognizerStateBegan) _dragStartCenter = self.center;
    CGPoint translation = [gesture translationInView:container];
    self.center = CGPointMake(_dragStartCenter.x + translation.x,
                              _dragStartCenter.y + translation.y);
    [self clampInsideBounds:container.bounds];
    if ((gesture.state == UIGestureRecognizerStateEnded ||
         gesture.state == UIGestureRecognizerStateCancelled) && self.didFinishDragging) {
        CGRect bounds = container.bounds;
        if (!CGRectIsEmpty(bounds)) {
            self.didFinishDragging(CGPointMake(
                self.center.x / CGRectGetWidth(bounds),
                self.center.y / CGRectGetHeight(bounds)));
        }
    }
}

- (void)dealloc {
    [_blinkTimer invalidate];
}

@end
