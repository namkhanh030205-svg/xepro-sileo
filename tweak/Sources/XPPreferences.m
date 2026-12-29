#import "XPPreferences.h"

NSString *const XPPreferencesDomain = @"com.xepro.carplay";
NSString *const XPPreferencesChangedNotification = @"com.xepro.carplay/ReloadPrefs";

@implementation XPPreferences {
    NSDictionary<NSString *, id> *_values;
}

+ (instancetype)sharedPreferences {
    static XPPreferences *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[self alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self reload];
    }
    return self;
}

- (void)reload {
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    CFArrayRef keys = CFPreferencesCopyKeyList((__bridge CFStringRef)XPPreferencesDomain,
                                               kCFPreferencesCurrentUser,
                                               kCFPreferencesAnyHost);
    if (keys) {
        CFDictionaryRef values = CFPreferencesCopyMultiple(keys,
                                                           (__bridge CFStringRef)XPPreferencesDomain,
                                                           kCFPreferencesCurrentUser,
                                                           kCFPreferencesAnyHost);
        _values = CFBridgingRelease(values) ?: @{};
        CFRelease(keys);
    } else {
        _values = @{};
    }
}

- (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    id value = _values[key];
    return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : defaultValue;
}

- (double)doubleForKey:(NSString *)key defaultValue:(double)defaultValue {
    id value = _values[key];
    return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : defaultValue;
}

- (BOOL)enabled {
    return [self boolForKey:@"enabled" defaultValue:YES];
}

- (BOOL)speedBubbleEnabled {
    return [self boolForKey:@"speedBubbleEnabled" defaultValue:YES];
}

- (CGFloat)bubbleSize {
    double size = [self doubleForKey:@"bubbleSize" defaultValue:84.0];
    return (CGFloat)MIN(MAX(size, 56.0), 140.0);
}

- (NSInteger)speedLimit {
    double limit = [self doubleForKey:@"speedLimit" defaultValue:60.0];
    return (NSInteger)MIN(MAX(limit, 0.0), 200.0);
}

- (BOOL)warnOverspeed {
    return [self boolForKey:@"warnOverspeed" defaultValue:YES];
}

- (BOOL)appBridgeEnabled {
    return [self boolForKey:@"appBridgeEnabled" defaultValue:YES];
}

- (BOOL)bridgeAllUserApps {
    return [self boolForKey:@"bridgeAllUserApps" defaultValue:NO];
}

- (NSSet<NSString *> *)bridgedBundleIDs {
    id value = _values[@"bridgedBundleIDs"];
    NSString *text = [value isKindOfClass:[NSString class]]
        ? value
        : @"com.google.ios.youtube, com.zhiliaoapp.musically";
    NSMutableSet<NSString *> *result = [NSMutableSet set];
    NSCharacterSet *separators =
        [NSCharacterSet characterSetWithCharactersInString:@",; \n\t"];
    for (NSString *part in [text componentsSeparatedByCharactersInSet:separators]) {
        NSString *bundleID = [part stringByTrimmingCharactersInSet:
                              NSCharacterSet.whitespaceCharacterSet].lowercaseString;
        if (bundleID.length > 0) {
            [result addObject:bundleID];
        }
    }
    return result;
}

- (BOOL)isBundleIDBridged:(NSString *)bundleID {
    if (bundleID.length == 0) {
        return NO;
    }
    NSString *lower = bundleID.lowercaseString;
    if ([self.bridgedBundleIDs containsObject:lower]) {
        return YES;
    }
    if (self.bridgeAllUserApps &&
        ![lower hasPrefix:@"com.apple."] &&
        ![lower isEqualToString:XPPreferencesDomain]) {
        return YES;
    }
    return NO;
}

- (CGPoint)bubbleCenter {
    if (!_values[@"bubbleCenterX"] || !_values[@"bubbleCenterY"]) {
        return CGPointMake(-1, -1);
    }
    return CGPointMake([self doubleForKey:@"bubbleCenterX" defaultValue:-1],
                       [self doubleForKey:@"bubbleCenterY" defaultValue:-1]);
}

- (void)saveBubbleCenter:(CGPoint)normalizedCenter {
    CFPreferencesSetAppValue(CFSTR("bubbleCenterX"),
                             (__bridge CFPropertyListRef)@((double)normalizedCenter.x),
                             (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesSetAppValue(CFSTR("bubbleCenterY"),
                             (__bridge CFPropertyListRef)@((double)normalizedCenter.y),
                             (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    [self reload];
}

- (void)resetBubblePosition {
    CFPreferencesSetAppValue(CFSTR("bubbleCenterX"), NULL,
                             (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesSetAppValue(CFSTR("bubbleCenterY"), NULL,
                             (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
    [self reload];
}

@end
