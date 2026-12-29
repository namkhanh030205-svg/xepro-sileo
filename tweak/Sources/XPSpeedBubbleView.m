#import "XPSpeedBubbleView.h"

@implementation XPSpeedBubbleView {
    UILabel *_speedLabel;
    UILabel *_unitLabel;
    UILabel *_limitLabel;
    CGPoint _dragStartCenter;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.82];
    self.layer.borderWidth = 3.0;
    self.layer.borderColor = [UIColor systemGreenColor].CGColor;
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.35;
    self.layer.shadowRadius = 8.0;
    self.layer.shadowOffset = CGSizeMake(0, 2);
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Bong bóng tốc độ";

    _speedLabel = [[UILabel alloc] init];
    _speedLabel.text = @"--";
    _speedLabel.textColor = UIColor.whiteColor;
    _speedLabel.textAlignment = NSTextAlignmentCenter;
    _speedLabel.adjustsFontSizeToFitWidth = YES;
    _speedLabel.minimumScaleFactor = 0.5;
    [self addSubview:_speedLabel];

    _unitLabel = [[UILabel alloc] init];
    _unitLabel.text = @"km/h";
    _unitLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
    _unitLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_unitLabel];

    _limitLabel = [[UILabel alloc] init];
    _limitLabel.textAlignment = NSTextAlignmentCenter;
    _limitLabel.textColor = UIColor.blackColor;
    _limitLabel.backgroundColor = UIColor.whiteColor;
    _limitLabel.layer.borderColor = [UIColor systemRedColor].CGColor;
    _limitLabel.layer.borderWidth = 2.5;
    _limitLabel.clipsToBounds = YES;
    [self addSubview:_limitLabel];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat size = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds));
    self.layer.cornerRadius = size / 2.0;

    _speedLabel.font = [UIFont monospacedDigitSystemFontOfSize:size * 0.38 weight:UIFontWeightBold];
    _speedLabel.frame = CGRectMake(size * 0.08, size * 0.16, size * 0.84, size * 0.44);

    _unitLabel.font = [UIFont systemFontOfSize:size * 0.15 weight:UIFontWeightSemibold];
    _unitLabel.frame = CGRectMake(size * 0.15, size * 0.58, size * 0.70, size * 0.18);

    CGFloat badge = size * 0.34;
    _limitLabel.font = [UIFont monospacedDigitSystemFontOfSize:badge * 0.48 weight:UIFontWeightBold];
    _limitLabel.frame = CGRectMake(size - badge - 2, size - badge - 2, badge, badge);
    _limitLabel.layer.cornerRadius = badge / 2.0;
}

- (void)updateSpeedKmh:(double)speedKmh speedLimit:(NSInteger)speedLimit warnOverspeed:(BOOL)warnOverspeed {
    if (speedKmh < 0 || isnan(speedKmh)) {
        _speedLabel.text = @"--";
    } else {
        _speedLabel.text = [NSString stringWithFormat:@"%ld", (long)lround(speedKmh)];
    }

    _limitLabel.hidden = speedLimit <= 0;
    _limitLabel.text = speedLimit > 0 ? [NSString stringWithFormat:@"%ld", (long)speedLimit] : @"";

    BOOL overspeed = warnOverspeed && speedLimit > 0 && speedKmh > speedLimit;
    self.layer.borderColor = (overspeed ? UIColor.systemRedColor : UIColor.systemGreenColor).CGColor;
    _speedLabel.textColor = overspeed ? UIColor.systemRedColor : UIColor.whiteColor;
    self.accessibilityValue = _speedLabel.text;
}

- (void)applySize:(CGFloat)size inBounds:(CGRect)bounds normalizedCenter:(CGPoint)normalizedCenter {
    CGPoint center;
    if (normalizedCenter.x >= 0 && normalizedCenter.y >= 0) {
        center = CGPointMake(CGRectGetWidth(bounds) * normalizedCenter.x,
                             CGRectGetHeight(bounds) * normalizedCenter.y);
    } else if (!CGRectIsEmpty(self.frame)) {
        center = self.center;
    } else {
        center = CGPointMake(CGRectGetWidth(bounds) - size / 2.0 - 16,
                             CGRectGetHeight(bounds) - size / 2.0 - 16);
    }
    self.bounds = CGRectMake(0, 0, size, size);
    self.center = center;
    [self clampInsideBounds:bounds];
    [self setNeedsLayout];
}

- (void)clampInsideBounds:(CGRect)bounds {
    if (CGRectIsEmpty(bounds)) return;
    CGFloat halfW = CGRectGetWidth(self.bounds) / 2.0;
    CGFloat halfH = CGRectGetHeight(self.bounds) / 2.0;
    CGPoint center = self.center;
    center.x = MIN(MAX(center.x, halfW + 4), CGRectGetWidth(bounds) - halfW - 4);
    center.y = MIN(MAX(center.y, halfH + 4), CGRectGetHeight(bounds) - halfH - 4);
    self.center = center;
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *container = self.superview;
    if (!container) return;

    if (gesture.state == UIGestureRecognizerStateBegan) {
        _dragStartCenter = self.center;
    }
    CGPoint translation = [gesture translationInView:container];
    self.center = CGPointMake(_dragStartCenter.x + translation.x,
                              _dragStartCenter.y + translation.y);
    [self clampInsideBounds:container.bounds];

    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        CGRect bounds = container.bounds;
        if (!CGRectIsEmpty(bounds) && self.didFinishDragging) {
            self.didFinishDragging(CGPointMake(self.center.x / CGRectGetWidth(bounds),
                                               self.center.y / CGRectGetHeight(bounds)));
        }
    }
}

@end
