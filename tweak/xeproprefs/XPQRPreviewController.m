#import "XPQRPreviewController.h"
#import "../Sources/XPPreferences.h"
#import "../Sources/XPVietQR.h"
#import <UIKit/UIKit.h>
#import <CoreImage/CoreImage.h>
@implementation XPQRPreviewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"QR nhận tiền";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    NSString *payload = [XPVietQR payloadWithBankBIN:p.qrBankBIN account:p.qrAccount
                                                name:p.qrName amount:p.qrAmount note:p.qrNote];
    UIImageView *iv = [[UIImageView alloc] init];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.backgroundColor = UIColor.whiteColor;
    if (p.qrImageData) { iv.image = [UIImage imageWithData:p.qrImageData]; }
    else if (payload) {
        @try {
            CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
            [f setValue:[payload dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
            [f setValue:@"M" forKey:@"inputCorrectionLevel"];
            CIImage *ci = [f.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(10,10)];
            CGImageRef cg = [[CIContext contextWithOptions:nil] createCGImage:ci fromRect:ci.extent];
            if (cg) { iv.image = [UIImage imageWithCGImage:cg]; CGImageRelease(cg); }
        } @catch (NSException *e) {}
    }
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.text = (payload || p.qrImageData)
        ? [NSString stringWithFormat:@"%@\n%@%@\nQuét thử bằng app ngân hàng để kiểm tra trước khi bật hiện trên màn xe.",
           p.qrName, p.qrAccount,
           p.qrAmount.length ? [NSString stringWithFormat:@" • %@ đ", p.qrAmount] : @""]
        : @"Chưa nhập đủ mã ngân hàng (BIN) và số tài khoản ở trang trước.";
    [self.view addSubview:iv];
    [self.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [iv.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [iv.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:24],
        [iv.widthAnchor constraintEqualToConstant:280],
        [iv.heightAnchor constraintEqualToConstant:280],
        [label.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20],
        [label.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20],
        [label.topAnchor constraintEqualToAnchor:iv.bottomAnchor constant:16],
    ]];
}
@end
