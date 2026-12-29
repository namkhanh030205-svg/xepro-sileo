#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Trạng thái bản quyền XePro (xác minh offline bằng chữ ký ECDSA P-256).
typedef NS_ENUM(NSInteger, XPLicenseStatus) {
    XPLicenseStatusNone = 0,       // chưa có key, chưa dùng thử (hoặc đã hết hẳn)
    XPLicenseStatusTrial,          // đang dùng thử 7 ngày
    XPLicenseStatusActive,         // key hợp lệ còn hạn
    XPLicenseStatusGrace,          // hết hạn nhưng còn 3 ngày ân hạn
    XPLicenseStatusExpired,        // key/dùng thử đã hết hạn quá ân hạn
    XPLicenseStatusInvalid,        // key sai chữ ký / sai thiết bị
};

@interface XPLicenseInfo : NSObject
@property (nonatomic, readonly) XPLicenseStatus status;
@property (nonatomic, readonly) NSInteger plan; // 1 = 1 năm, 2 = vĩnh viễn, 0 = không
@property (nonatomic, readonly, nullable) NSDate *expiryDate;
@property (nonatomic, readonly, nullable) NSString *serial;
@property (nonatomic, readonly) BOOL deviceBound;
/// YES khi được phép chạy tính năng (dùng thử / còn hạn / ân hạn).
@property (nonatomic, readonly) BOOL allowsUse;
/// Mô tả tiếng Việt để hiển thị.
@property (nonatomic, readonly) NSString *statusText;
@end

@interface XPLicense : NSObject
/// Mã thiết bị hiển thị cho khách gửi người bán (lưu trong prefs, ổn định).
+ (NSString *)deviceCode;
/// Ghi mã thiết bị từ app (hash identifierForVendor) nếu chưa có.
+ (void)ensureDeviceCodeWithSeed:(nullable NSString *)seed;
/// Kiểm tra một chuỗi key (không lưu). Trả về info; status Invalid nếu sai.
+ (XPLicenseInfo *)validateKey:(NSString *)key;
/// Trạng thái hiện tại từ prefs (key đã lưu + dùng thử). Tự bắt đầu dùng thử
/// lần đầu nếu chưa có gì. Kiểm tra lại chữ ký mỗi lần gọi (cache 60 giây).
+ (XPLicenseInfo *)currentInfo;
/// Lưu key sau khi validateKey cho kết quả Active/Grace. Trả về info.
+ (XPLicenseInfo *)activateWithKey:(NSString *)key;
/// Bắt đầu dùng thử nếu chưa bắt đầu.
+ (void)startTrialIfNeeded;
@end

NS_ASSUME_NONNULL_END
