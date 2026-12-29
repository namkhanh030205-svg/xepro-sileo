#import "XPRootListController.h"
#import "../Sources/XPPreferences.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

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

@end
