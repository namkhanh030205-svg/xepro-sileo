#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface XPSpeedBubbleView : UIView

/// Called with the normalized center (0...1) after the user finishes dragging.
@property (nonatomic, copy, nullable) void (^didFinishDragging)(CGPoint normalizedCenter);

- (void)updateSpeedKmh:(double)speedKmh speedLimit:(NSInteger)speedLimit warnOverspeed:(BOOL)warnOverspeed;
- (void)applySize:(CGFloat)size inBounds:(CGRect)bounds normalizedCenter:(CGPoint)normalizedCenter;
- (void)clampInsideBounds:(CGRect)bounds;

@end

NS_ASSUME_NONNULL_END
