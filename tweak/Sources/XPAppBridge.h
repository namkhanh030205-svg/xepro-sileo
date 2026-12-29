#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// App Bridge: makes user-chosen ordinary apps eligible for the CarPlay
/// launcher by answering YES to the system's CarPlay-eligibility checks
/// for those bundle IDs. All hooks are installed only when the target
/// class/selector actually exists at runtime, so a private-API change
/// on another iOS version degrades to "feature inactive", never a crash.
@interface XPAppBridge : NSObject

/// Install eligibility hooks in the current process (SpringBoard or
/// CarPlayApp). Safe to call once per process; subsequent calls no-op.
+ (void)install;

@end

NS_ASSUME_NONNULL_END
