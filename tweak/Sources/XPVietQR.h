#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface XPVietQR : NSObject
+ (nullable NSString *)payloadWithBankBIN:(NSString *)bin account:(NSString *)account name:(NSString *)name amount:(NSString *)amount note:(NSString *)note;
@end
NS_ASSUME_NONNULL_END
