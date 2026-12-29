#import "XPDiag.h"
#import "XPPreferences.h"

static NSMutableSet<NSString *> *XPOnceKeys;
static dispatch_queue_t XPDiagQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.xepro.diag", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static NSArray<NSString *> *XPDiagPaths(void) {
    return @[@"/var/mobile/Library/XePro/diag.log",
             @"/var/jb/var/mobile/Library/XePro/diag.log"];
}

static void XPDiagAppend(NSString *line) {
    dispatch_async(XPDiagQueue(), ^{
        @try {
            for (NSString *path in XPDiagPaths()) {
                NSString *dir = path.stringByDeletingLastPathComponent;
                [NSFileManager.defaultManager createDirectoryAtPath:dir
                    withIntermediateDirectories:YES attributes:nil error:nil];
                NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
                if (!fh) {
                    [line writeToFile:path atomically:NO
                             encoding:NSUTF8StringEncoding error:nil];
                    continue;
                }
                unsigned long long size = [fh seekToEndOfFile];
                if (size > 256 * 1024) { // cắt còn đuôi ~64KB
                    NSData *all = [NSData dataWithContentsOfFile:path];
                    NSData *tail = [all subdataWithRange:
                        NSMakeRange(all.length - 64 * 1024, 64 * 1024)];
                    [tail writeToFile:path atomically:NO];
                    fh = [NSFileHandle fileHandleForWritingAtPath:path];
                    [fh seekToEndOfFile];
                }
                [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
                [fh closeFile];
            }
        } @catch (__unused NSException *e) {}
        @try { // bản sao trong prefs để app điều khiển đọc chắc chắn
            CFStringRef domain = (__bridge CFStringRef)XPPreferencesDomain;
            CFPropertyListRef old = CFPreferencesCopyAppValue(CFSTR("diagLogTail"), domain);
            NSString *text = old ? (__bridge_transfer NSString *)old : @"";
            if (![text isKindOfClass:[NSString class]]) text = @"";
            text = [text stringByAppendingString:line];
            if (text.length > 30000)
                text = [text substringFromIndex:text.length - 30000];
            CFPreferencesSetAppValue(CFSTR("diagLogTail"),
                (__bridge CFPropertyListRef)text, domain);
            CFPreferencesAppSynchronize(domain);
        } @catch (__unused NSException *e) {}
    });
}

void XPDiagLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"MM-dd HH:mm:ss";
    });
    NSString *proc = NSProcessInfo.processInfo.processName ?: @"?";
    NSString *line = [NSString stringWithFormat:@"[%@ %@] %@\n",
                      [fmt stringFromDate:[NSDate date]], proc, msg];
    NSLog(@"[XePro] %@", msg);
    XPDiagAppend(line);
}

void XPDiagLogOnce(NSString *key, NSString *format, ...) {
    @synchronized (@"xpdiag") {
        if (!XPOnceKeys) XPOnceKeys = [NSMutableSet set];
        if ([XPOnceKeys containsObject:key]) return;
        [XPOnceKeys addObject:key];
    }
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    XPDiagLog(@"%@", msg);
}

NSString *XPDiagText(void) {
    for (NSString *path in XPDiagPaths()) {
        NSString *t = [NSString stringWithContentsOfFile:path
            encoding:NSUTF8StringEncoding error:nil];
        if (t.length) return t;
    }
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("diagLogTail"),
        (__bridge CFStringRef)XPPreferencesDomain);
    NSString *t = v ? (__bridge_transfer NSString *)v : nil;
    return [t isKindOfClass:[NSString class]] && t.length ? t
        : @"(chưa có nhật ký — hãy respring rồi cắm lại CarPlay)";
}

void XPDiagClear(void) {
    for (NSString *path in XPDiagPaths())
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    CFPreferencesSetAppValue(CFSTR("diagLogTail"), NULL,
        (__bridge CFStringRef)XPPreferencesDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)XPPreferencesDomain);
}
