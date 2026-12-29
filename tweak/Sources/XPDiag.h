#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
/// Ghi nhật ký chẩn đoán: file /var/mobile/Library/XePro/diag.log và
/// bản sao đuôi log trong prefs (khóa diagLogTail) để app đọc được.
void XPDiagLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// Ghi một lần cho mỗi khóa (tránh ngập log khi hook bị gọi liên tục).
void XPDiagLogOnce(NSString *key, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
NSString *XPDiagText(void);
void XPDiagClear(void);
NS_ASSUME_NONNULL_END
