#import "XPPreferences.h"
#import "XPLicense.h"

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

- (BOOL)rawEnabled {
    return [self boolForKey:@"enabled" defaultValue:YES];
}

- (BOOL)enabled {
    // Hết hạn bản quyền + ân hạn thì mọi tính năng tắt (công tắc tổng giữ nguyên).
    return self.rawEnabled && XPLicense.currentInfo.allowsUse;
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

- (NSString *)stringForKey:(NSString *)key defaultValue:(NSString *)def {
    id v=_values[key]; return [v isKindOfClass:[NSString class]]?v:def;
}
- (BOOL)wallpaperEnabled{return [self boolForKey:@"wallpaperEnabled" defaultValue:NO];}
- (NSInteger)wallpaperStyle{return (NSInteger)[self doubleForKey:@"wallpaperStyle" defaultValue:0];}
- (NSString *)wallpaperColorHex{return [self stringForKey:@"wallpaperColorHex" defaultValue:@"0A84FF"];}
- (CGFloat)wallpaperOpacity{double v=[self doubleForKey:@"wallpaperOpacity" defaultValue:0.35];return (CGFloat)MIN(MAX(v,0.0),1.0);}
- (NSData *)wallpaperImageData{id v=_values[@"wallpaperImageData"];return [v isKindOfClass:[NSData class]]?v:nil;}
- (BOOL)qrEnabled{return [self boolForKey:@"qrEnabled" defaultValue:NO];}
- (BOOL)qrShowOnConnect{return [self boolForKey:@"qrShowOnConnect" defaultValue:NO];}
- (NSString *)qrBankBIN{return [self stringForKey:@"qrBankBIN" defaultValue:@""];}
- (NSString *)qrAccount{return [self stringForKey:@"qrAccount" defaultValue:@""];}
- (NSString *)qrName{return [self stringForKey:@"qrName" defaultValue:@""];}
- (NSString *)qrAmount{return [self stringForKey:@"qrAmount" defaultValue:@""];}
- (NSString *)qrNote{return [self stringForKey:@"qrNote" defaultValue:@""];}
- (NSData *)qrImageData{id v=_values[@"qrImageData"];return [v isKindOfClass:[NSData class]]?v:nil;}
- (BOOL)greetingEnabled{return [self boolForKey:@"greetingEnabled" defaultValue:NO];}
- (NSString *)greetingConnectText{return [self stringForKey:@"greetingConnectText" defaultValue:@"Xin chào, chúc bạn lái xe an toàn"];}
- (NSString *)greetingDisconnectText{return [self stringForKey:@"greetingDisconnectText" defaultValue:@"Tạm biệt, hẹn gặp lại"];}
- (BOOL)gridHideNames{return [self boolForKey:@"gridHideNames" defaultValue:NO];}
- (NSInteger)gridColumns{return (NSInteger)[self doubleForKey:@"gridColumns" defaultValue:0];}
- (NSInteger)gridRows{return (NSInteger)[self doubleForKey:@"gridRows" defaultValue:0];}
- (CGFloat)greetingVolume{double v=[self doubleForKey:@"greetingVolume" defaultValue:1.0];return (CGFloat)MIN(MAX(v,0.0),1.0);}
- (BOOL)splitEnabled{return [self boolForKey:@"splitEnabled" defaultValue:NO];}
- (BOOL)telexEnabled{return [self boolForKey:@"telexEnabled" defaultValue:NO];}
- (BOOL)mouseEnabled{return [self boolForKey:@"mouseEnabled" defaultValue:NO];}
- (NSString *)licenseKey{return [self stringForKey:@"licenseKey" defaultValue:@""];}

- (NSInteger)appSizePercentForBundleID:(NSString *)bundleID {
    if (!bundleID.length) return 100;
    NSString *text = [self stringForKey:@"appSizes" defaultValue:@""];
    NSInteger size = 100;
    for (NSString *part in [text componentsSeparatedByString:@","]) {
        NSArray *kv = [part componentsSeparatedByString:@":"];
        if (kv.count == 2 && [((NSString *)kv[0]).lowercaseString
                isEqualToString:bundleID.lowercaseString])
            size = [kv[1] integerValue];
    }
    return MIN(MAX(size, 40), 120);
}
- (BOOL)youtubeWide{return [self boolForKey:@"youtubeWide" defaultValue:NO];}
- (id)rawValueForKey:(NSString *)key { return _values[key]; }
- (NSData *)dataForKey:(NSString *)key { id v=_values[key]; return [v isKindOfClass:[NSData class]]?v:nil; }
- (BOOL)voiceEnabled{return [self boolForKey:@"voiceEnabled" defaultValue:NO];}
- (BOOL)voiceHeySiri{return [self boolForKey:@"voiceHeySiri" defaultValue:YES];}
- (BOOL)voiceSteering{return [self boolForKey:@"voiceSteering" defaultValue:YES];}
- (BOOL)voiceAI{return [self boolForKey:@"voiceAI" defaultValue:NO];}
- (BOOL)voiceReading{return [self boolForKey:@"voiceReading" defaultValue:YES];}
- (BOOL)splitRemember{return [self boolForKey:@"splitRemember" defaultValue:YES];}
- (BOOL)splitOpenDoubleTap{return [self boolForKey:@"splitOpenDoubleTap" defaultValue:YES];}
- (BOOL)splitOpenHold{return [self boolForKey:@"splitOpenHold" defaultValue:YES];}
- (BOOL)splitFloatingButton{return [self boolForKey:@"splitFloatingButton" defaultValue:NO];}
- (NSString *)splitFavorite2{return [self stringForKey:@"splitFavorite2" defaultValue:@"Bản đồ + YouTube"];}
- (NSString *)splitFavorite3{return [self stringForKey:@"splitFavorite3" defaultValue:@"Bản đồ + YouTube + Nhạc"];}
- (CGFloat)splitRatio{double v=[self doubleForKey:@"splitRatio" defaultValue:0.66];return (CGFloat)MIN(MAX(v,0.2),0.85);}
- (NSInteger)bubbleShape{return (NSInteger)[self doubleForKey:@"bubbleShape" defaultValue:0];}
- (CGFloat)bubbleSizePercent{double v=[self doubleForKey:@"bubbleSizePercent" defaultValue:100];return (CGFloat)MIN(MAX(v,50),150);}
- (NSString *)bubbleColorHex{return [self stringForKey:@"bubbleColorHex" defaultValue:@"101820"];}
- (BOOL)bubbleShowWarningSign{return [self boolForKey:@"bubbleShowWarningSign" defaultValue:YES];}
- (BOOL)bubbleShowTurn{return [self boolForKey:@"bubbleShowTurn" defaultValue:YES];}
- (BOOL)bubbleTransparent{return [self boolForKey:@"bubbleTransparent" defaultValue:NO];}
- (CGFloat)bubbleOpacity{double v=[self doubleForKey:@"bubbleOpacity" defaultValue:1.0];return (CGFloat)MIN(MAX(v,0.1),1.0);}
- (BOOL)bubbleAutoRun{return [self boolForKey:@"bubbleAutoRun" defaultValue:YES];}
- (BOOL)bubbleAutoClose{return [self boolForKey:@"bubbleAutoClose" defaultValue:YES];}
- (NSString *)speedSource{return [self stringForKey:@"speedSource" defaultValue:@"GPS"];}
- (NSInteger)overspeedThreshold{return (NSInteger)MIN(MAX([self doubleForKey:@"overspeedThreshold" defaultValue:0],0),20);}
- (NSInteger)overspeedStyle{return (NSInteger)[self doubleForKey:@"overspeedStyle" defaultValue:0];}
- (double)bubbleTestUntil{return [self doubleForKey:@"bubbleTestUntil" defaultValue:0];}
- (NSString *)language{return [self stringForKey:@"language" defaultValue:@"auto"];}
- (BOOL)gridPreviewWide{return [self boolForKey:@"gridPreviewWide" defaultValue:NO];}
- (NSInteger)gridIconSize{return (NSInteger)[self doubleForKey:@"gridIconSize" defaultValue:2];}
- (double)gridApplyStamp{return [self doubleForKey:@"gridApplyStamp" defaultValue:0];}
- (BOOL)greetScreenEnabled{return [self boolForKey:@"greetScreenEnabled" defaultValue:NO];}
- (BOOL)greetPersonal{return [self boolForKey:@"greetPersonal" defaultValue:YES];}
- (NSString *)greetName{return [self stringForKey:@"greetName" defaultValue:@""];}
- (NSString *)greetScreenText{return [self stringForKey:@"greetScreenText" defaultValue:@"Chúc bạn một hành trình thật tuyệt vời!"];}
- (BOOL)greetStartupSound{return [self boolForKey:@"greetStartupSound" defaultValue:YES];}
- (BOOL)greetSpeak{return [self boolForKey:@"greetSpeak" defaultValue:NO];}
- (NSString *)greetVoiceSource{return [self stringForKey:@"greetVoiceSource" defaultValue:@"Giọng Việt của iPhone"];}
- (NSString *)greetVoiceStyle{return [self stringForKey:@"greetVoiceStyle" defaultValue:@"Ấm áp"];}
- (NSData *)greetAudioData{return [self dataForKey:@"greetAudioData"];}
- (NSData *)lenXeAudioData{return [self dataForKey:@"lenXeAudioData"];}
- (NSData *)xuongXeAudioData{return [self dataForKey:@"xuongXeAudioData"];}
- (NSString *)lenXeAudioName{return [self stringForKey:@"lenXeAudioName" defaultValue:@""];}
- (NSString *)xuongXeAudioName{return [self stringForKey:@"xuongXeAudioName" defaultValue:@""];}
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
