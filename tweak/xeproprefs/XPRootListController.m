#import "XPRootListController.h"
#import "../Sources/XPPreferences.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

@interface XPRootListController () <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
- (void)chooseWallpaperImage {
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
@implementation XPRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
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

- (void)chooseWallpaperImage {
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
