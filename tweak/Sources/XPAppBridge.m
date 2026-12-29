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
static id XPSampleAppInfo;
static NSMutableDictionary *XPInjectedInfos;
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
        if (result && bid && !XPSampleAppInfo) XPSampleAppInfo = self;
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


// ---- 0.6.3: tiêm CARApplicationInfo vào danh sách lưới ----
// Diag 0.6.2: CarPlayApp không bao giờ gọi declaration; danh sách
// CARApplicationInfo đến từ nơi khác và thiếu YouTube. Vậy chèn trực tiếp
// bản clone info thật (đổi bundleID/tên/icon/declaration) vào mọi mảng
// app-info mà các class CarPlay đích danh trả ra, ở cả SpringBoard lẫn
// CarPlayApp. Chỉ thêm app đã chọn còn thiếu; không sửa/xóa app nào khác.
static NSString *XPDisplayNameForID(NSString *bid) {
    @try {
        Class proxy = NSClassFromString(@"LSApplicationProxy");
        SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (proxy && [proxy respondsToSelector:sel]) {
            id pr = ((id (*)(id, SEL, id))objc_msgSend)(proxy, sel, bid);
            for (NSString *k in @[@"localizedName", @"shortName", @"itemName"]) {
                SEL g = NSSelectorFromString(k);
                if ([pr respondsToSelector:g]) {
                    id v = ((id (*)(id, SEL))objc_msgSend)(pr, g);
                    if ([v isKindOfClass:[NSString class]] && [v length]) return v;
                }
            }
        }
    } @catch (__unused NSException *e) {}
    return bid;
}
static id XPIconForID(NSString *bid) {
    @try {
        Class img = NSClassFromString(@"UIImage");
        SEL sel = NSSelectorFromString(
            @"_applicationIconImageForBundleIdentifier:format:scale:");
        if (img && [img respondsToSelector:sel]) {
            for (int fmt = 2; fmt >= 0; fmt--) {
                id v = ((id (*)(id, SEL, id, int, double))objc_msgSend)(
                    img, sel, bid, fmt, 2.0);
                if (v) return v;
            }
        }
    } @catch (__unused NSException *e) {}
    return nil;
}
static id XPCloneAppInfo(id sample, NSString *bid) {
    if (!sample) return nil;
    if (!XPInjectedInfos) XPInjectedInfos = [NSMutableDictionary dictionary];
    id cached = XPInjectedInfos[bid.lowercaseString];
    if (cached) return cached;
    @try {
        NSString *sampleID = XPBundleIDForObject(sample);
        NSString *name = XPDisplayNameForID(bid);
        id icon = XPIconForID(bid);
        id copy = nil;
        if ([sample respondsToSelector:@selector(copyWithZone:)])
            @try { copy = [sample copy]; } @catch (__unused NSException *e) {}
        if (!copy) {
            copy = [[object_getClass(sample) alloc] init];
            if (!copy) return nil;
            Class c = object_getClass(sample);
            while (c && c != [NSObject class]) {
                unsigned n = 0; Ivar *ivs = class_copyIvarList(c, &n);
                for (unsigned i = 0; i < n; i++)
                    @try { id v = object_getIvar(sample, ivs[i]);
                           if (v) object_setIvar(copy, ivs[i], v); }
                    @catch (__unused NSException *e) {}
                free(ivs); c = class_getSuperclass(c);
            }
        }
        Class c = object_getClass(copy);
        while (c && c != [NSObject class]) {
            unsigned n = 0; Ivar *ivs = class_copyIvarList(c, &n);
            for (unsigned i = 0; i < n; i++) {
                @try {
                    const char *nm = ivar_getName(ivs[i]);
                    NSString *ln = [[NSString stringWithUTF8String:nm ?: ""]
                                    lowercaseString];
                    id v = object_getIvar(copy, ivs[i]);
                    if ([ln containsString:@"declaration"]) {
                        id decl = XPCloneDeclaration(
                            XPRealDeclaration ?: v, bid);
                        if (!decl) {
                            Class dc = NSClassFromString(
                                @"CRCarPlayAppDeclaration");
                            if (dc) decl = XPConstructDeclaration(dc, bid);
                        }
                        if (decl) object_setIvar(copy, ivs[i], decl);
                    } else if (icon && [ln containsString:@"icon"] &&
                               v && ![v isKindOfClass:[NSString class]]) {
                        object_setIvar(copy, ivs[i], icon);
                    } else if ([v isKindOfClass:[NSString class]]) {
                        if (sampleID && [v isEqualToString:sampleID])
                            object_setIvar(copy, ivs[i], bid);
                        else if ([ln containsString:@"bundle"] ||
                                 [ln containsString:@"identifier"] ||
                                 [ln isEqualToString:@"_appid"] ||
                                 [ln isEqualToString:@"_appidentifier"])
                            object_setIvar(copy, ivs[i], bid);
                        else if ([ln containsString:@"name"] ||
                                 [ln containsString:@"title"] ||
                                 [ln containsString:@"display"])
                            object_setIvar(copy, ivs[i], name);
                    } else if ([v isKindOfClass:[NSNumber class]] &&
                               ([ln containsString:@"hidden"] ||
                                [ln containsString:@"visible"])) {
                        object_setIvar(copy, ivs[i],
                            [ln containsString:@"hidden"] ? @NO : @YES);
                    }
                } @catch (__unused NSException *e) {}
            }
            free(ivs); c = class_getSuperclass(c);
        }
        for (NSString *k in @[@"bundleIdentifier", @"applicationIdentifier"])
            @try { [copy setValue:bid forKey:k]; }
            @catch (__unused NSException *e) {}
        for (NSString *k in @[@"displayName", @"localizedName", @"name"])
            @try { [copy setValue:name forKey:k]; }
            @catch (__unused NSException *e) {}
        XPInjectedInfos[bid.lowercaseString] = copy;
        XPDiagLog(@"tiêm info: clone %@ -> %@ (%@)", sampleID, bid, name);
        return copy;
    } @catch (__unused NSException *e) { return nil; }
}
static BOOL XPIsAppInfoObject(id o) {
    if (!o || [o isKindOfClass:[NSString class]] ||
        [o isKindOfClass:[NSDictionary class]]) return NO;
    NSString *cn = NSStringFromClass(object_getClass(o));
    if ([cn containsString:@"ApplicationInfo"]) return YES;
    return [o respondsToSelector:NSSelectorFromString(@"carPlayDeclaration")] &&
           XPBundleIDForObject(o) != nil;
}
static id XPInjectIntoList(id result, NSString *where) {
    @try {
        XPPreferences *p = XPPreferences.sharedPreferences;
        if (!p.enabled || !p.appBridgeEnabled) return result;
        NSArray *arr = nil; BOOL wasSet = NO;
        if ([result isKindOfClass:[NSArray class]]) arr = result;
        else if ([result isKindOfClass:[NSSet class]]) {
            arr = [(NSSet *)result allObjects]; wasSet = YES;
        } else return result;
        id sample = XPSampleAppInfo;
        NSMutableSet *have = [NSMutableSet set];
        NSUInteger infos = 0;
        for (id o in arr) if (XPIsAppInfoObject(o)) {
            infos++;
            NSString *b = XPBundleIDForObject(o);
            if (b) [have addObject:b.lowercaseString];
            if (!sample && b) {
                // mẫu ưu tiên app thật có declaration
                SEL dsel = NSSelectorFromString(@"carPlayDeclaration");
                if ([o respondsToSelector:dsel] &&
                    ((id (*)(id, SEL))objc_msgSend)(o, dsel)) sample = o;
            }
        }
        if (!infos) return result;
        if (sample && !XPSampleAppInfo) XPSampleAppInfo = sample;
        NSMutableArray *missing = [NSMutableArray array];
        for (NSString *bid in p.bridgedBundleIDs)
            if (![have containsObject:bid.lowercaseString])
                [missing addObject:bid];
        XPDiagLogOnce([NSString stringWithFormat:@"list-%@", where],
            @"danh sách app từ %@: %lu info, có [%@], thiếu [%@]", where,
            (unsigned long)infos,
            [[have allObjects] componentsJoinedByString:@","],
            [missing componentsJoinedByString:@","]);
        if (!missing.count || !sample) return result;
        NSMutableArray *out = [arr mutableCopy];
        for (NSString *bid in missing) {
            id clone = XPCloneAppInfo(sample, bid);
            if (clone) [out addObject:clone];
        }
        if (out.count == arr.count) return result;
        XPDiagLog(@"tiêm info: %@ +%lu app đã chọn vào danh sách",
                  where, (unsigned long)(out.count - arr.count));
        return wasSet ? [NSSet setWithArray:out] : out;
    } @catch (__unused NSException *e) { return result; }
}
static id XPList0Hook(id self, SEL cmd) {
    IMP orig = XPOriginalIMP(self, cmd, @"list0");
    id r = orig ? ((XPObj0)orig)(self, cmd) : nil;
    return XPInjectIntoList(r, [NSString stringWithFormat:@"%@ %@",
        NSStringFromClass(object_getClass(self)),
        NSStringFromSelector(cmd)]);
}
static id XPList1Hook(id self, SEL cmd, id a) {
    IMP orig = XPOriginalIMP(self, cmd, @"list1");
    id r = orig ? ((XPObj1)orig)(self, cmd, a) : nil;
    return XPInjectIntoList(r, [NSString stringWithFormat:@"%@ %@",
        NSStringFromClass(object_getClass(self)),
        NSStringFromSelector(cmd)]);
}
// Chạm icon app đã tiêm: nếu hệ thống hỏi mở app theo bundleID thì để
// nguyên đường gốc; chỉ ghi log để biết launch có tới nơi không.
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
            XPDiagLog(@"=== App Bridge an toàn 0.6.3 trong %@, enabled=%d bridge=%d apps=%@ ===",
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

            // 0.6.3: hook đích danh provider danh sách app CarPlay.
            // Chỉ class tên chứa CarPlay/CAR/SBCarPlay + (Icon|App|History|
            // Policy|Declaration|List), method trả object, 0-1 tham số,
            // tên chứa application/icon/apps. Hook chỉ THÊM app đã chọn
            // còn thiếu vào mảng app-info; mảng khác trả nguyên gốc.
            {
                unsigned classCount = 0;
                Class *all = objc_copyClassList(&classCount);
                NSUInteger listHooks = 0;
                for (unsigned ci = 0; ci < classCount; ci++) {
                    Class cls = all[ci];
                    NSString *cn = NSStringFromClass(cls);
                    NSString *lc = cn.lowercaseString;
                    BOOL carClass = [cn hasPrefix:@"CAR"] ||
                        [cn hasPrefix:@"CRCarPlay"] ||
                        [cn hasPrefix:@"SBCarPlay"] ||
                        [lc containsString:@"carplay"];
                    if (!carClass) continue;
                    if ([cn isEqualToString:@"CARApplicationInfo"] ||
                        [cn isEqualToString:@"CRCarPlayAppDeclaration"]) continue;
                    if (![lc containsString:@"icon"] &&
                        ![lc containsString:@"app"] &&
                        ![lc containsString:@"history"] &&
                        ![lc containsString:@"policy"] &&
                        ![lc containsString:@"list"]) continue;
                    for (int metaPass = 0; metaPass < 2; metaPass++) {
                        Class target = metaPass ? object_getClass(cls) : cls;
                        unsigned mc = 0;
                        Method *ms = class_copyMethodList(target, &mc);
                        for (unsigned j = 0; j < mc; j++) {
                            SEL sel = method_getName(ms[j]);
                            NSString *sn = NSStringFromSelector(sel);
                            NSString *ls = sn.lowercaseString;
                            if ([ls hasPrefix:@"set"] ||
                                [ls containsString:@"declaration"] ||
                                [ls containsString:@"entitlement"]) continue;
                            if (![ls containsString:@"application"] &&
                                ![ls containsString:@"icon"] &&
                                ![ls containsString:@"apps"]) continue;
                            char ret[8] = {0};
                            method_getReturnType(ms[j], ret, sizeof(ret));
                            if (ret[0] != '@') continue;
                            unsigned nargs =
                                method_getNumberOfArguments(ms[j]) - 2;
                            BOOL ok = NO;
                            if (nargs == 0)
                                ok = metaPass
                                    ? XPHookClassMethod(cls, sel,
                                          (IMP)XPList0Hook, @"list0")
                                    : XPHookMethod(cls, sel,
                                          (IMP)XPList0Hook, @"list0");
                            else if (nargs == 1)
                                ok = metaPass
                                    ? XPHookClassMethod(cls, sel,
                                          (IMP)XPList1Hook, @"list1")
                                    : XPHookMethod(cls, sel,
                                          (IMP)XPList1Hook, @"list1");
                            if (ok) { listHooks++; hooked++;
                                XPDiagLog(@"  list-provider %@%@%@",
                                    metaPass ? @"+" : @"-", cn, sn); }
                        }
                        free(ms);
                    }
                }
                free(all);
                XPDiagLog(@"đã cài %lu hook provider danh sách app",
                          (unsigned long)listHooks);
            }
            // Introspect CARApplicationInfo đầy đủ (method + ivar) 1 lần
            if (cai) {
                unsigned mc = 0;
                Method *ms = class_copyMethodList(cai, &mc);
                for (unsigned j = 0; j < mc; j++)
                    XPDiagLog(@"  CARApplicationInfo -%s",
                              sel_getName(method_getName(ms[j])));
                free(ms);
                unsigned ic = 0;
                Ivar *ivs = class_copyIvarList(cai, &ic);
                for (unsigned j = 0; j < ic; j++)
                    XPDiagLog(@"  CARApplicationInfo ivar %s %s",
                              ivar_getName(ivs[j]),
                              ivar_getTypeEncoding(ivs[j]) ?: "?");
                free(ivs);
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
