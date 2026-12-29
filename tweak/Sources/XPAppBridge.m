#import "XPAppBridge.h"
#import "XPPreferences.h"
#import "XPDiag.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <Security/Security.h>

// App Bridge đa lớp (viết gốc):
// 1) Quét runtime mọi class/method liên quan CarPlay trong tiến trình
//    (SpringBoard / CarPlayApp / carplayd), ghi chẩn đoán, hook các
//    getter đủ-điều-kiện trả BOOL (0 hoặc 1 tham số).
// 2) Tiêm entitlement CarPlay vào đối tượng thông tin app
//    (FBApplicationInfo/SBApplicationInfo/LSApplicationProxy/Record):
//    entitlements dict, valueForEntitlement:, hasEntitlement:...
// 3) Chặn SecTaskCopyValueForEntitlement: app được chọn -> có
//    CARCapableApp + entitlement hạng mục CarPlay.
// Mọi hook chỉ đổi kết quả cho app người dùng đã chọn; app khác giữ nguyên.

static NSMutableDictionary<NSString *, NSValue *> *XPOrig; // "Class|sel|kind" -> IMP
static BOOL XPIsCarPlayAppProcess;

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
    if ([object isKindOfClass:[NSString class]])
        return [(NSString *)object containsString:@"."] ? object : nil;
    if (!object || object == (id)object_getClass(object)) return nil;
    for (NSString *name in @[@"bundleIdentifier", @"applicationIdentifier",
                             @"bundleID", @"identifier"]) {
        SEL sel = NSSelectorFromString(name);
        if ([object respondsToSelector:sel]) {
            @try {
                id v = ((id (*)(id, SEL))objc_msgSend)(object, sel);
                if ([v isKindOfClass:[NSString class]] && [v length] > 3 &&
                    [v containsString:@"."])
                    return v;
            } @catch (__unused NSException *e) {}
        }
    }
    // SBApplication giữ FBApplicationInfo ở appInfo/info
    for (NSString *name in @[@"appInfo", @"info", @"applicationInfo"]) {
        SEL sel = NSSelectorFromString(name);
        if ([object respondsToSelector:sel]) {
            @try {
                id info = ((id (*)(id, SEL))objc_msgSend)(object, sel);
                NSString *bid = info && info != object ? XPBundleIDForObject(info) : nil;
                if (bid) return bid;
            } @catch (__unused NSException *e) {}
        }
    }
    return nil;
}

static BOOL XPShouldBridge(id object) {
    XPPreferences *p = XPPreferences.sharedPreferences;
    if (!p.enabled || !p.appBridgeEnabled) return NO;
    NSString *bid = XPBundleIDForObject(object);
    return bid && [p isBundleIDBridged:bid];
}

static BOOL XPIsCarPlayEntitlementKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    NSString *k = key.lowercaseString;
    return [k isEqualToString:@"carcapableapp"] ||
           [k hasPrefix:@"com.apple.developer.carplay"] ||
           [k isEqualToString:@"com.apple.private.carplay"] ||
           [k containsString:@"carplay-audio"] || [k containsString:@"carplay-maps"];
}
static NSDictionary *XPInjectedEntitlements(void) {
    return @{@"CARCapableApp": @YES,
             @"com.apple.developer.carplay-audio": @YES,
             @"com.apple.developer.carplay-maps": @YES,
             @"com.apple.developer.carplay-communication": @YES};
}

// ---- Hook BOOL 0 tham số ----
typedef BOOL (*XPBool0)(id, SEL);
static BOOL XPBool0Hook(id self, SEL cmd) {
    NSString *name = NSStringFromSelector(cmd).lowercaseString;
    BOOL hiddenStyle = [name containsString:@"hidden"] || [name containsString:@"hide"];
    if (XPShouldBridge(self)) {
        XPDiagLogOnce([NSString stringWithFormat:@"hit0-%@-%@",
                       NSStringFromClass(object_getClass(self)), name],
                      @"eligibility YES: %@ -%@ (%@)",
                      NSStringFromClass(object_getClass(self)),
                      NSStringFromSelector(cmd), XPBundleIDForObject(self));
        return hiddenStyle ? NO : YES;
    }
    IMP orig = XPOriginalIMP(self, cmd, @"b0");
    return orig ? ((XPBool0)orig)(self, cmd) : NO;
}
// ---- Hook BOOL 1 tham số object ----
typedef BOOL (*XPBool1)(id, SEL, id);
static BOOL XPBool1Hook(id self, SEL cmd, id arg) {
    if (XPShouldBridge(arg) || XPShouldBridge(self)) {
        XPDiagLogOnce([NSString stringWithFormat:@"hit1-%@-%@",
                       NSStringFromClass(object_getClass(self)),
                       NSStringFromSelector(cmd)],
                      @"eligibility YES: %@ -%@ arg=%@",
                      NSStringFromClass(object_getClass(self)),
                      NSStringFromSelector(cmd),
                      XPBundleIDForObject(arg) ?: XPBundleIDForObject(self));
        return YES;
    }
    IMP orig = XPOriginalIMP(self, cmd, @"b1");
    return orig ? ((XPBool1)orig)(self, cmd, arg) : NO;
}
// ---- Hook entitlements dict ----
typedef id (*XPObj0)(id, SEL);
static id XPEntitlementsHook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"ent");
    id result = orig ? ((XPObj0)orig)(self, cmd) : nil;
    if (XPShouldBridge(self)) {
        NSMutableDictionary *d = [result isKindOfClass:[NSDictionary class]]
            ? [result mutableCopy] : [NSMutableDictionary dictionary];
        [d addEntriesFromDictionary:XPInjectedEntitlements()];
        [d removeObjectForKey:@"CARAppHidden"];
        XPDiagLogOnce([NSString stringWithFormat:@"ent-%@",
                       NSStringFromClass(object_getClass(self))],
                      @"tiêm entitlement CarPlay qua %@ -%@ (%@)",
                      NSStringFromClass(object_getClass(self)),
                      NSStringFromSelector(cmd), XPBundleIDForObject(self));
        return d;
    }
    return result;
}
// ---- Hook valueForEntitlement: / hasEntitlement: ----
typedef id (*XPObj1)(id, SEL, id);
static id XPEntValueHook(id self, SEL cmd, id key) {
    if (XPShouldBridge(self) && XPIsCarPlayEntitlementKey(key)) {
        XPDiagLogOnce([NSString stringWithFormat:@"entv-%@-%@",
                       NSStringFromClass(object_getClass(self)), key],
                      @"entitlement %@ = YES cho %@ (%@)", key,
                      NSStringFromClass(object_getClass(self)),
                      XPBundleIDForObject(self));
        return @YES;
    }
    if (XPShouldBridge(self) && [key isKindOfClass:[NSString class]] &&
        [key isEqualToString:@"CARAppHidden"])
        return @NO;
    IMP orig = XPOriginalIMP(self, cmd, @"entv");
    return orig ? ((XPObj1)orig)(self, cmd, key) : nil;
}
static BOOL XPHasEntHook(id self, SEL cmd, id key) {
    if (XPShouldBridge(self) && XPIsCarPlayEntitlementKey(key)) return YES;
    IMP orig = XPOriginalIMP(self, cmd, @"hasent");
    return orig ? ((XPBool1)orig)(self, cmd, key) : NO;
}
// ---- Hook tags (SBApplicationInfo) ----
static id XPTagsHook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"tags");
    id result = orig ? ((XPObj0)orig)(self, cmd) : nil;
    if (XPShouldBridge(self)) {
        NSMutableArray *tags = [result isKindOfClass:[NSArray class]]
            ? [result mutableCopy] : [NSMutableArray array];
        for (NSString *t in @[@"carplay", @"CARCapableApp"])
            if (![tags containsObject:t]) [tags addObject:t];
        return tags;
    }
    return result;
}

static BOOL XPHookMethod(Class cls, SEL sel, IMP hook, NSString *kind) {
    Method m = class_getInstanceMethod(cls, sel);
    BOOL isClassMethod = NO;
    if (!m) { m = class_getClassMethod(cls, sel); isClassMethod = YES; }
    if (!m) return NO;
    // Chỉ hook method khai báo trực tiếp trên class này (tránh trùng cha).
    Class owner = isClassMethod ? object_getClass(cls) : cls;
    unsigned count = 0;
    Method *list = class_copyMethodList(owner, &count);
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
}

static BOOL XPNameIsEligibility(NSString *lower) {
    if (![lower containsString:@"carplay"]) return NO;
    for (NSString *w in @[@"enabled", @"capable", @"supports", @"eligible",
                          @"allowed", @"visible", @"hidden", @"hide"])
        if ([lower containsString:w]) return YES;
    return NO;
}

static void XPScanAndHook(void) {
    unsigned classCount = 0;
    Class *classes = objc_copyClassList(&classCount);
    NSUInteger hooked = 0, scanned = 0;
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    NSArray<NSString *> *known = @[@"SBApplication", @"SBApplicationInfo",
        @"FBApplicationInfo", @"LSApplicationProxy", @"LSApplicationRecord",
        @"SBIcon", @"SBApplicationIcon"];
    for (unsigned i = 0; i < classCount; i++) {
        Class cls = classes[i];
        NSString *cname = NSStringFromClass(cls);
        NSString *clower = cname.lowercaseString;
        BOOL interesting = [known containsObject:cname] ||
            [clower containsString:@"carplay"] ||
            [clower hasPrefix:@"car"] || [clower hasPrefix:@"cr"] ||
            [clower containsString:@"applicationinfo"] ||
            [clower containsString:@"apppolicy"];
        if (!interesting) continue;
        scanned++;
        for (int pass = 0; pass < 2; pass++) {
            Class owner = pass == 0 ? cls : object_getClass(cls);
            unsigned mc = 0;
            Method *methods = class_copyMethodList(owner, &mc);
            for (unsigned j = 0; j < mc; j++) {
                SEL sel = method_getName(methods[j]);
                NSString *sname = NSStringFromSelector(sel);
                NSString *slower = sname.lowercaseString;
                if (![slower containsString:@"carplay"] &&
                    ![slower containsString:@"entitlement"]) continue;
                char ret[8] = {0};
                method_getReturnType(methods[j], ret, sizeof(ret));
                unsigned nargs = method_getNumberOfArguments(methods[j]) - 2;
                if (found.count < 120)
                    [found addObject:[NSString stringWithFormat:@"%@%@%@ ret=%c args=%u",
                        pass ? @"+" : @"-", cname, sname, ret[0], nargs]];
                BOOL isBool = (ret[0] == 'B' || ret[0] == 'c');
                if (isBool && XPNameIsEligibility(slower)) {
                    // isHidden chỉ hook trong CarPlayApp (tránh hiện app ẩn ở Home)
                    if ([slower containsString:@"hidden"] && !XPIsCarPlayAppProcess &&
                        ![slower containsString:@"carplay"]) continue;
                    if (nargs == 0 && XPHookMethod(cls, sel, (IMP)XPBool0Hook, @"b0")) hooked++;
                    else if (nargs == 1 && XPHookMethod(cls, sel, (IMP)XPBool1Hook, @"b1")) hooked++;
                }
            }
            free(methods);
        }
        // Entitlement / tags trên class thông tin app
        if ([known containsObject:cname] ||
            [clower containsString:@"applicationinfo"]) {
            for (NSString *s in @[@"entitlements", @"_entitlements",
                                  @"applicationEntitlements"])
                if (XPHookMethod(cls, NSSelectorFromString(s),
                                 (IMP)XPEntitlementsHook, @"ent")) hooked++;
            for (NSString *s in @[@"valueForEntitlement:",
                                  @"entitlementValueForKey:",
                                  @"_valueForEntitlement:",
                                  @"objectForEntitlement:"])
                if (XPHookMethod(cls, NSSelectorFromString(s),
                                 (IMP)XPEntValueHook, @"entv")) hooked++;
            for (NSString *s in @[@"hasEntitlement:", @"boolForEntitlement:",
                                  @"hasEntitlementForKey:"])
                if (XPHookMethod(cls, NSSelectorFromString(s),
                                 (IMP)XPHasEntHook, @"hasent")) hooked++;
            if (XPHookMethod(cls, @selector(tags), (IMP)XPTagsHook, @"tags")) hooked++;
            if (XPIsCarPlayAppProcess &&
                XPHookMethod(cls, @selector(isHidden), (IMP)XPBool0Hook, @"b0")) hooked++;
        }
    }
    free(classes);
    XPDiagLog(@"quét %lu class liên quan, cài %lu hook eligibility/entitlement",
              (unsigned long)scanned, (unsigned long)hooked);
    for (NSString *f in found) XPDiagLog(@"  method: %@", f);
}

// ---- SecTask entitlement (fishhook qua MSHookFunction nếu có) ----
typedef struct __SecTask *SecTaskRef;
static CFStringRef (*XPSecTaskSigningID)(SecTaskRef, CFErrorRef *);
typedef CFTypeRef (*XPSecTaskCopyValue)(SecTaskRef, CFStringRef, CFErrorRef *);
typedef CFDictionaryRef (*XPSecTaskCopyValues)(SecTaskRef, CFArrayRef, CFErrorRef *);
static XPSecTaskCopyValue XPOrigSecTaskValue;
static XPSecTaskCopyValues XPOrigSecTaskValues;
static BOOL XPSecTaskIsBridged(SecTaskRef task) {
    if (!task) return NO;
    XPPreferences *p = XPPreferences.sharedPreferences;
    if (!p.enabled || !p.appBridgeEnabled) return NO;
    CFStringRef sid = XPSecTaskSigningID ? XPSecTaskSigningID(task, NULL) : NULL;
    if (!sid) return NO;
    NSString *bid = (__bridge_transfer NSString *)sid;
    return [p isBundleIDBridged:bid];
}
static CFTypeRef XPSecTaskValueHook(SecTaskRef task, CFStringRef key, CFErrorRef *err) {
    if (XPIsCarPlayEntitlementKey((__bridge NSString *)key) &&
        XPSecTaskIsBridged(task)) {
        XPDiagLogOnce([NSString stringWithFormat:@"sectask-%@", key],
                      @"SecTask entitlement %@ = true", key);
        return CFRetain(kCFBooleanTrue);
    }
    return XPOrigSecTaskValue(task, key, err);
}
static CFDictionaryRef XPSecTaskValuesHook(SecTaskRef task, CFArrayRef keys, CFErrorRef *err) {
    CFDictionaryRef result = XPOrigSecTaskValues(task, keys, err);
    if (!XPSecTaskIsBridged(task)) return result;
    NSMutableDictionary *d = result
        ? [(__bridge NSDictionary *)result mutableCopy]
        : [NSMutableDictionary dictionary];
    if (result) CFRelease(result);
    for (NSString *k in (__bridge NSArray *)keys)
        if (XPIsCarPlayEntitlementKey(k)) d[k] = @YES;
    return CFBridgingRetain(d);
}
static void XPInstallSecTaskHooks(void) {
    void *msHook = dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (!msHook) {
        for (NSString *lib in @[@"/var/jb/usr/lib/libellekit.dylib",
                                @"/usr/lib/libsubstrate.dylib",
                                @"/var/jb/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate"]) {
            void *h = dlopen(lib.UTF8String, RTLD_LAZY);
            if (h && (msHook = dlsym(h, "MSHookFunction"))) break;
        }
    }
    if (!msHook) { XPDiagLog(@"không tìm thấy MSHookFunction, bỏ qua SecTask hook"); return; }
    typedef void (*MSHookFn)(void *, void *, void **);
typedef struct __SecTask *SecTaskRef; // API riêng, tra cứu runtime
static CFStringRef (*XPSecTaskSigningID)(SecTaskRef, CFErrorRef *);
    XPSecTaskSigningID = dlsym(RTLD_DEFAULT, "SecTaskCopySigningIdentifier");
    void *fnValue = dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
    void *fnValues = dlsym(RTLD_DEFAULT, "SecTaskCopyValuesForEntitlements");
    if (!fnValue || !fnValues) { XPDiagLog(@"SecTask: không thấy hàm entitlement"); return; }
    ((MSHookFn)msHook)(fnValue,
                      (void *)XPSecTaskValueHook, (void **)&XPOrigSecTaskValue);
    ((MSHookFn)msHook)(fnValues,
                      (void *)XPSecTaskValuesHook, (void **)&XPOrigSecTaskValues);
    XPDiagLog(@"đã cài SecTask entitlement hook");
}

static void XPAppBridgePrefsChanged(CFNotificationCenterRef c, void *o,
                                    CFStringRef n, const void *obj,
                                    CFDictionaryRef u) {
    [XPPreferences.sharedPreferences reload];
    XPPreferences *p = XPPreferences.sharedPreferences;
    XPDiagLog(@"prefs đổi: enabled=%d bridge=%d apps=%@",
              p.enabled, p.appBridgeEnabled,
              [p.bridgedBundleIDs.allObjects componentsJoinedByString:@","]);
}

@implementation XPAppBridge
+ (void)install {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        XPOrig = [NSMutableDictionary dictionary];
        NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
        XPIsCarPlayAppProcess = [bid isEqualToString:@"com.apple.CarPlayApp"];
        XPPreferences *p = XPPreferences.sharedPreferences;
        XPDiagLog(@"=== App Bridge khởi động trong %@ (%@) iOS %@ ===",
                  NSProcessInfo.processInfo.processName, bid,
                  NSProcessInfo.processInfo.operatingSystemVersionString);
        XPDiagLog(@"enabled=%d (thô %d) bridge=%d allApps=%d apps=%@",
                  p.enabled, p.rawEnabled, p.appBridgeEnabled, p.bridgeAllUserApps,
                  [p.bridgedBundleIDs.allObjects componentsJoinedByString:@","]);
        @try { XPScanAndHook(); }
        @catch (NSException *e) { XPDiagLog(@"lỗi quét hook: %@", e); }
        @try { XPInstallSecTaskHooks(); }
        @catch (NSException *e) { XPDiagLog(@"lỗi SecTask hook: %@", e); }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            (CFNotificationCallback)XPAppBridgePrefsChanged,
            (__bridge CFStringRef)XPPreferencesChangedNotification,
            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}
@end
