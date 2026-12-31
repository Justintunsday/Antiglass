// macOS: clang -fobjc-arc -fblocks -framework Foundation tools/test_icon_prefs.m -o local_work/test-icon-prefs
// Capture Darwin notifications locally. Never touch system icon caches or settings.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>

#import "../tweak/Performance/AGLayoutSelection.h"
static NSMutableArray<NSString *> *events;
static BOOL failNextPost;
static uint32_t capturePost(const char *name) {
    [events addObject:[NSString stringWithUTF8String:name]];
    if (failNextPost) { failNextPost = NO; return 1; }
    return NOTIFY_STATUS_OK;
}

static void runImmediately(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block) {
    (void)when;
    (void)queue;
    block();
}

static unsigned cfWrites;
static NSArray *removedKeys;
static void captureSetMultiple(CFDictionaryRef values, CFArrayRef removed, CFStringRef app,
                               CFStringRef user, CFStringRef host) {
    (void)values; (void)app; (void)user; (void)host;
    ++cfWrites;
    removedKeys = [(__bridge NSArray *)removed copy];
}

#define CFPreferencesSetMultiple captureSetMultiple
#define CFPreferencesAppSynchronize(domain) ((void)(domain))
#define notify_post capturePost
#define dispatch_after runImmediately
#import "../tweak/Prefs.h"
#undef dispatch_after
#undef notify_post
#undef CFPreferencesSetMultiple
#undef CFPreferencesAppSynchronize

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
    checkChange(@{}, @{@"homeSearchAndLibrary": @NO}, NO);
    checkChange(@{}, @{@"unknown": @YES}, NO);
    checkChange(@{@"homeDock": @YES}, @{}, NO);
    checkChange(@{@"homeDock": @YES}, @{@"appSafari": @YES}, NO);
    checkChange(@{}, @{@"homeDock": @NO, @"controlCenter": @NO}, NO);
    checkChange(@{}, @{@"homeDock": @NO, @"classicIconGeometry": @NO}, YES);
    failNextPost = YES;
    [events removeAllObjects];
    IOS18PostPrefsChange(@{}, @{@"homeDock": @NO});
    CHECK(([events isEqual:@[@kAGShellPrefsNotify, @kIOS18PrefsChangedNotify]]));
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

static void checkTheme(void) {
    NSDictionary *on = @{@"preferSnowBoardIcons": @YES};
    NSDictionary *off = @{@"preferSnowBoardIcons": @NO};
    CHECK(!IOS18ResolveExternalIcons(@{}, NO));
    CHECK(IOS18ResolveExternalIcons(@{}, YES));
    CHECK(IOS18ResolveExternalIcons(on, NO));
    CHECK(!IOS18ResolveExternalIcons(off, YES));
    CHECK(IOS18ResolveExternalIcons(@{@"preferSnowBoardIcons": @"invalid"}, NO));
    for (int agent = 0; agent <= 1; ++agent) {
        CHECK(AGIconAction(agent, YES, YES, NO) == AGIconsDropPrivate);
        CHECK(AGIconAction(agent, YES, NO, YES) == AGIconsDropPrivate);
        CHECK(AGIconAction(agent, YES, NO, NO) == AGIconsUnchanged);
        CHECK(AGIconAction(agent, NO, NO, NO) == AGIconsUnchanged);
        CHECK(AGIconAction(agent, NO, NO, YES) == (agent ? AGIconsReconcileShared : AGIconsDropPrivate));
    }
    uint32_t themed = IOS18MaskFromPrefsDictionary(on, NO);
    CHECK(themed & IOS18FeatExternalIcons);
    CHECK(!(themed & IOS18FeatIconPipelineMask));
    CHECK(themed & IOS18FeatHomeWidgetsClock);
    CHECK(themed & IOS18FeatHomeDock);
    CHECK(themed & IOS18FeatSafeModeGuard);
    CHECK(themed & IOS18FeatHomeSearchLibrary);
    CHECK(!(IOS18MaskFromPrefsDictionary(on, YES) & IOS18FeatIconPipelineMask));
    CHECK((IOS18MaskFromPrefsDictionary(off, YES) & IOS18FeatIconPipelineMask) == IOS18FeatIconPipelineMask);
    CHECK(IOS18MaskFromPrefsDictionary(@{@"enabled": @NO, @"preferSnowBoardIcons": @YES}, NO) == 0);
    [events removeAllObjects];
    IOS18PostPrefsChange(off, on);
    CHECK(([events isEqual:@[@kIOS18PrefsChangedNotify, @kIOS18IconPrefsChangedNotify, @kAGYieldIconsNotify]]));
    CHECK(AGAcceptIconUpdate(YES, on));
    CHECK(!AGAcceptIconUpdate(YES, off)); // delayed yield after toggle back
    CHECK(AGAcceptIconUpdate(NO, off));   // explicit Apply
    checkChange(on, off, YES);
    checkChange(on, @{@"preferSnowBoardIcons": @YES, @"thirdPartyDeGlass": @NO}, NO);
    checkChange(@{}, @{@"followLowPowerMode": @NO}, YES);
    checkChange(@{}, @{@"performanceProfile": @2}, YES);
    checkChange(@{}, @{@"adaptiveCacheBudget": @NO}, YES);
    uint32_t active = IOS18MaskFromPrefsDictionary(off, NO);
    CHECK(!AGNeedsUIPowerMonitor(NO, active));
    CHECK(!AGNeedsUIPowerMonitor(NO, themed));
    CHECK(!AGNeedsUIPowerMonitor(YES, themed));
    CHECK(!AGNeedsUIPowerMonitor(YES, 0));
    CHECK(AGNeedsUIPowerMonitor(NO, active | IOS18FeatDebugLog));
    CHECK(AGNeedsUIPowerMonitor(YES, themed | IOS18FeatDebugLog));
    CHECK(AGNeedsUIPowerMonitor(YES, active));
    CHECK(!AGNeedsUIPowerMonitor(YES, active & ~IOS18FeatHomeWidgetsClock));
    CHECK(IOS18ShouldSyncIconMirror(0, active));
    CHECK(!IOS18ShouldSyncIconMirror(active, themed));
    CHECK(IOS18ShouldSyncIconMirror(themed, active));
    unsigned scans = 0;
    for (unsigned i = 0; i < 1000; ++i) {
        uint32_t next = active ^ IOS18FeatAppSafari;
        scans += IOS18ShouldSyncIconMirror(active, next);
        active = next;
    }
    CHECK(!scans);
    printf("1000 unrelated preference changes, mirror sync decisions 1000 -> %u\n", scans);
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

static void checkValidatedPersistenceAndUpgrade(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSString *canonical = [dir stringByAppendingPathComponent:@"prefs.plist"];
    NSString *mirror = [dir stringByAppendingPathComponent:@"mirror.plist"];

    // 1. Upgrade compatibility: v0.1.1 dict with only legacy keys yields defaults for new v0.1.2 features.
    NSDictionary *legacy = @{@"enabled": @YES, @"homeDock": @NO, @"legacyBlur": @YES};
    CHECK(IOS18SaveValidatedPrefsAtPaths(legacy, canonical, mirror, NO));
    BOOL corrupt = NO;
    NSDictionary *loaded = IOS18LoadValidatedPrefsAtPaths(canonical, mirror, &corrupt);
    CHECK(!corrupt && [loaded isEqual:legacy]);
    uint32_t mask = IOS18MaskFromPrefsDictionary(loaded, NO);
    CHECK((mask & IOS18FeatHomeDock) == 0);
    CHECK((mask & IOS18FeatLegacyBlur) != 0);
    CHECK((mask & IOS18FeatAutoAdaptation) != 0);
    CHECK((mask & IOS18FeatSafeModeGuard) != 0);
    CHECK((mask & IOS18FeatFollowLowPower) != 0);
    CHECK((mask & IOS18FeatAdaptiveCache) != 0);
    CHECK(IOS18PrefsPerformanceProfile(loaded) == AGPerfProfileAutomatic);

    // 2. Bundle exclusion check
    NSDictionary *withExcl = @{@"excludedBundleIDs": @[@"com.example.game", @"com.example.bank"]};
    CHECK(IOS18BundleIsExcluded(withExcl, @"com.example.game"));
    CHECK(IOS18BundleIsExcluded(withExcl, @"COM.EXAMPLE.BANK"));
    CHECK(!IOS18BundleIsExcluded(withExcl, @"com.apple.mobilesafari"));

    // 3. Corrupted canonical plist falls back cleanly to valid mirror without crashing
    NSData *garbage = [@"not-a-valid-plist" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([garbage writeToFile:canonical atomically:YES]);
    loaded = IOS18LoadValidatedPrefsAtPaths(canonical, mirror, &corrupt);
    CHECK(corrupt && [loaded isEqual:legacy]);

    // 4. Save failure when canonical exists and is unwritable must return NO and keep mirror aligned
    if (geteuid() != 0) {
        CHECK(IOS18SaveValidatedPrefsAtPaths(legacy, canonical, mirror, NO));
        NSString *lockedDir = [dir stringByAppendingPathComponent:@"locked"];
        CHECK([fm createDirectoryAtPath:lockedDir withIntermediateDirectories:NO attributes:nil error:NULL]);
        NSString *lockedCanon = [lockedDir stringByAppendingPathComponent:@"prefs.plist"];
        NSString *lockedMirror = [dir stringByAppendingPathComponent:@"locked-mirror.plist"];
        CHECK(IOS18SaveValidatedPrefsAtPaths(legacy, lockedCanon, lockedMirror, NO));
        CHECK(chmod(lockedDir.fileSystemRepresentation, 0555) == 0);
        BOOL saved = IOS18SaveValidatedPrefsAtPaths(@{@"homeDock": @YES}, lockedCanon, lockedMirror, NO);
        CHECK(!saved);
        // Mirror must still reflect old legacy state, not diverge!
        CHECK([[NSDictionary dictionaryWithContentsOfFile:lockedMirror] isEqual:legacy]);
        CHECK(chmod(lockedDir.fileSystemRepresentation, 0755) == 0);
    }

    CHECK([@"invalid" writeToFile:canonical atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
    CHECK([@"invalid" writeToFile:mirror atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
    CHECK(IOS18ExternalIcons(IOS18LoadValidatedPrefsAtPaths(canonical, mirror, NULL)));

    // 5. Unified reset clears both canonical and mirror cleanly
    CHECK(IOS18ResetValidatedPrefsAtPaths(canonical, mirror, NO));
    CHECK(access(canonical.fileSystemRepresentation, F_OK) != 0);
    CHECK(access(mirror.fileSystemRepresentation, F_OK) != 0);

    CHECK([fm removeItemAtPath:dir error:NULL]);
}

static void checkPanelEdits(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSString *primary = [dir stringByAppendingPathComponent:@"canonical"];
    NSString *mirror = [dir stringByAppendingPathComponent:@"mirror"];
    NSString *missing = [dir stringByAppendingPathComponent:@"absent/path"];
    NSDictionary *initial = @{@"preferSnowBoardIcons": @NO, @"appSafari": @YES,
                              @"performanceProfile": @2, @"futureKey": @[@"keep"]};
    CHECK(IOS18SaveValidatedPrefsAtPaths(initial, primary, mirror, NO));
    NSDictionary *left = IOS18LoadValidatedPrefsAtPaths(primary, mirror, NULL);
    NSDictionary *right = IOS18LoadValidatedPrefsAtPaths(primary, mirror, NULL);
    CHECK([left isEqual:right] && [left isEqual:initial]);
    BOOL stale = YES;
    [events removeAllObjects];
    left = AGCommitEditsAtPaths(@{@"preferSnowBoardIcons": @YES}, left, primary, mirror, YES, &stale);
    CHECK(!stale && left && cfWrites == 1);
    CHECK(([events isEqual:@[@kIOS18PrefsChangedNotify, @kIOS18IconPrefsChangedNotify, @kAGYieldIconsNotify]]));
    [events removeAllObjects];
    right = AGCommitEditsAtPaths(@{@"appSafari": @NO}, right, primary, mirror, YES, &stale);
    CHECK(stale && IOS18ExternalIcons(right) && cfWrites == 2);
    CHECK([events isEqual:@[@kAGSafariPrefsNotify]]);
    CHECK([right[@"futureKey"] isEqual:initial[@"futureKey"]]);
    CHECK([[NSDictionary dictionaryWithContentsOfFile:mirror] isEqual:right]);

    // Repeated values from a stale panel do not write or broadcast.
    struct stat primary0, mirror0, last;
    CHECK(stat(primary.fileSystemRepresentation, &primary0) == 0);
    CHECK(stat(mirror.fileSystemRepresentation, &mirror0) == 0);
    [events removeAllObjects];
    for (unsigned i = 0; i < 100; ++i) {
        @autoreleasepool {
            NSDictionary *same = AGCommitEditsAtPaths(@{@"appSafari": @NO}, left, primary, mirror, YES, &stale);
            CHECK(stale && [same isEqual:right]);
            CHECK(stat(primary.fileSystemRepresentation, &last) == 0 && last.st_ino == primary0.st_ino);
            CHECK(stat(mirror.fileSystemRepresentation, &last) == 0 && last.st_ino == mirror0.st_ino);
        }
    }
    CHECK(cfWrites == 2 && !events.count);
    puts("100 stale same-value edits: 0 plist replacements, 0 CFPreferences writes, 0 posts");

    // The requested value matches the old UI snapshot but differs on disk.
    left = AGCommitEditsAtPaths(@{@"appSafari": @YES}, left, primary, mirror, YES, &stale);
    CHECK(stale && [left[@"appSafari"] boolValue] && [events isEqual:@[@kAGSafariPrefsNotify]]);
    left = AGCommitEditsAtPaths(@{@"enabled": @NO}, left, primary, mirror, YES, &stale);
    CHECK(!stale && ![left[@"enabled"] boolValue]);
    [events removeAllObjects];
    right = AGCommitEditsAtPaths(AGCompatibilityResetEdits(), right, primary, mirror, YES, &stale);
    CHECK(stale && [right[@"enabled"] isEqual:@NO] && IOS18ExternalIcons(right));
    CHECK(!right[@"performanceProfile"] && [removedKeys isEqual:@[@"performanceProfile"]]);
    CHECK([right[@"appSafari"] boolValue] && [right[@"futureKey"] isEqual:initial[@"futureKey"]]);
    CHECK([events isEqual:@[@kIOS18PrefsChangedNotify]]);

    // Mirror recovery retains the latest theme. A failed mirror write sends
    // exactly one global repair event even for an otherwise local edit.
    CHECK([@"broken" writeToFile:primary atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
    [events removeAllObjects];
    left = AGCommitEditsAtPaths(@{@"homeDock": @NO}, left, primary, mirror, YES, &stale);
    CHECK(left && IOS18ExternalIcons(left) && [events isEqual:@[@kAGShellPrefsNotify]]);
    CHECK([[NSDictionary dictionaryWithContentsOfFile:primary] isEqual:left]);
    [events removeAllObjects];
    left = AGCommitEditsAtPaths(@{@"homeDock": @YES}, left, primary, missing, YES, &stale);
    CHECK(left && [events isEqual:@[@kIOS18PrefsChangedNotify]]);
    [events removeAllObjects];
    CHECK(!AGCommitEditsAtPaths(@{@"enabled": @NO}, left, missing, missing, YES, &stale));
    CHECK(!events.count);

    CHECK(IOS18ResetValidatedPrefsAtPaths(primary, mirror, NO));
    right = AGCommitEditsAtPaths(@{@"appMusic": @NO}, right, primary, mirror, YES, &stale);
    CHECK(stale && [right isEqual:@{@"appMusic": @NO}]);
    CHECK([events isEqual:@[@kAGMusicPrefsNotify]]);
    CHECK([fm removeItemAtPath:dir error:NULL]);
}

static void checkRoutedEvents(void) {
    NSDictionary *channels = @{
        @"homeDock": @kAGShellPrefsNotify, @"homeFolders": @kAGShellPrefsNotify,
        @"homeWidgetsAndClock": @kAGShellPrefsNotify, @"classicAppZoom": @kAGShellPrefsNotify,
        @"controlCenter": @kAGShellPrefsNotify, @"appCalculator": @kAGCalculatorPrefsNotify,
        @"appSafari": @kAGSafariPrefsNotify, @"appMusic": @kAGMusicPrefsNotify,
        @"appPhone": @kAGPhonePrefsNotify
    };
    unsigned edits = 0;
    for (NSString *key in channels) {
        NSDictionary *before = @{@"preferSnowBoardIcons": @YES};
        for (unsigned i = 0; i < 100; ++i) {
            NSDictionary *after = @{@"preferSnowBoardIcons": @YES, key: @(i % 2)};
            [events removeAllObjects];
            IOS18PostPrefsChange(before, after);
            CHECK(events.count == 1 && [events.firstObject isEqual:channels[key]]);
            before = after;
            ++edits;
        }
    }
    printf("%u scoped edits: 0 global posts, %u targeted posts\n", edits, edits);
}

static void checkLayoutSelection(void) {
    for (NSUInteger count = 0; count <= 128; count++) {
        NSMutableArray *snapshot = [NSMutableArray array];
        for (NSUInteger i = 0; i < count; i++) [snapshot addObject:[NSObject new]];
        for (unsigned skip = 1; skip <= 7; ++skip) {
            NSMutableArray *expected = [NSMutableArray array];
            NSMutableArray *overflow = AGLayoutOverflow(count);
            CHECK((overflow != nil) == (count > 64));
            uint64_t bits = 0;
            for (NSUInteger i = 0; i < count; i++) {
                if (i % skip != 0) continue;
                [expected addObject:snapshot[i]];
                AGSelectLayoutChild(&bits, overflow, i, snapshot[i]);
            }
            CHECK([AGLayoutChildren(snapshot, bits, overflow) isEqual:expected]);
        }
    }
    unsigned eager = 0;
    for (unsigned i = 0; i < 10000; i++) eager += AGLayoutOverflow(i % 2 ? 20 : 52) != nil;
    CHECK(!eager);
    printf("10000 stable layout fixtures: %u eager wrapper collections\n", eager);
}

int main(void) {
    @autoreleasepool {
        checkNotifications();
        checkRoutedEvents();
        checkPanelEdits();
        checkLayoutSelection();
        checkTheme();
        checkMirror();
        checkValidatedPersistenceAndUpgrade();
        puts("Preference notifications, mirror, corruption recovery, save failure, and upgrade checks passed.");
    }
    return 0;
}
