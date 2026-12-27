// macOS: clang -fobjc-arc -fblocks -framework Foundation tools/test_icon_prefs.m -o local_work/test-icon-prefs
// Capture Darwin notifications locally. Never touch system icon caches or settings.
#import <Foundation/Foundation.h>
#import <notify.h>

static NSMutableArray<NSString *> *events;
static uint32_t capturePost(const char *name) {
    [events addObject:[NSString stringWithUTF8String:name]];
    return NOTIFY_STATUS_OK;
}

static void runImmediately(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block) {
    (void)when;
    (void)queue;
    block();
}

#define notify_post capturePost
#define dispatch_after runImmediately
#import "../tweak/Prefs.h"
#undef dispatch_after
#undef notify_post

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "Failed on line %d: %s\n", __LINE__, #condition); exit(1); \
} } while (0)

static void checkChange(NSDictionary *before, NSDictionary *after, BOOL icons) {
    [events removeAllObjects];
    IOS18PostPrefsChange(before, after);
    CHECK(events.count == (icons ? 2 : 1));
    CHECK([events.firstObject isEqual:@kIOS18PrefsChangedNotify]);
    if (icons) CHECK([events.lastObject isEqual:@kIOS18IconPrefsChangedNotify]);
}

static void checkNotifications(void) {
    events = [NSMutableArray array];
    NSDictionary *off = @{@"enabled": @NO};
    checkChange(@{}, @{@"homeDock": @NO}, NO);
    checkChange(@{}, @{@"debugLog": @YES}, YES);
    checkChange(@{}, off, YES);
    checkChange(off, @{}, YES);
    checkChange(off, @{@"enabled": @NO, @"classicSystemIcons": @NO}, NO);
    uint32_t base = IOS18IconPreferences(@{});
    CHECK(base == IOS18FeatIconPipelineMask);
    CHECK(!IOS18IconRenderingChanged(base, IOS18IconPreferences(@{@"debugLog": @YES})));
    CHECK(IOS18IconRenderingChanged(base, 0));
    for (NSString *key in @[@"classicSystemIcons", @"thirdPartyDeGlass", @"classicIconGeometry"]) {
        NSDictionary *disabled = @{key: @NO};
        NSDictionary *restored = @{key: @YES};
        checkChange(@{}, disabled, YES);
        checkChange(disabled, restored, YES);
        checkChange(restored, @{}, NO);
        CHECK(IOS18IconRenderingChanged(base, IOS18IconPreferences(disabled)));
        CHECK(!IOS18IconRenderingChanged(base, IOS18IconPreferences(restored)));
    }
    [events removeAllObjects];
    IOS18ApplyAndRespring(NSEC_PER_SEC / 2);
    CHECK(([events isEqual:@[@kIOS18ApplyIconsNotify, @kIOS18RespringNotify]]));
    [events removeAllObjects];
    IOS18RefreshIconCaches();
    CHECK(([events isEqual:@[@kIOS18PurgeNotify, @kIOS18RefreshSBNotify]]));
}

static void checkMirror(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSString *source = [dir stringByAppendingPathComponent:@"source.plist"];
    NSString *mirror = [dir stringByAppendingPathComponent:@"mirror.plist"];
    NSDictionary *options = @{@"classicSystemIcons": @NO};
    NSData *binary = IOS18SerializePrefs(options);
    CHECK([binary writeToFile:source atomically:YES]);
    IOS18SyncPrefsMirrorAtPaths(source, mirror);
    CHECK([[NSData dataWithContentsOfFile:mirror] isEqual:binary]);
    struct stat first, next;
    CHECK(stat(mirror.fileSystemRepresentation, &first) == 0 && (first.st_mode & S_IROTH));
    IOS18SyncPrefsMirrorAtPaths(source, mirror);
    CHECK(stat(mirror.fileSystemRepresentation, &next) == 0 && first.st_ino == next.st_ino);
    // An equivalent legacy XML file must not trigger an atomic rewrite.
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:options
        format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    CHECK([xml writeToFile:source atomically:YES]);
    IOS18SyncPrefsMirrorAtPaths(source, mirror);
    CHECK(stat(mirror.fileSystemRepresentation, &next) == 0 && first.st_ino == next.st_ino);
    CHECK([IOS18SerializePrefs(@{}) writeToFile:source atomically:YES]);
    IOS18SyncPrefsMirrorAtPaths(source, mirror);
    CHECK([[NSDictionary dictionaryWithContentsOfFile:mirror] isEqual:@{}]);
    CHECK([fm removeItemAtPath:dir error:NULL]);
}

int main(void) {
    @autoreleasepool {
        checkNotifications();
        checkMirror();
        puts("Preference notifications and mirror checks passed.");
    }
    return 0;
}
