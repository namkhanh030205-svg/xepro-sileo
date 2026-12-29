#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface XPSpeedBubbleView : UIView
@property (nonatomic, copy, nullable) void (^didFinishDragging)(CGPoint normalizedCenter);
@property (nonatomic, copy, nullable) void (^didDoubleTap)(void);
- (void)updateSpeedKmh:(double)speedKmh speedLimit:(NSInteger)speedLimit warnOverspeed:(BOOL)warnOverspeed;
- (void)configureShape:(NSInteger)shape sizePercent:(CGFloat)percent colorHex:(NSString *)hex
       transparent:(BOOL)transparent opacity:(CGFloat)opacity
       showWarningSign:(BOOL)showWarning showTurn:(BOOL)showTurn
       overspeedThreshold:(NSInteger)threshold overspeedStyle:(NSInteger)style;
- (void)applySize:(CGFloat)size inBounds:(CGRect)bounds normalizedCenter:(CGPoint)normalizedCenter;
- (void)clampInsideBounds:(CGRect)bounds;
@end
NS_ASSUME_NONNULL_END
