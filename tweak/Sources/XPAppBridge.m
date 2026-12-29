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


// isHidden: app được chọn -> NO (hiện), app khác -> gốc. TUYỆT ĐỐI không YES
// (bản 0.5.9 hook rộng có thể trả YES cho method ẩn -> mất icon Home).
static BOOL XPIsHiddenHook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"hidden");
    BOOL result = orig ? ((XPBool0)orig)(self, cmd) : NO;
    if (XPShouldBridge(self)) return NO;
    return result;
}

static BOOL XPIsBridgedID(NSString *bid) {
    @try {
        if (![bid isKindOfClass:[NSString class]]) return NO;
        XPPreferences *p = XPPreferences.sharedPreferences;
        return p.enabled && p.appBridgeEnabled && [p isBundleIDBridged:bid];
    } @catch (__unused NSException *e) { return NO; }
}
static NSDictionary *XPInjectEntDict(id dict) {
    NSMutableDictionary *d = [dict isKindOfClass:[NSDictionary class]]
        ? [dict mutableCopy] : [NSMutableDictionary dictionary];
    d[@"CARCapableApp"] = @YES;
    d[@"com.apple.developer.carplay-audio"] = @YES;
    d[@"com.apple.developer.carplay-maps"] = @YES;
    d[@"com.apple.developer.carplay-communication"] = @YES;
    [d removeObjectForKey:@"CARAppHidden"];
    return d;
}
static id XPInjectInfoDict(id info) {
    if (![info isKindOfClass:[NSDictionary class]]) return info;
    @try {
        NSMutableDictionary *d = [info mutableCopy];
        if (!d[@"UIApplicationSceneManifest"]) {
            d[@"UIApplicationSceneManifest"] = @{
                @"UIApplicationSupportsMultipleScenes": @YES,
                @"UISceneConfigurations": @{
                    @"CPTemplateApplicationSceneSessionRoleApplication": @[
                        @{@"UISceneConfigurationName": @"XeProCarPlayScene"}]}};
        }
        return d;
    } @catch (__unused NSException *e) { return info; }
}
// Tìm bundleID + vị trí dict entitlement/info trong các tham số.
static NSString *XPFindBundleID(id a, id b, id c) {
    for (id arg in @[a ?: [NSNull null], b ?: [NSNull null], c ?: [NSNull null]]) {
        if ([arg isKindOfClass:[NSString class]] &&
            [arg containsString:@"."] && XPIsBridgedID(arg)) return arg;
        NSString *bid = XPBundleIDForObject(arg);
        if (bid && XPIsBridgedID(bid)) return bid;
    }
    return nil;
}

static id XPRealDeclaration;
static NSString *XPDescribeDecl(id d) {
    if (!d) return @"nil";
    NSMutableArray *parts=[NSMutableArray array];
    @try {
        unsigned n=0; Ivar *ivs=class_copyIvarList(object_getClass(d),&n);
        for(unsigned i=0;i<n;i++){const char *nm=ivar_getName(ivs[i]); id v=nil;
          @try{v=object_getIvar(d,ivs[i]);}@catch(__unused NSException *e){}
          [parts addObject:[NSString stringWithFormat:@"%s=%@",nm,v?:@"nil"]];}
        free(ivs);
        unsigned pn=0; objc_property_t *ps=class_copyPropertyList(object_getClass(d),&pn);
        for(unsigned i=0;i<pn;i++){const char *nm=property_getName(ps[i]);
          [parts addObject:[NSString stringWithFormat:@"prop:%s",nm]];}
        free(ps);
    } @catch(__unused NSException *e) {}
    return [parts componentsJoinedByString:@"; "];
}
static id XPCloneDeclaration(id real, NSString *bid) {
    if (!real) return nil;
    @try {
        id copy=nil;
        if ([real respondsToSelector:@selector(copyWithZone:)])
            @try{copy=[real copy];}@catch(__unused NSException *e){}
        if (!copy) {
            copy=[[object_getClass(real) alloc] init];
            unsigned n=0; Ivar *ivs=class_copyIvarList(object_getClass(real),&n);
            for(unsigned i=0;i<n;i++){@try{id v=object_getIvar(real,ivs[i]);
                if(v) object_setIvar(copy,ivs[i],v);} @catch(__unused NSException *e){}}
            free(ivs);
        }
        // retarget any ivar/prop holding old bundle id
        unsigned n=0; Ivar *ivs=class_copyIvarList(object_getClass(copy),&n);
        for(unsigned i=0;i<n;i++){@try{id v=object_getIvar(copy,ivs[i]);
            if([v isKindOfClass:[NSString class]] && [v containsString:@"."] &&
               ![v containsString:@"carplay"] && ![v containsString:@"CarPlay"])
                object_setIvar(copy,ivs[i],bid);} @catch(__unused NSException *e){}}
        free(ivs);
        for(NSString *k in @[@"bundleIdentifier",@"applicationIdentifier",@"identifier"])
            @try{[copy setValue:bid forKey:k];}@catch(__unused NSException *e){}
        XPDiagLog(@"declaration: clone declaration thật -> %@ | %@",bid,XPDescribeDecl(copy));
        return copy;
    } @catch(__unused NSException *e){return nil;}
}
static id XPConstructDeclaration(Class cls, NSString *bid) {
    @try {
        id cloned = XPCloneDeclaration(XPRealDeclaration, bid);
        if (cloned) return cloned;
        id decl = [[cls alloc] init];
        if (!decl) return nil;
        NSDictionary *ent = XPInjectEntDict(nil);
        for (NSString *key in @[@"bundleIdentifier", @"applicationIdentifier",
                                @"identifier"])
            @try { [decl setValue:bid forKey:key]; } @catch (__unused NSException *e) {}
        for (NSString *key in @[@"entitlements", @"_entitlements"])
            @try { [decl setValue:ent forKey:key]; } @catch (__unused NSException *e) {}
        XPDiagLog(@"declaration: tự dựng %@ cho %@", NSStringFromClass(cls), bid);
        return decl;
    } @catch (__unused NSException *e) { return nil; }
}
typedef id (*XPObj2)(id, SEL, id, id);
typedef id (*XPObj3)(id, SEL, id, id, id);
static id XPDecl2Hook(id self, SEL cmd, id a, id b) {
    IMP orig = XPOriginalIMP(self, cmd, @"decl2");
    NSString *bid = XPFindBundleID(a, b, nil);
    if (!bid) return orig ? ((XPObj2)orig)(self, cmd, a, b) : nil;
    id a2 = [a isKindOfClass:[NSDictionary class]] ? XPInjectEntDict(a) : a;
    id b2 = [b isKindOfClass:[NSDictionary class]] ? XPInjectEntDict(b) : b;
    id result = orig ? ((XPObj2)orig)(self, cmd, a2, b2) : nil;
    XPDiagLog(@"declaration %@ +%@ (%@) -> %@", NSStringFromClass(self),
              NSStringFromSelector(cmd), bid, result ? @"có" : @"nil");
    if (!result) result = XPConstructDeclaration(self, bid);
    return result;
}
static id XPDecl3Hook(id self, SEL cmd, id a, id b, id c) {
    IMP orig = XPOriginalIMP(self, cmd, @"decl3");
    NSString *bid = XPFindBundleID(a, b, c);
    if (!bid) return orig ? ((XPObj3)orig)(self, cmd, a, b, c) : nil;
    // Tham số dict: cái chứa khóa entitlement/bundle -> entitlement,
    // còn lại coi là info plist. Tiêm cả hai cho chắc, giữ nguyên khóa gốc.
    id args[3] = {a, b, c};
    for (int i = 0; i < 3; i++) {
        if ([args[i] isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *d = [XPInjectEntDict(args[i]) mutableCopy];
            id withScene = XPInjectInfoDict(d);
            args[i] = withScene;
        }
    }
    id result = orig ? ((XPObj3)orig)(self, cmd, args[0], args[1], args[2]) : nil;
    if (result && !XPRealDeclaration) { XPRealDeclaration=result;
        XPDiagLog(@"declaration thật mẫu (%@): %@", bid, XPDescribeDecl(result)); }
    XPDiagLog(@"declaration %@ +%@ (%@) args=[%@,%@,%@] -> %@", NSStringFromClass(self),
              NSStringFromSelector(cmd), bid,
              NSStringFromClass(object_getClass(a)), NSStringFromClass(object_getClass(b)),
              NSStringFromClass(object_getClass(c)), result ? @"có" : @"nil");
    if (!result) result = XPConstructDeclaration(self, bid);
    return result;
}
// -carPlayDeclaration trên application info
static id XPCarPlayDeclarationHook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"cpdecl");
    id result = orig ? ((XPObj0)orig)(self, cmd) : nil;
    @try {
        NSString *bid = XPBundleIDForObject(self);
        XPDiagLogOnce([NSString stringWithFormat:@"cpdecl-%@-%@",
                       NSStringFromClass(object_getClass(self)), bid],
                      @"carPlayDeclaration %@ (%@) -> %@",
                      NSStringFromClass(object_getClass(self)), bid,
                      result ? @"có" : @"nil");
        if (!result && bid && XPIsBridgedID(bid)) {
            Class declCls = NSClassFromString(@"CRCarPlayAppDeclaration");
            SEL sel = NSSelectorFromString(
                @"declarationForBundleIdentifier:info:entitlements:");
            if (declCls && [declCls respondsToSelector:sel]) {
                result = ((XPObj3)objc_msgSend)(declCls, sel, bid,
                    XPInjectInfoDict(@{}), XPInjectEntDict(nil));
            }
            if (!result && declCls) result = XPConstructDeclaration(declCls, bid);
        }
    } @catch (__unused NSException *e) {}
    return result;
}

static id XPDecl1Hook(id self, SEL cmd, id a) {
    IMP orig = XPOriginalIMP(self, cmd, @"decl1");
    NSString *bid = [a isKindOfClass:[NSString class]] ? a : XPBundleIDForObject(a);
    id result = orig ? ((XPObj1)orig)(self, cmd, a) : nil;
    if (result && !XPRealDeclaration) { XPRealDeclaration=result;
        XPDiagLog(@"declaration thật mẫu (%@): %@", bid, XPDescribeDecl(result)); }
    XPDiagLogOnce([NSString stringWithFormat:@"decl1-%@",bid],
        @"declarationForAppProxy (%@) -> %@", bid, result?@"có":@"nil");
    if (!result && bid && XPIsBridgedID(bid))
        result = XPConstructDeclaration(self, bid);
    return result;
}
// CARAppHistory applicationVisibleInCarPlay:withIconProvider:
typedef BOOL (*XPBool2)(id, SEL, id, id);
static BOOL XPVisibleInCarPlayHook(id self, SEL cmd, id a, id b) {
    IMP orig = XPOriginalIMP(self, cmd, @"viscp");
    BOOL result = orig ? ((XPBool2)orig)(self, cmd, a, b) : NO;
    NSString *bid = [a isKindOfClass:[NSString class]] ? a
                                                         : XPBundleIDForObject(a);
    if (bid && XPIsBridgedID(bid)) {
        XPDiagLogOnce([NSString stringWithFormat:@"viscp-%@", bid],
                      @"applicationVisibleInCarPlay YES cho %@", bid);
        return YES;
    }
    return result;
}
static BOOL XPHookClassMethod(Class cls, SEL sel, IMP hook, NSString *kind) {
    @try {
        if (!cls || !sel) return NO;
        Class meta = object_getClass(cls);
        Method m = class_getClassMethod(cls, sel);
        if (!m) return NO;
        unsigned count = 0;
        Method *list = class_copyMethodList(meta, &count);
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
            XPDiagLog(@"=== App Bridge an toàn 0.6.2 trong %@, enabled=%d bridge=%d apps=%@ ===",
                      bid, p.enabled, p.appBridgeEnabled,
                      [p.bridgedBundleIDs.allObjects componentsJoinedByString:@","]);
            NSUInteger hooked = 0;
            NSArray<NSString *> *infoClasses = @[@"FBApplicationInfo",
                @"FBSApplicationInfo", @"CARApplicationInfo",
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
            // isHidden an toàn + carPlayDeclaration trên info class đích danh
            for (NSString *cname in @[@"CARApplicationInfo", @"SBApplicationInfo",
                                      @"FBApplicationInfo", @"FBSApplicationInfo",
                                      @"SBApplication"]) {
                Class cls = NSClassFromString(cname);
                if (!cls) continue;
                if (XPHookMethod(cls, @selector(isHidden),
                                 (IMP)XPIsHiddenHook, @"hidden")) hooked++;
                if (XPHookMethod(cls, NSSelectorFromString(@"carPlayDeclaration"),
                                 (IMP)XPCarPlayDeclarationHook, @"cpdecl")) hooked++;
            }
            // CRCarPlayAppDeclaration: chỉ method của chính class này
            Class declCls = NSClassFromString(@"CRCarPlayAppDeclaration");
            if (declCls) {
                unsigned mc = 0;
                Method *methods = class_copyMethodList(object_getClass(declCls), &mc);
                for (unsigned j = 0; j < mc; j++) {
                    SEL sel = method_getName(methods[j]);
                    NSString *sname = NSStringFromSelector(sel);
                    if (![sname.lowercaseString containsString:@"declaration"]) continue;
                    unsigned nargs = method_getNumberOfArguments(methods[j]) - 2;
                    XPDiagLog(@"  CRCarPlayAppDeclaration +%s args=%u",
                              sel_getName(sel), nargs);
                    if (nargs == 1 && XPHookClassMethod(declCls, sel,
                            (IMP)XPDecl1Hook, @"decl1")) hooked++;
                    else if (nargs == 3 && XPHookClassMethod(declCls, sel,
                            (IMP)XPDecl3Hook, @"decl3")) hooked++;
                    else if (nargs == 2 && XPHookClassMethod(declCls, sel,
                            (IMP)XPDecl2Hook, @"decl2")) hooked++;
                }
                free(methods);
            } else XPDiagLog(@"không thấy CRCarPlayAppDeclaration trong tiến trình này");
            // CARAppHistory visible gate
            Class histCls = NSClassFromString(@"CARAppHistory");
            if (histCls) {
                for (NSString *s in @[@"applicationVisibleInCarPlay:withIconProvider:",
                                      @"isApplicationVisibleInCarPlay:withIconProvider:"]) {
                    SEL sel = NSSelectorFromString(s);
                    if (XPHookClassMethod(histCls, sel,
                            (IMP)XPVisibleInCarPlayHook, @"viscp")) hooked++;
                    if (XPHookMethod(histCls, sel,
                            (IMP)XPVisibleInCarPlayHook, @"viscp")) hooked++;
                }
            }

            // Prefs tùy chỉnh CarPlay: gỡ app đã chọn khỏi danh sách ẩn
            for (NSString *dom in @[@"com.apple.CarPlayApp",@"com.apple.carplay",
                                    @"com.apple.CarPlay",@"com.apple.carkit"]) {
                @try {
                    CFArrayRef keys = CFPreferencesCopyKeyList((__bridge CFStringRef)dom,
                        kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
                    if (!keys) continue;
                    for (NSString *k in (__bridge NSArray *)keys) {
                        NSString *lk=k.lowercaseString;
                        if (![lk containsString:@"hidden"] && ![lk containsString:@"custom"] &&
                            ![lk containsString:@"order"] && ![lk containsString:@"icon"]) continue;
                        id v=(__bridge_transfer id)CFPreferencesCopyAppValue(
                            (__bridge CFStringRef)k,(__bridge CFStringRef)dom);
                        XPDiagLog(@"carplay prefs %@ %@ = %@",dom,k,v);
                        if ([v isKindOfClass:[NSArray class]] && [lk containsString:@"hidden"]) {
                            NSMutableArray *m=[v mutableCopy]; BOOL changed=NO;
                            for (id item in [m copy]) if ([item isKindOfClass:[NSString class]] &&
                                XPIsBridgedID(item)) { [m removeObject:item]; changed=YES; }
                            if (changed) { CFPreferencesSetAppValue((__bridge CFStringRef)k,
                                (__bridge CFPropertyListRef)m,(__bridge CFStringRef)dom);
                                CFPreferencesAppSynchronize((__bridge CFStringRef)dom);
                                XPDiagLog(@"đã gỡ app chọn khỏi %@ %@",dom,k); }
                        }
                    }
                    CFRelease(keys);
                } @catch (__unused NSException *e) {}
            }
            // Liệt kê method CARApplicationInfo để tìm nguồn lưới
            Class cai = NSClassFromString(@"CARApplicationInfo");
            if (cai) {
                unsigned mc=0; Method *ms=class_copyMethodList(object_getClass(cai),&mc);
                for(unsigned j=0;j<mc;j++) XPDiagLog(@"  CARApplicationInfo +%s",sel_getName(method_getName(ms[j])));
                free(ms);
                SEL rk=NSSelectorFromString(@"requiredEntitlementKeys");
                Class dc=NSClassFromString(@"CRCarPlayAppDeclaration");
                if (dc && [dc respondsToSelector:rk])
                    XPDiagLog(@"requiredEntitlementKeys = %@",
                        ((id(*)(id,SEL))objc_msgSend)(dc,rk));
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
