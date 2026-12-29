#import "XPAppBridge.h"
#import "XPPreferences.h"
#import "XPDiag.h"
#import <objc/runtime.h>
#import <objc/message.h>

// App Bridge AN TOÀN (0.6.0): chỉ hook đích danh trên class thông tin app
// đã biết. KHÔNG quét runtime, KHÔNG SecTask, KHÔNG carplayd, KHÔNG hook
// isHidden/tags — các hook rộng của 0.5.9 có thể làm mất icon ở Home.
// Mọi hook chỉ đổi kết quả cho app người dùng đã chọn; app khác giữ nguyên,
// và mọi đường đều bọc try/catch, lỗi thì trả kết quả gốc.

static NSMutableDictionary<NSString *, NSValue *> *XPOrig;

static IMP XPOriginalIMP(id self, SEL cmd, NSString *kind) {
    Class cls = object_getClass(self);
    while (cls) {
        NSString *key = [NSString stringWithFormat:@"%@|%@|%@",
                         NSStringFromClass(cls), NSStringFromSelector(cmd), kind];
        NSValue *v = XPOrig[key];
        if (v) return (IMP)v.pointerValue;
        cls = class_getSuperclass(cls);
    }
    return NULL;
}

static NSString *XPBundleIDForObject(id object) {
    @try {
        if (!object || object == (id)object_getClass(object)) return nil;
        for (NSString *name in @[@"bundleIdentifier", @"applicationIdentifier"]) {
            SEL sel = NSSelectorFromString(name);
            if ([object respondsToSelector:sel]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(object, sel);
                if ([v isKindOfClass:[NSString class]] && [v length] > 3 &&
                    [v containsString:@"."])
                    return v;
            }
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

static BOOL XPShouldBridge(id object) {
    @try {
        XPPreferences *p = XPPreferences.sharedPreferences;
        if (!p.enabled || !p.appBridgeEnabled) return NO;
        NSString *bid = XPBundleIDForObject(object);
        return bid && [p isBundleIDBridged:bid];
    } @catch (__unused NSException *e) { return NO; }
}

static BOOL XPIsCarPlayEntitlementKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    NSString *k = key.lowercaseString;
    return [k isEqualToString:@"carcapableapp"] ||
           [k hasPrefix:@"com.apple.developer.carplay"];
}

typedef BOOL (*XPBool0)(id, SEL);
static BOOL XPBool0Hook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"b0");
    BOOL result = orig ? ((XPBool0)orig)(self, cmd) : NO;
    if (XPShouldBridge(self)) return YES;
    return result;
}
typedef id (*XPObj0)(id, SEL);
static id XPEntitlementsHook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"ent");
    id result = orig ? ((XPObj0)orig)(self, cmd) : nil;
    @try {
        if (XPShouldBridge(self) &&
            [result isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *d = [result mutableCopy];
            d[@"CARCapableApp"] = @YES;
            d[@"com.apple.developer.carplay-audio"] = @YES;
            d[@"com.apple.developer.carplay-maps"] = @YES;
            d[@"com.apple.developer.carplay-communication"] = @YES;
            return d;
        }
    } @catch (__unused NSException *e) {}
    return result;
}
typedef id (*XPObj1)(id, SEL, id);
static id XPEntValueHook(id self, SEL cmd, id key) {
    if (XPShouldBridge(self) && XPIsCarPlayEntitlementKey(key)) return @YES;
    IMP orig = XPOriginalIMP(self, cmd, @"entv");
    return orig ? ((XPObj1)orig)(self, cmd, key) : nil;
}
typedef BOOL (*XPBool1)(id, SEL, id);
static BOOL XPHasEntHook(id self, SEL cmd, id key) {
    IMP orig = XPOriginalIMP(self, cmd, @"hasent");
    BOOL result = orig ? ((XPBool1)orig)(self, cmd, key) : NO;
    if (XPShouldBridge(self) && XPIsCarPlayEntitlementKey(key)) return YES;
    return result;
}

static BOOL XPHookMethod(Class cls, SEL sel, IMP hook, NSString *kind) {
    @try {
        if (!cls || !sel) return NO;
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) return NO;
        // Chỉ hook method khai báo trực tiếp trên class đích danh.
        unsigned count = 0;
        Method *list = class_copyMethodList(cls, &count);
        BOOL direct = NO;
        for (unsigned i = 0; i < count; i++)
            if (method_getName(list[i]) == sel) { direct = YES; break; }
        free(list);
        if (!direct) return NO;
        NSString *key = [NSString stringWithFormat:@"%@|%@|%@",
                         NSStringFromClass(cls), NSStringFromSelector(sel), kind];
        if (XPOrig[key]) return NO;
        XPOrig[key] = [NSValue valueWithPointer:(void *)method_getImplementation(m)];
        method_setImplementation(m, hook);
        return YES;
    } @catch (__unused NSException *e) { return NO; }
}

static void XPAppBridgePrefsChanged(CFNotificationCenterRef c, void *o,
                                    CFStringRef n, const void *obj,
                                    CFDictionaryRef u) {
    @try { [XPPreferences.sharedPreferences reload]; }
    @catch (__unused NSException *e) {}
}

@implementation XPAppBridge
+ (void)install {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @try {
            XPOrig = [NSMutableDictionary dictionary];
            NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
            // Chỉ SpringBoard + CarPlayApp. Không daemon, không app thường.
            if (![bid isEqualToString:@"com.apple.springboard"] &&
                ![bid isEqualToString:@"com.apple.CarPlayApp"]) return;
            XPPreferences *p = XPPreferences.sharedPreferences;
            XPDiagLog(@"=== App Bridge an toàn 0.6.0 trong %@, enabled=%d bridge=%d apps=%@ ===",
                      bid, p.enabled, p.appBridgeEnabled,
                      [p.bridgedBundleIDs.allObjects componentsJoinedByString:@","]);
            NSUInteger hooked = 0;
            NSArray<NSString *> *infoClasses = @[@"FBApplicationInfo",
                @"SBApplicationInfo", @"LSApplicationProxy", @"LSApplicationRecord"];
            for (NSString *cname in infoClasses) {
                Class cls = NSClassFromString(cname);
                if (!cls) continue;
                for (NSString *s in @[@"entitlements"])
                    if (XPHookMethod(cls, NSSelectorFromString(s),
                                     (IMP)XPEntitlementsHook, @"ent")) hooked++;
                for (NSString *s in @[@"valueForEntitlement:"])
                    if (XPHookMethod(cls, NSSelectorFromString(s),
                                     (IMP)XPEntValueHook, @"entv")) hooked++;
                for (NSString *s in @[@"hasEntitlement:"])
                    if (XPHookMethod(cls, NSSelectorFromString(s),
                                     (IMP)XPHasEntHook, @"hasent")) hooked++;
                for (NSString *s in @[@"isCarPlayEnabled", @"carPlayEnabled",
                                      @"isCarPlayCapable", @"supportsCarPlay"])
                    if (XPHookMethod(cls, NSSelectorFromString(s),
                                     (IMP)XPBool0Hook, @"b0")) hooked++;
            }
            XPDiagLog(@"đã cài %lu hook đích danh (không quét runtime/SecTask/carplayd)",
                      (unsigned long)hooked);
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                (CFNotificationCallback)XPAppBridgePrefsChanged,
                (__bridge CFStringRef)XPPreferencesChangedNotification,
                NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        } @catch (NSException *e) {
            XPDiagLog(@"App Bridge an toàn: bỏ qua do lỗi %@", e);
        }
    });
}
@end
