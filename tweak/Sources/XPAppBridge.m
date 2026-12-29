#import "XPAppBridge.h"
#import "XPPreferences.h"
#import <objc/runtime.h>
#import <objc/message.h>

// Original implementations, keyed by "ClassName/selector", so a hook can
// fall through to the system's own answer for apps the user did not pick.
static NSMutableDictionary<NSString *, NSValue *> *XPOriginalIMPs;

typedef BOOL (*XPBoolIMP)(id, SEL);

static NSString *XPBundleIDForObject(id object) {
    // The eligibility checks live on app-info objects that expose the
    // bundle ID under one of these selectors depending on iOS version.
    for (NSString *name in @[@"bundleIdentifier", @"applicationIdentifier", @"bundleID"]) {
        SEL selector = NSSelectorFromString(name);
        if ([object respondsToSelector:selector]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
            if ([value isKindOfClass:[NSString class]] && [value length] > 0) {
                return value;
            }
        }
    }
    return nil;
}

static BOOL XPEligibilityHook(id self, SEL _cmd) {
    XPPreferences *prefs = XPPreferences.sharedPreferences;
    if (prefs.enabled && prefs.appBridgeEnabled) {
        NSString *bundleID = XPBundleIDForObject(self);
        if (bundleID && [prefs isBundleIDBridged:bundleID]) {
            return YES;
        }
    }
    NSString *key = [NSString stringWithFormat:@"%@/%@",
                     NSStringFromClass(object_getClass(self)),
                     NSStringFromSelector(_cmd)];
    NSValue *original = XPOriginalIMPs[key];
    if (original) {
        return ((XPBoolIMP)original.pointerValue)(self, _cmd);
    }
    return NO;
}

static void XPAppBridgePrefsChanged(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object,
                                    CFDictionaryRef userInfo) {
    [XPPreferences.sharedPreferences reload];
}

@implementation XPAppBridge

+ (void)install {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        XPOriginalIMPs = [NSMutableDictionary dictionary];

        // Candidate eligibility entry points across iOS 15-18. Only the
        // ones that exist in this process get hooked; the rest are
        // skipped silently. See NGHIEN-CUU-APP-BRIDGE.md.
        NSArray<NSString *> *classNames = @[
            @"SBApplication",
            @"SBApplicationInfo",
            @"FBApplicationInfo",
            @"LSApplicationProxy",
            @"LSApplicationRecord",
        ];
        NSArray<NSString *> *selectorNames = @[
            @"isCarPlayEnabled",
            @"_isCarPlayEnabled",
            @"carPlayEnabled",
            @"isCarPlayCapable",
            @"supportsCarPlay",
        ];

        NSUInteger installed = 0;
        for (NSString *className in classNames) {
            Class cls = NSClassFromString(className);
            if (!cls) {
                continue;
            }
            for (NSString *selectorName in selectorNames) {
                SEL selector = NSSelectorFromString(selectorName);
                Method method = class_getInstanceMethod(cls, selector);
                if (!method) {
                    continue;
                }
                // Only hook plain BOOL-returning getters.
                char returnType[8] = {0};
                method_getReturnType(method, returnType, sizeof(returnType));
                if (returnType[0] != 'B' && returnType[0] != 'c') {
                    continue;
                }
                NSString *key = [NSString stringWithFormat:@"%@/%@", className, selectorName];
                if (XPOriginalIMPs[key]) {
                    continue;
                }
                IMP original = method_getImplementation(method);
                XPOriginalIMPs[key] = [NSValue valueWithPointer:(void *)original];
                method_setImplementation(method, (IMP)XPEligibilityHook);
                installed++;
                NSLog(@"[XePro] App Bridge hook: %@ -%@", className, selectorName);
            }
        }
        NSLog(@"[XePro] App Bridge installed %lu eligibility hook(s) in %@",
              (unsigned long)installed, NSBundle.mainBundle.bundleIdentifier);

        // Keep preferences fresh when the user changes Settings.
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            (CFNotificationCallback)XPAppBridgePrefsChanged,
            (__bridge CFStringRef)XPPreferencesChangedNotification,
            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}

@end
