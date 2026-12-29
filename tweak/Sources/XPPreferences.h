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
/// Đợt 1: hình nền / QR nhận tiền / âm chào (mặc định tắt).
@property (nonatomic, readonly) BOOL wallpaperEnabled;
@property (nonatomic, readonly) NSInteger wallpaperStyle; // 0 màu, 1 ảnh
@property (nonatomic, readonly) NSString *wallpaperColorHex;
@property (nonatomic, readonly) CGFloat wallpaperOpacity;
@property (nonatomic, readonly, nullable) NSData *wallpaperImageData;
@property (nonatomic, readonly) BOOL qrEnabled;
@property (nonatomic, readonly) BOOL qrShowOnConnect;
@property (nonatomic, readonly) NSString *qrBankBIN;
@property (nonatomic, readonly) NSString *qrAccount;
@property (nonatomic, readonly) NSString *qrName;
@property (nonatomic, readonly) NSString *qrAmount;
@property (nonatomic, readonly) NSString *qrNote;
@property (nonatomic, readonly, nullable) NSData *qrImageData;
@property (nonatomic, readonly) BOOL greetingEnabled;
@property (nonatomic, readonly) NSString *greetingConnectText;
@property (nonatomic, readonly) NSString *greetingDisconnectText;
@property (nonatomic, readonly) BOOL gridHideNames;
@property (nonatomic, readonly) NSInteger gridColumns;
@property (nonatomic, readonly) NSInteger gridRows;
@property (nonatomic, readonly) CGFloat greetingVolume;
@property (nonatomic, readonly) BOOL splitEnabled;
@property (nonatomic, readonly) BOOL telexEnabled;
@property (nonatomic, readonly) BOOL mouseEnabled;
@property (nonatomic, readonly) NSString *licenseKey;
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
