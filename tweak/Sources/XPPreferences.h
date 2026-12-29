#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const XPPreferencesDomain;
extern NSString *const XPPreferencesChangedNotification;

@interface XPPreferences : NSObject

@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) BOOL speedBubbleEnabled;
@property (nonatomic, readonly) CGFloat bubbleSize;
@property (nonatomic, readonly) NSInteger speedLimit;
@property (nonatomic, readonly) BOOL warnOverspeed;
/// App Bridge: expose user-chosen apps on the CarPlay launcher.
@property (nonatomic, readonly) BOOL appBridgeEnabled;
/// Bridge every non-Apple app instead of only the listed bundle IDs.
@property (nonatomic, readonly) BOOL bridgeAllUserApps;
/// Bundle IDs the user listed for App Bridge (lowercased).
@property (nonatomic, readonly) NSSet<NSString *> *bridgedBundleIDs;
/// Normalized center (0...1). x < 0 means "not set yet".
@property (nonatomic, readonly) CGPoint bubbleCenter;

+ (instancetype)sharedPreferences;
- (void)reload;
- (void)saveBubbleCenter:(CGPoint)normalizedCenter;
- (void)resetBubblePosition;
/// YES when App Bridge should make this bundle ID CarPlay-eligible.
- (BOOL)isBundleIDBridged:(NSString *)bundleID;

@end

NS_ASSUME_NONNULL_END
