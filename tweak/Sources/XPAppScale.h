#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Chỉnh tỉ lệ hiển thị riêng từng app khi app mở trên màn hình xe
/// (màn hình ngoài/CarPlay), áp dụng ngay qua Darwin notification,
/// không cần respring. Chỉ chạy trong tiến trình app được chọn đưa
/// lên xe; app khác nạp tweak sẽ thoát ngay ở constructor.
@interface XPAppScale : NSObject
+ (void)installIfNeeded;
@end

NS_ASSUME_NONNULL_END
