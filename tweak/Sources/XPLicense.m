#import "XPLicense.h"
#import "XPPreferences.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>

// Bản quyền XePro: key = payload 11 byte + chữ ký ECDSA P-256 (64 byte),
// mã hóa Crockford base32, tiền tố XEP-. Chỉ khóa CÔNG KHAI nằm trong app;
// khóa riêng do chủ sở hữu giữ ngoài repo, dùng xepro-keygen.py để tạo key.
// Payload: [phiên bản<<4 | gói][hết hạn: ngày từ 2024-01-01, u16 BE, 0=vĩnh viễn]
//          [seri 3 byte][hash mã thiết bị 5 byte, 0=mọi thiết bị]

static const uint8_t XPPublicKey[65] = {
    0x04,0xe2,0x0d,0xb8,0x0b,0x73,0x84,0xa8,0x2a,0xf3,0xbd,0xd8,0x31,0x33,0x44,0x3a,
    0x5b,0xcb,0xa5,0x65,0x01,0x20,0x4a,0x90,0x94,0xcc,0x3b,0xf5,0x78,0x6c,0x29,0x01,
    0xe3,0xfb,0x9e,0xb6,0x3e,0x22,0xac,0xc3,0xcc,0x7a,0x13,0xcd,0x60,0x4d,0x5c,0xf7,
    0x50,0x2c,0x4d,0x4c,0x1f,0x75,0x1a,0xa2,0x98,0x3a,0x82,0x97,0x20,0x54,0x1a,0x8e,
    0x3c,
};
static const double XPTrialSeconds = 7 * 24 * 3600;
static const double XPGraceSeconds = 3 * 24 * 3600;

static id XPReadPref(NSString *key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
        (__bridge CFStringRef)XPPreferencesDomain);
    return v ? (__bridge_transfer id)v : nil;
}
static void XPWritePref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
        (__bridge CFPropertyListRef)value, (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)XPPreferencesChangedNotification, NULL, NULL, YES);
}

// "Hiện tại" chống lùi đồng hồ: không bao giờ nhỏ hơn mốc lớn nhất đã thấy.
static NSDate *XPEffectiveNow(void) {
    double now = [NSDate date].timeIntervalSince1970;
    id seen = XPReadPref(@"licenseLastSeen");
    double last = [seen respondsToSelector:@selector(doubleValue)] ? [seen doubleValue] : 0;
    if (now > last) {
        // Chỉ ghi khi lệch đáng kể để tránh ghi prefs liên tục.
        if (now - last > 3600) XPWritePref(@"licenseLastSeen", @(now));
        return [NSDate dateWithTimeIntervalSince1970:now];
    }
    return [NSDate dateWithTimeIntervalSince1970:last];
}

static NSData *XPSHA256(NSData *data) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}

static NSData *XPBase32Decode(NSString *text) {
    static const char *alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    NSString *t = [[text uppercaseString]
        stringByReplacingOccurrencesOfString:@"-" withString:@""];
    t = [t stringByReplacingOccurrencesOfString:@" " withString:@""];
    t = [t stringByReplacingOccurrencesOfString:@"O" withString:@"0"];
    t = [t stringByReplacingOccurrencesOfString:@"I" withString:@"1"];
    t = [t stringByReplacingOccurrencesOfString:@"L" withString:@"1"];
    if ([t hasPrefix:@"XEP"]) t = [t substringFromIndex:3];
    NSMutableData *out = [NSMutableData data];
    uint32_t buffer = 0;
    int bits = 0;
    for (NSUInteger i = 0; i < t.length; i++) {
        unichar c = [t characterAtIndex:i];
        const char *hit = (c < 128) ? strchr(alphabet, (char)c) : NULL;
        if (!hit) return nil;
        buffer = (buffer << 5) | (uint32_t)(hit - alphabet);
        bits += 5;
        if (bits >= 8) {
            bits -= 8;
            uint8_t byte = (uint8_t)(buffer >> bits);
            [out appendBytes:&byte length:1];
        }
    }
    return out;
}

// Chữ ký thô r||s (64 byte) -> DER cho Security framework.
static NSData *XPDEREncodeInt(const uint8_t *bytes, NSUInteger length) {
    while (length > 1 && bytes[0] == 0) { bytes++; length--; }
    NSMutableData *d = [NSMutableData data];
    uint8_t tag = 0x02;
    [d appendBytes:&tag length:1];
    NSUInteger total = length + ((bytes[0] & 0x80) ? 1 : 0);
    uint8_t len = (uint8_t)total;
    [d appendBytes:&len length:1];
    if (bytes[0] & 0x80) { uint8_t zero = 0; [d appendBytes:&zero length:1]; }
    [d appendBytes:bytes length:length];
    return d;
}
static NSData *XPRawSignatureToDER(NSData *raw) {
    if (raw.length != 64) return nil;
    const uint8_t *b = raw.bytes;
    NSData *r = XPDEREncodeInt(b, 32);
    NSData *s = XPDEREncodeInt(b + 32, 32);
    NSMutableData *d = [NSMutableData data];
    uint8_t header[2] = {0x30, (uint8_t)(r.length + s.length)};
    [d appendBytes:header length:2];
    [d appendData:r];
    [d appendData:s];
    return d;
}

static BOOL XPVerifySignature(NSData *payload, NSData *rawSignature) {
    NSData *der = XPRawSignatureToDER(rawSignature);
    if (!der) return NO;
    NSDictionary *attrs = @{
        (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeECSECPrimeRandom,
        (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPublic,
        (__bridge id)kSecAttrKeySizeInBits: @256,
    };
    CFErrorRef error = NULL;
    SecKeyRef key = SecKeyCreateWithData(
        (__bridge CFDataRef)[NSData dataWithBytes:XPPublicKey length:sizeof(XPPublicKey)],
        (__bridge CFDictionaryRef)attrs, &error);
    if (!key) { if (error) CFRelease(error); return NO; }
    BOOL ok = SecKeyVerifySignature(key,
        kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
        (__bridge CFDataRef)payload, (__bridge CFDataRef)der, &error);
    if (error) CFRelease(error);
    CFRelease(key);
    return ok;
}

@interface XPLicenseInfo ()
@property (nonatomic, readwrite) XPLicenseStatus status;
@property (nonatomic, readwrite) NSInteger plan;
@property (nonatomic, readwrite, nullable) NSDate *expiryDate;
@property (nonatomic, readwrite, nullable) NSString *serial;
@property (nonatomic, readwrite) BOOL deviceBound;
@end

@implementation XPLicenseInfo
- (BOOL)allowsUse {
    return self.status == XPLicenseStatusTrial ||
           self.status == XPLicenseStatusActive ||
           self.status == XPLicenseStatusGrace;
}
- (NSString *)statusText {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"dd/MM/yyyy";
    switch (self.status) {
        case XPLicenseStatusActive:
            if (self.plan == 2) return @"Đã kích hoạt — bản quyền vĩnh viễn";
            return [NSString stringWithFormat:@"Đã kích hoạt — gói 1 năm, hết hạn %@",
                    [fmt stringFromDate:self.expiryDate ?: [NSDate date]]];
        case XPLicenseStatusGrace:
            return @"Bản quyền đã hết hạn — đang trong 3 ngày ân hạn, hãy gia hạn";
        case XPLicenseStatusTrial: {
            id start = XPReadPref(@"trialStart");
            double s = [start respondsToSelector:@selector(doubleValue)] ? [start doubleValue] : 0;
            double left = XPTrialSeconds - (XPEffectiveNow().timeIntervalSince1970 - s);
            return [NSString stringWithFormat:@"Đang dùng thử — còn khoảng %d ngày",
                    MAX(1, (int)ceil(left / 86400.0))];
        }
        case XPLicenseStatusExpired: return @"Đã hết hạn — nhập key để tiếp tục dùng";
        case XPLicenseStatusInvalid: return @"Key không hợp lệ";
        default: return @"Chưa có bản quyền";
    }
}
@end

@implementation XPLicense

+ (NSString *)deviceCode {
    id saved = XPReadPref(@"deviceCode");
    if ([saved isKindOfClass:[NSString class]] && [saved length] > 0) return saved;
    [self ensureDeviceCodeWithSeed:nil];
    saved = XPReadPref(@"deviceCode");
    return [saved isKindOfClass:[NSString class]] ? saved : @"";
}

+ (void)ensureDeviceCodeWithSeed:(NSString *)seed {
    id saved = XPReadPref(@"deviceCode");
    if ([saved isKindOfClass:[NSString class]] && [saved length] > 0) return;
    NSString *source = seed.length ? seed : NSUUID.UUID.UUIDString;
    NSData *hash = XPSHA256([source dataUsingEncoding:NSUTF8StringEncoding]);
    const uint8_t *b = hash.bytes;
    NSMutableString *code = [NSMutableString string];
    for (int i = 0; i < 8; i++) {
        if (i > 0 && i % 2 == 0) [code appendString:@"-"];
        [code appendFormat:@"%02X", b[i]];
    }
    XPWritePref(@"deviceCode", code);
}

+ (XPLicenseInfo *)validateKey:(NSString *)key {
    XPLicenseInfo *info = [[XPLicenseInfo alloc] init];
    info.status = XPLicenseStatusInvalid;
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return info;
    // Trích đoạn key nếu QR/văn bản chứa thêm chữ.
    NSString *text = key;
    NSRange r = [text.uppercaseString rangeOfString:@"XEP-"];
    if (r.location != NSNotFound) {
        NSString *tail = [text substringFromIndex:r.location];
        NSRange stop = [tail rangeOfCharacterFromSet:
            [NSCharacterSet characterSetWithCharactersInString:@" \n\r\t\"'<>"]];
        if (stop.location != NSNotFound) tail = [tail substringToIndex:stop.location];
        text = tail;
    }
    NSData *token = XPBase32Decode(text);
    if (token.length != 75) return info;
    NSData *payload = [token subdataWithRange:NSMakeRange(0, 11)];
    NSData *signature = [token subdataWithRange:NSMakeRange(11, 64)];
    const uint8_t *p = payload.bytes;
    if ((p[0] >> 4) != 1) return info;
    NSInteger plan = p[0] & 0x0F;
    if (plan != 1 && plan != 2) return info;
    if (!XPVerifySignature(payload, signature)) return info;

    info.plan = plan;
    info.serial = [NSString stringWithFormat:@"%02X%02X%02X", p[3], p[4], p[5]];
    static const uint8_t zeros[5] = {0};
    info.deviceBound = memcmp(p + 6, zeros, 5) != 0;
    if (info.deviceBound) {
        NSString *code = [[self deviceCode]
            stringByReplacingOccurrencesOfString:@"-" withString:@""];
        NSData *hash = XPSHA256([code dataUsingEncoding:NSUTF8StringEncoding]);
        if (memcmp(p + 6, hash.bytes, 5) != 0) return info; // key của máy khác
    }
    NSUInteger expiryDays = ((NSUInteger)p[1] << 8) | p[2];
    if (plan == 2 || expiryDays == 0) {
        info.status = XPLicenseStatusActive;
        return info;
    }
    // 2024-01-01 00:00 UTC = 1704067200; hết hạn cuối ngày đó.
    double expiry = 1704067200.0 + (double)expiryDays * 86400.0 + 86399.0;
    info.expiryDate = [NSDate dateWithTimeIntervalSince1970:expiry];
    double now = XPEffectiveNow().timeIntervalSince1970;
    if (now <= expiry) info.status = XPLicenseStatusActive;
    else if (now <= expiry + XPGraceSeconds) info.status = XPLicenseStatusGrace;
    else info.status = XPLicenseStatusExpired;
    return info;
}

+ (void)startTrialIfNeeded {
    id start = XPReadPref(@"trialStart");
    double s = [start respondsToSelector:@selector(doubleValue)] ? [start doubleValue] : 0;
    if (s == 0) XPWritePref(@"trialStart", @(XPEffectiveNow().timeIntervalSince1970));
}

+ (XPLicenseInfo *)currentInfo {
    static XPLicenseInfo *cached;
    static NSDate *cachedAt;
    static NSString *cachedKey;
    id savedKey = XPReadPref(@"licenseKey");
    NSString *key = [savedKey isKindOfClass:[NSString class]] ? savedKey : @"";
    if (cached && [key isEqualToString:cachedKey] &&
        [NSDate date].timeIntervalSince1970 - cachedAt.timeIntervalSince1970 < 60) {
        return cached;
    }
    XPLicenseInfo *info;
    if (key.length > 0) {
        info = [self validateKey:key];
        if (info.status == XPLicenseStatusActive || info.status == XPLicenseStatusGrace) {
            cached = info; cachedAt = [NSDate date]; cachedKey = key;
            return info;
        }
        // Key hết hạn/sai: vẫn cho dùng thử nếu còn, nhưng giữ trạng thái key
        // hết hạn để hiển thị đúng khi dùng thử cũng hết.
        XPLicenseInfo *keyInfo = info;
        info = [self trialInfo];
        if (info.status == XPLicenseStatusExpired ||
            info.status == XPLicenseStatusNone) {
            info = keyInfo.status == XPLicenseStatusExpired ? keyInfo : info;
            if (keyInfo.status == XPLicenseStatusInvalid &&
                info.status == XPLicenseStatusNone) info = keyInfo;
        }
    } else {
        info = [self trialInfo];
    }
    cached = info; cachedAt = [NSDate date]; cachedKey = key;
    return info;
}

+ (XPLicenseInfo *)trialInfo {
    XPLicenseInfo *info = [[XPLicenseInfo alloc] init];
    id start = XPReadPref(@"trialStart");
    double s = [start respondsToSelector:@selector(doubleValue)] ? [start doubleValue] : 0;
    if (s == 0) {
        [self startTrialIfNeeded];
        info.status = XPLicenseStatusTrial;
        return info;
    }
    double now = XPEffectiveNow().timeIntervalSince1970;
    if (now - s < XPTrialSeconds) info.status = XPLicenseStatusTrial;
    else if (now - s < XPTrialSeconds + XPGraceSeconds) info.status = XPLicenseStatusGrace;
    else info.status = XPLicenseStatusExpired;
    return info;
}

+ (XPLicenseInfo *)activateWithKey:(NSString *)key {
    XPLicenseInfo *info = [self validateKey:key];
    if (info.status == XPLicenseStatusActive || info.status == XPLicenseStatusGrace) {
        NSString *text = key;
        NSRange r = [text.uppercaseString rangeOfString:@"XEP-"];
        if (r.location != NSNotFound) {
            NSString *tail = [text substringFromIndex:r.location];
            NSRange stop = [tail rangeOfCharacterFromSet:
                [NSCharacterSet characterSetWithCharactersInString:@" \n\r\t\"'<>"]];
            if (stop.location != NSNotFound) tail = [tail substringToIndex:stop.location];
            text = tail;
        }
        XPWritePref(@"licenseKey", text.uppercaseString);
        // Bản sao dự phòng ngoài prefs (chống mất khi prefs bị xóa lẻ).
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:
            @"Library/Application Support/XePro"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
            withIntermediateDirectories:YES attributes:nil error:nil];
        [text.uppercaseString writeToFile:[dir stringByAppendingPathComponent:@"license.txt"]
            atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return info;
}

@end
