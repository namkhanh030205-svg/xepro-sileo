#import "XPRootListController.h"
#import "../Sources/XPPreferences.h"
#import "../Sources/XPLicense.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

@interface XPRootListController () <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic) BOOL pickingQRImage;
@end

@implementation XPRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specs = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
        // Dòng trạng thái bản quyền ngay trên ô nhập key.
        PSSpecifier *status = [PSSpecifier preferenceSpecifierNamed:XPLicense.currentInfo.statusText
            target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
        [status setProperty:XPLicense.deviceCode forKey:@"label"];
        NSUInteger idx = NSNotFound;
        for (NSUInteger i = 0; i < specs.count; i++) {
            if ([[specs[i] propertyForKey:@"key"] isEqualToString:@"licenseKey"]) { idx = i; break; }
        }
        if (idx != NSNotFound) [specs insertObject:status atIndex:idx];
        _specifiers = specs;
    }
    return _specifiers;
}

- (void)openCarPlaySettings {
    // Đang ở trong app Cài đặt: mở thẳng Cài đặt chung → CarPlay.
    NSArray *urls = @[@"App-prefs:root=General&path=CARPLAY",
                      @"prefs:root=General&path=CARPLAY",
                      @"App-Prefs:root=General&path=CARPLAY"];
    __block void (^tryNext)(NSUInteger);
    void (^attempt)(NSUInteger) = ^(NSUInteger i) {
        if (i >= urls.count) return;
        NSURL *url = [NSURL URLWithString:urls[i]];
        if (!url) { tryNext(i + 1); return; }
        [[UIApplication sharedApplication] openURL:url options:@{}
            completionHandler:^(BOOL ok) {
                if (!ok) dispatch_async(dispatch_get_main_queue(),
                                        ^{ tryNext(i + 1); });
            }];
    };
    tryNext = attempt;
    attempt(0);
}

- (void)resetBubblePosition {
    [XPPreferences.sharedPreferences resetBubblePosition];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)XPPreferencesChangedNotification,
                                         NULL, NULL, YES);

    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:@"XePro"
                                            message:@"Đã đặt lại vị trí bong bóng tốc độ."
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)chooseQRImage { self.pickingQRImage = YES; [self presentImagePicker]; }
- (void)chooseWallpaperImage { self.pickingQRImage = NO; [self presentImagePicker]; }
- (void)presentImagePicker {
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary *)info {
    [picker dismissViewControllerAnimated:YES completion:nil];
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    if (![image isKindOfClass:[UIImage class]]) return;
    @try {
        CGFloat maxSide = 1280.0;
        CGFloat scale = MIN(1.0, maxSide / MAX(image.size.width, image.size.height));
        CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale);
        UIGraphicsBeginImageContextWithOptions(size, YES, 1.0);
        [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
        UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        NSData *data = UIImageJPEGRepresentation(resized ?: image, 0.7);
        if (!data) return;
        if (self.pickingQRImage) {
            CFPreferencesSetAppValue(CFSTR("qrImageData"),
                (__bridge CFPropertyListRef)data, (__bridge CFStringRef)XPPreferencesDomain);
            CFPreferencesSetAppValue(CFSTR("qrEnabled"),
                (__bridge CFPropertyListRef)@YES, (__bridge CFStringRef)XPPreferencesDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
            [self reloadSpecifiers];
            return;
        }
        CFPreferencesSetAppValue(CFSTR("wallpaperImageData"),
            (__bridge CFPropertyListRef)data, (__bridge CFStringRef)XPPreferencesDomain);
        CFPreferencesSetAppValue(CFSTR("wallpaperStyle"),
            (__bridge CFPropertyListRef)@1, (__bridge CFStringRef)XPPreferencesDomain);
        CFPreferencesSetAppValue(CFSTR("wallpaperEnabled"),
            (__bridge CFPropertyListRef)@YES, (__bridge CFStringRef)XPPreferencesDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
        [self reloadSpecifiers];
    } @catch (NSException *e) {}
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}
@end
