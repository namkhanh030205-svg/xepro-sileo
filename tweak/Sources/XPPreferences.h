#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const XPPreferencesDomain;
extern NSString *const XPPreferencesChangedNotification;

@interface XPPreferences : NSObject

@property (nonatomic, readonly) BOOL enabled;
/// Công tắc tổng thô (chưa xét bản quyền) để hiển thị trong app.
@property (nonatomic, readonly) BOOL rawEnabled;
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
@property (nonatomic, readonly) BOOL voiceEnabled;
@property (nonatomic, readonly) BOOL voiceHeySiri;
@property (nonatomic, readonly) BOOL voiceSteering;
@property (nonatomic, readonly) BOOL voiceAI;
@property (nonatomic, readonly) BOOL voiceReading;
@property (nonatomic, readonly) BOOL splitRemember;
@property (nonatomic, readonly) BOOL splitOpenDoubleTap;
@property (nonatomic, readonly) BOOL splitOpenHold;
@property (nonatomic, readonly) BOOL splitFloatingButton;
@property (nonatomic, readonly) NSString *splitFavorite2;
@property (nonatomic, readonly) NSString *splitFavorite3;
@property (nonatomic, readonly) CGFloat splitRatio;
@property (nonatomic, readonly) NSInteger bubbleShape;
@property (nonatomic, readonly) CGFloat bubbleSizePercent;
@property (nonatomic, readonly) NSString *bubbleColorHex;
@property (nonatomic, readonly) BOOL bubbleShowWarningSign;
@property (nonatomic, readonly) BOOL bubbleShowTurn;
@property (nonatomic, readonly) BOOL bubbleTransparent;
@property (nonatomic, readonly) CGFloat bubbleOpacity;
@property (nonatomic, readonly) BOOL bubbleAutoRun;
@property (nonatomic, readonly) BOOL bubbleAutoClose;
@property (nonatomic, readonly) NSString *speedSource;
@property (nonatomic, readonly) NSInteger overspeedThreshold;
@property (nonatomic, readonly) NSInteger overspeedStyle;
@property (nonatomic, readonly) double bubbleTestUntil;
@property (nonatomic, readonly) NSString *language;
@property (nonatomic, readonly) BOOL gridPreviewWide;
@property (nonatomic, readonly) NSInteger gridIconSize;
@property (nonatomic, readonly) double gridApplyStamp;
@property (nonatomic, readonly) BOOL greetScreenEnabled;
@property (nonatomic, readonly) BOOL greetPersonal;
@property (nonatomic, readonly) NSString *greetName;
@property (nonatomic, readonly) NSString *greetScreenText;
@property (nonatomic, readonly) BOOL greetStartupSound;
@property (nonatomic, readonly) BOOL greetSpeak;
@property (nonatomic, readonly) NSString *greetVoiceSource;
@property (nonatomic, readonly) NSString *greetVoiceStyle;
@property (nonatomic, readonly, nullable) NSData *greetAudioData;
@property (nonatomic, readonly, nullable) NSData *lenXeAudioData;
@property (nonatomic, readonly, nullable) NSData *xuongXeAudioData;
@property (nonatomic, readonly) NSString *lenXeAudioName;
@property (nonatomic, readonly) NSString *xuongXeAudioName;
/// Normalized center (0...1). x < 0 means "not set yet".
@property (nonatomic, readonly) CGPoint bubbleCenter;

+ (instancetype)sharedPreferences;
- (void)reload;
- (void)saveBubbleCenter:(CGPoint)normalizedCenter;
- (void)resetBubblePosition;
/// YES when App Bridge should make this bundle ID CarPlay-eligible.
- (BOOL)isBundleIDBridged:(NSString *)bundleID;
/// Tỉ lệ hiển thị riêng từng app trên màn xe (40-120, mặc định 100).
- (NSInteger)appSizePercentForBundleID:(NSString *)bundleID;
/// YouTube: giao diện rộng như iPad trên màn xe.
@property (nonatomic, readonly) BOOL youtubeWide;
- (id)rawValueForKey:(NSString *)key;

@end

NS_ASSUME_NONNULL_END
