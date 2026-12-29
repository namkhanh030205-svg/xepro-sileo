#import <Foundation/Foundation.h>
#import "XPOverlayController.h"
#import "XPAppBridge.h"
#import "XPAppScale.h"
#import "XPDiag.h"

// Plain constructor instead of Logos hooks. Two host processes:
// - SpringBoard: App Bridge eligibility hooks only.
// - CarPlayApp: speed-bubble overlay plus the same eligibility hooks
//   (the launcher list is built there on some iOS versions).
__attribute__((constructor))
static void XeProInit(void) {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
        BOOL isCarPlay = [bundleID isEqualToString:@"com.apple.CarPlayApp"];
        BOOL isSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        BOOL isCarPlayDaemon = [NSProcessInfo.processInfo.processName
            isEqualToString:@"carplayd"];
        if (isCarPlayDaemon) { [XPAppBridge install]; return; }
        if (!isCarPlay && !isSpringBoard) {
            // Tiến trình app thường: chỉ chỉnh tỉ lệ/giao diện rộng
            // nếu app được chọn đưa lên xe, còn lại thoát ngay.
            [XPAppScale installIfNeeded];
            return;
        }
        [XPAppBridge install];
        if (isCarPlay) {
            XPDiagLog(@"CarPlayApp khởi động (kết nối xe)");
            dispatch_async(dispatch_get_main_queue(), ^{
                [XPOverlayController.sharedController start];
            });
        }
    }
}
