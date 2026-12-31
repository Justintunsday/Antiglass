#pragma once

// Prefs.h — Shared zero-overhead bitmask & unified validated preferences for antiglass.
// Pure Foundation + POSIX (zero UIKit / zero libsubstrate — safe in iconservicesagent,
// IOS18ClassicUI, and AntiglassPrefs.bundle).

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <sys/stat.h>
#import <unistd.h>
#import <stdint.h>
#import <errno.h>
#import <notify.h>
#import "Performance/AGPerformanceProfile.h"

#define kIOS18PrefsDomain        @"com.ios18spec.classicui"
#define kIOS18PrefsCanonicalPath @"/var/mobile/Library/Preferences/com.ios18spec.classicui.plist"
#define kIOS18PrefsMirrorPath    @"/private/var/tmp/ios18spec-prefs.plist"

#define kIOS18PrefsChangedNotify     "com.ios18spec.classicui.prefsChanged"
#define kAGYieldIconsNotify          "com.ios18spec.classicui.yieldIcons"
#define kAGShellPrefsNotify          "com.ios18spec.classicui.ui.springboard"
#define kAGPhonePrefsNotify          "com.ios18spec.classicui.ui.phone"
#define kAGCalculatorPrefsNotify     "com.ios18spec.classicui.ui.calculator"
#define kAGSafariPrefsNotify         "com.ios18spec.classicui.ui.safari"
#define kAGMusicPrefsNotify          "com.ios18spec.classicui.ui.music"
#define kIOS18IconPrefsChangedNotify "com.ios18spec.classicui.iconPrefsChanged"
#define kIOS18ApplyIconsNotify       "com.ios18spec.classicui.applyIconPrefs"
#define kIOS18PurgeNotify            "com.ios18spec.classicui.purgeIcons"
#define kIOS18RefreshSBNotify        "com.ios18spec.classicui.refreshSpringBoard"
#define kIOS18RespringNotify         "com.ios18spec.classicui.respring"
#define kIOS18ReleaseCachesNotify    "com.ios18spec.classicui.releaseCaches"
#define kIOS18ClearLogsNotify        "com.ios18spec.classicui.clearLogs"
#define kIOS18ResetSafeModeNotify    "com.ios18spec.classicui.resetSafeMode"

typedef NS_OPTIONS(uint32_t, IOS18FeatureMask) {
    IOS18FeatNone               = 0,
    IOS18FeatGlobalCompat       = (1u << 0),  // UIDesignRequiresCompatibility + Solarium flags
    IOS18FeatVisualEffects      = (1u << 1),  // UIVisualEffectView UIGlassEffect -> UIBlurEffect
    IOS18FeatClassicSystemIcons = (1u << 2),  // Classic Light/Dark system app icons
    IOS18FeatThirdPartyDeGlass  = (1u << 3),  // .iconstack flat CSI + static bevel strip + legacy de-glass
    IOS18FeatClassicIconGeom    = (1u << 4),  // 0.225 continuous corners + Settings colored menu icons / SF Symbols
    IOS18FeatHomeDock           = (1u << 5),  // Dock frosted capsule, classic grid & edge page
    IOS18FeatHomeFolders        = (1u << 6),  // Classic folder background & crossfade transitions
    IOS18FeatHomeSearchLibrary  = (1u << 7),  // Search pill, App Library pods/search, Edit buttons & menus
    IOS18FeatHomeWidgetsClock   = (1u << 8),  // Widgets glass removal & classic live Clock dial
    IOS18FeatClassicAppZoom     = (1u << 9),  // Classic app launch/close zoom (disable Genie)
    IOS18FeatLockClockActions   = (1u << 10), // Lock Screen clock metrics, quick actions & cover glass off
    IOS18FeatLockPasscode       = (1u << 11), // Passcode frosted blur background & classic keypad
    IOS18FeatNotifPlayer        = (1u << 12), // Notification platters & Lock Screen media player
    IOS18FeatControlCenter      = (1u << 13), // Control Center materials, sliders & media session
    IOS18FeatPosterEditor       = (1u << 14), // PosterBoard editor glass picker & layout restoration
    IOS18FeatAppPhone           = (1u << 15), // Phone 5-tab layout & classic keypad
    IOS18FeatAppCalculator      = (1u << 16), // Calculator flat matte buttons (Basic & Scientific)
    IOS18FeatAppSafari          = (1u << 17), // Safari status bar, bottom chrome & System Blue icons
    IOS18FeatAppMusic           = (1u << 18), // Apple Music docked mini-player, buttons & avatar
    IOS18FeatLegacyBlur         = (1u << 19), // Fixed-light recipe-19 blur (default OFF)
    IOS18FeatDebugLog           = (1u << 20), // Opt-in diagnostic disk logging (default OFF)
    IOS18FeatAutoAdaptation     = (1u << 21), // Adaptive device & layout metrics (default ON)
    IOS18FeatSafeModeGuard      = (1u << 22), // Crash-loop safe mode protection (default ON)
    IOS18FeatFollowLowPower     = (1u << 23), // Reduce non-critical work in Low Power Mode (default ON)
    IOS18FeatExternalIcons      = (1u << 25),  // Yield icon styling to an external theme engine
    IOS18FeatAdaptiveCache      = (1u << 24), // Adaptive cross-process cache budgets (default ON)
};

enum : uint32_t {
    IOS18FeatIconPipelineMask =
        IOS18FeatClassicSystemIcons | IOS18FeatThirdPartyDeGlass | IOS18FeatClassicIconGeom,

    IOS18FeatDefaultMask =
        IOS18FeatGlobalCompat |
        IOS18FeatVisualEffects |
        IOS18FeatClassicSystemIcons |
        IOS18FeatThirdPartyDeGlass |
        IOS18FeatClassicIconGeom |
        IOS18FeatHomeDock |
        IOS18FeatHomeFolders |
        IOS18FeatHomeSearchLibrary |
        IOS18FeatHomeWidgetsClock |
        IOS18FeatClassicAppZoom |
        IOS18FeatLockClockActions |
        IOS18FeatLockPasscode |
        IOS18FeatNotifPlayer |
        IOS18FeatControlCenter |
        IOS18FeatPosterEditor |
        IOS18FeatAppPhone |
        IOS18FeatAppCalculator |
        IOS18FeatAppSafari |
        IOS18FeatAppMusic |
        IOS18FeatAutoAdaptation |
        IOS18FeatSafeModeGuard |
        IOS18FeatFollowLowPower |
        IOS18FeatAdaptiveCache,
};

static inline BOOL IOS18PrefsFlagFileExists(const char *key) {
    if (!key || !*key) return NO;
    char path[128];
    int n = snprintf(path, sizeof(path), "/private/var/tmp/ios18spec.%s", key);
    if (n <= 0 || (size_t)n >= sizeof(path)) return NO;
    return access(path, F_OK) == 0;
}

static inline BOOL IOS18PrefsBool(NSDictionary *dict, NSString *key, BOOL defaultVal) {
    if (!dict) return defaultVal;
    id v = dict[key];
    if (!v || v == [NSNull null]) return defaultVal;
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return defaultVal;
}

static inline NSInteger IOS18PrefsInteger(NSDictionary *dict, NSString *key, NSInteger defaultVal) {
    if (!dict) return defaultVal;
    id v = dict[key];
    if (!v || v == [NSNull null]) return defaultVal;
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return defaultVal;
}

static inline AGPerformanceProfile IOS18PrefsPerformanceProfile(NSDictionary *dict) {
    return AGClampPerformanceProfile((int32_t)IOS18PrefsInteger(dict, @"performanceProfile", AGPerfProfileAutomatic));
}

static inline BOOL IOS18BundleIsExcluded(NSDictionary *dict, NSString *bundleID) {
    if (!dict || !bundleID.length) return NO;
    id raw = dict[@"excludedBundleIDs"];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)raw) {
            if ([item isKindOfClass:[NSString class]] &&
                [(NSString *)item caseInsensitiveCompare:bundleID] == NSOrderedSame) {
                return YES;
            }
        }
    } else if ([raw isKindOfClass:[NSString class]] && ((NSString *)raw).length > 0) {
        NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@",\n; "];
        for (NSString *part in [(NSString *)raw componentsSeparatedByCharactersInSet:seps]) {
            if (part.length && [part caseInsensitiveCompare:bundleID] == NSOrderedSame) {
                return YES;
            }
        }
    }
    return NO;
}

// Safely parse a plist file ensuring the root object is a valid NSDictionary.
static inline NSDictionary *IOS18ReadPlistDictionarySafe(NSString *path, BOOL *outCorrupt) {
    if (outCorrupt) *outCorrupt = NO;
    if (!path.length || access(path.fileSystemRepresentation, R_OK) != 0) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length) {
        if (outCorrupt) *outCorrupt = YES;
        return nil;
    }
    NSError *err = nil;
    id obj = [NSPropertyListSerialization propertyListWithData:data
                                                       options:NSPropertyListImmutable
                                                        format:NULL
                                                         error:&err];
    if (!obj || err || ![obj isKindOfClass:[NSDictionary class]]) {
        if (outCorrupt) *outCorrupt = YES;
        return nil;
    }
    return (NSDictionary *)obj;
}

// Keep both settings panels on the same binary encoding. Writing the same
// bytes to both files also lets SpringBoard skip an unchanged mirror by stat.
static inline NSData *IOS18SerializePrefs(NSDictionary *dict) {
    if (!dict || ![dict isKindOfClass:[NSDictionary class]]) return nil;
    return [NSPropertyListSerialization dataWithPropertyList:dict
                                                     format:NSPropertyListBinaryFormat_v1_0
                                                    options:0 error:nil];
}

static inline BOOL IOS18WritePrefsMirror(NSData *data, NSString *path) {
    if (!data.length || !path.length || ![data writeToFile:path atomically:YES]) return NO;
    return chmod(path.fileSystemRepresentation, 0644) == 0;
}

// Unified validated loader shared by SettingsPanel, AntiglassRootListController, and runtime readers.
// Falls back to mirror if canonical is absent or corrupt, never crashes on malformed plists.
static inline NSDictionary<NSString *, id> *IOS18LoadValidatedPrefsAtPaths(NSString *canonical,
                                                                          NSString *mirror,
                                                                          BOOL *outCanonicalCorrupt) {
    BOOL corrupt = NO;
    NSDictionary *disk = IOS18ReadPlistDictionarySafe(canonical, &corrupt);
    if (outCanonicalCorrupt) *outCanonicalCorrupt = corrupt;
    if (!disk) {
        BOOL mirrorCorrupt = NO;
        disk = IOS18ReadPlistDictionarySafe(mirror, &mirrorCorrupt);
        // A damaged store is not proof that the user opted back into icon
        // replacement. Preserve ordinary defaults on a clean first install.
        if (!disk && (corrupt || mirrorCorrupt))
            return @{@"preferSnowBoardIcons": @YES};
    }
    // Consumers read an immutable snapshot. Copy only when an edit changes it.
    return disk ?: @{};
}

static inline NSDictionary<NSString *, id> *IOS18LoadValidatedPrefs(BOOL *outCanonicalCorrupt) {
    return IOS18LoadValidatedPrefsAtPaths(kIOS18PrefsCanonicalPath, kIOS18PrefsMirrorPath, outCanonicalCorrupt);
}

// Unified validated saver shared by BOTH settings panels.
// Checks canonical write, mirror consistency, and optional CFPreferences sync.
// Returns YES only if durable storage actually succeeded without creating a divergent mirror.
static inline BOOL AGStorePrefsAtPaths(NSDictionary *dict, NSArray *removed,
                                      NSString *canonical, NSString *mirror,
                                      BOOL syncCFPrefs, BOOL *needsRepair) {
    if (needsRepair) *needsRepair = NO;
    NSData *data = IOS18SerializePrefs(dict);
    if (!data.length) return NO;

    BOOL canonicalSaved = NO;
    if (canonical.length) {
        canonicalSaved = [data writeToFile:canonical atomically:YES];
        if (canonicalSaved) {
            chmod(canonical.fileSystemRepresentation, 0644);
        }
    }

    // Never allow a mirror-only save to silently diverge from an existing readable canonical plist.
    BOOL canonicalExistsAndValid = NO;
    if (!canonicalSaved && canonical.length && access(canonical.fileSystemRepresentation, F_OK) == 0) {
        BOOL corrupt = NO;
        NSDictionary *existing = IOS18ReadPlistDictionarySafe(canonical, &corrupt);
        canonicalExistsAndValid = (existing != nil && !corrupt);
    }

    if (canonicalSaved && syncCFPrefs) {
        CFPreferencesSetMultiple((__bridge CFDictionaryRef)dict,
                                 (__bridge CFArrayRef)removed,
                                 (__bridge CFStringRef)kIOS18PrefsDomain,
                                 kCFPreferencesCurrentUser,
                                 kCFPreferencesAnyHost);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kIOS18PrefsDomain);
    }

    BOOL mirrored = NO;
    if (mirror.length && (canonicalSaved || !canonicalExistsAndValid)) {
        mirrored = IOS18WritePrefsMirror(data, mirror);
    }

    // App-specific edits normally bypass SpringBoard. Preserve its existing
    // repair path if the canonical save succeeded but the mirror failed.
    if (needsRepair) *needsRepair = canonicalSaved && !mirrored;
    return canonicalSaved || (mirrored && !canonicalExistsAndValid);
}

static inline BOOL IOS18SaveValidatedPrefsAtPaths(NSDictionary *dict, NSString *canonical,
                                                  NSString *mirror, BOOL syncCFPrefs) {
    BOOL repair;
    BOOL ok = AGStorePrefsAtPaths(dict, nil, canonical, mirror, syncCFPrefs, &repair);
    if (ok && repair && syncCFPrefs) notify_post(kIOS18PrefsChangedNotify);
    return ok;
}

// Unified validated reset shared by both settings panels.
static inline BOOL IOS18ResetValidatedPrefsAtPaths(NSString *canonical,
                                                   NSString *mirror,
                                                   BOOL syncCFPrefs) {
    if (syncCFPrefs) {
        [[NSUserDefaults standardUserDefaults] removePersistentDomainForName:kIOS18PrefsDomain];
        CFPreferencesAppSynchronize((__bridge CFStringRef)kIOS18PrefsDomain);
    }

    BOOL canonicalOK = YES;
    if (canonical.length && access(canonical.fileSystemRepresentation, F_OK) == 0) {
        if (unlink(canonical.fileSystemRepresentation) != 0 && errno != ENOENT) {
            // Fallback: overwrite with empty plist if directory denies unlink.
            NSData *empty = IOS18SerializePrefs(@{});
            canonicalOK = empty.length && [empty writeToFile:canonical atomically:YES];
            if (canonicalOK) chmod(canonical.fileSystemRepresentation, 0644);
        }
    }

    BOOL mirrorOK = YES;
    if (mirror.length && access(mirror.fileSystemRepresentation, F_OK) == 0) {
        if (unlink(mirror.fileSystemRepresentation) != 0 && errno != ENOENT) {
            NSData *empty = IOS18SerializePrefs(@{});
            mirrorOK = IOS18WritePrefsMirror(empty, mirror);
        }
    }
    return canonicalOK && mirrorOK;
}

static inline BOOL IOS18ResetValidatedPrefs(BOOL syncCFPrefs) {
    return IOS18ResetValidatedPrefsAtPaths(kIOS18PrefsCanonicalPath, kIOS18PrefsMirrorPath, syncCFPrefs);
}

// SpringBoard can repair a missing mirror, including legacy XML preferences.
static inline void IOS18SyncPrefsMirrorAtPaths(NSString *source, NSString *destination) {
    struct stat primary, mirror;
    if (stat(source.fileSystemRepresentation, &primary) != 0) return;
    BOOL exists = stat(destination.fileSystemRepresentation, &mirror) == 0 &&
        (mirror.st_mode & S_IROTH) != 0;
    if (exists && mirror.st_size == primary.st_size &&
        (mirror.st_mtimespec.tv_sec > primary.st_mtimespec.tv_sec ||
         (mirror.st_mtimespec.tv_sec == primary.st_mtimespec.tv_sec &&
          mirror.st_mtimespec.tv_nsec >= primary.st_mtimespec.tv_nsec))) return;

    BOOL corrupt = NO;
    NSDictionary *dict = IOS18ReadPlistDictionarySafe(source, &corrupt);
    if (!dict) return;
    if (exists) {
        BOOL mirrorCorrupt = NO;
        NSDictionary *existingMirror = IOS18ReadPlistDictionarySafe(destination, &mirrorCorrupt);
        if (!mirrorCorrupt && [dict isEqual:existingMirror]) return;
    }
    IOS18WritePrefsMirror(IOS18SerializePrefs(dict), destination);
}

static inline void IOS18SyncPrefsMirror(void) {
    IOS18SyncPrefsMirrorAtPaths(kIOS18PrefsCanonicalPath, kIOS18PrefsMirrorPath);
}

// Installation is only a hint, never evidence of an active theme. An
// explicit choice wins, including when the engine is installed but disabled.
static inline BOOL IOS18ResolveExternalIcons(NSDictionary *dict, BOOL installed) {
    id choice = dict[@"preferSnowBoardIcons"];
    if (!choice) return installed;
    if (![choice isKindOfClass:NSNumber.class]) return YES;
    return [choice boolValue];
}

static inline BOOL IOS18ExternalIcons(NSDictionary *dict) {
    return IOS18ResolveExternalIcons(dict, !dict[@"preferSnowBoardIcons"] &&
                                     IOS18PrefsFlagFileExists("snowboard"));
}

static inline BOOL AGStylesClock(uint32_t mask) {
    return (mask & IOS18FeatHomeWidgetsClock) && !(mask & IOS18FeatExternalIcons);
}

// The UI library consumes power state only for the live Clock and diagnostics.
// IconServices has a separate monitor for adaptive per-process budgets.
static inline BOOL AGNeedsUIPowerMonitor(BOOL springBoard, uint32_t mask) {
    return (mask & IOS18FeatDebugLog) || (springBoard && AGStylesClock(mask));
}

static inline BOOL IOS18ShouldSyncIconMirror(uint32_t before, uint32_t after) {
    return !(before & IOS18FeatClassicSystemIcons) && (after & IOS18FeatClassicSystemIcons);
}

typedef enum {
    AGIconsUnchanged, AGIconsDropPrivate, AGIconsReconcileShared
} AGIconCacheAction;

static inline AGIconCacheAction AGIconAction(BOOL agent, BOOL external, BOOL force, BOOL changed) {
    if (!force && !changed) return AGIconsUnchanged;
    return agent && !external ? AGIconsReconcileShared : AGIconsDropPrivate;
}

// This is the complete subset of settings consumed by the icon library.
static inline uint32_t IOS18IconPreferences(NSDictionary *dict) {
    uint32_t mask = IOS18PrefsBool(dict, @"debugLog", NO) ? IOS18FeatDebugLog : 0;
    if (IOS18ExternalIcons(dict)) return mask | IOS18FeatExternalIcons;
    if (IOS18PrefsBool(dict, @"classicSystemIcons", YES))  mask |= IOS18FeatClassicSystemIcons;
    if (IOS18PrefsBool(dict, @"thirdPartyDeGlass", YES))   mask |= IOS18FeatThirdPartyDeGlass;
    if (IOS18PrefsBool(dict, @"classicIconGeometry", YES)) mask |= IOS18FeatClassicIconGeom;
    return mask;
}

static inline BOOL IOS18IconRenderingChanged(uint32_t before, uint32_t after) {
    return ((before ^ after) & IOS18FeatIconPipelineMask) != 0;
}

// Only keys whose hooks are installed in a single process belong here.
// Keep the global channel for resets, unknown keys and mixed edits.
static inline const char *AGLocalPrefsChannel(NSDictionary *before, NSDictionary *after) {
    if (!after.count || after.count < before.count || after.count > before.count + 1) return NULL;
    NSString *changed = nil;
    for (NSString *key in after) {
        id old = before[key], next = after[key];
        if (old == next || [next isEqual:old]) continue;
        if (changed || ![key isKindOfClass:NSString.class] || ![next isKindOfClass:NSNumber.class])
            return NULL;
        changed = key;
    }
    // A same-size edit must replace a value, never remove and add keys.
    if (!changed || (after.count == before.count && !before[changed])) return NULL;
    if ([changed isEqual:@"homeDock"] || [changed isEqual:@"homeFolders"] ||
        [changed isEqual:@"homeWidgetsAndClock"] || [changed isEqual:@"classicAppZoom"] ||
        [changed isEqual:@"controlCenter"]) return kAGShellPrefsNotify;
    if ([changed isEqual:@"appPhone"]) return kAGPhonePrefsNotify;
    if ([changed isEqual:@"appCalculator"]) return kAGCalculatorPrefsNotify;
    if ([changed isEqual:@"appSafari"]) return kAGSafariPrefsNotify;
    if ([changed isEqual:@"appMusic"]) return kAGMusicPrefsNotify;
    return NULL;
}

static inline BOOL AGAcceptIconUpdate(BOOL yieldOnly, NSDictionary *saved) {
    return !yieldOnly || IOS18ExternalIcons(saved);
}

static inline void AGNotifyPrefsChange(NSDictionary *before, NSDictionary *after, BOOL repairMirror) {
    const char *channel = repairMirror ? NULL : AGLocalPrefsChannel(before, after);
    if (channel && notify_post(channel) == NOTIFY_STATUS_OK) return;
    notify_post(kIOS18PrefsChangedNotify);
    uint32_t oldIcons = IOS18IconPreferences(before);
    uint32_t newIcons = IOS18IconPreferences(after);
    BOOL themeChanged = ((oldIcons ^ newIcons) & IOS18FeatExternalIcons) != 0;
    BOOL yield = themeChanged && (newIcons & IOS18FeatExternalIcons);
    if (!IOS18PrefsBool(before, @"enabled", YES)) oldIcons = 0;
    if (!IOS18PrefsBool(after, @"enabled", YES)) newIcons = 0;
    BOOL budgetChanged = (newIcons & IOS18FeatIconPipelineMask) &&
        (IOS18PrefsPerformanceProfile(before) != IOS18PrefsPerformanceProfile(after) ||
         IOS18PrefsBool(before, @"adaptiveCacheBudget", YES) != IOS18PrefsBool(after, @"adaptiveCacheBudget", YES) ||
         IOS18PrefsBool(before, @"followLowPowerMode", YES) != IOS18PrefsBool(after, @"followLowPowerMode", YES));
    if (oldIcons != newIcons || themeChanged || budgetChanged) {
        notify_post(kIOS18IconPrefsChangedNotify);
    }
    // Yield immediately. Returning ownership still follows explicit Apply.
    if (yield) notify_post(kAGYieldIconsNotify);
}

static inline void IOS18PostPrefsChange(NSDictionary *before, NSDictionary *after) {
    AGNotifyPrefsChange(before, after, NO);
}

// Both Settings controllers run on the main thread. A visible panel can outlive
// another panel's save, so always apply the user's explicit edits to disk state.
// NSNull requests removal, including from CFPreferences. No writes on a match.
static inline NSDictionary *AGCommitEditsAtPaths(NSDictionary *edits, NSDictionary *displayed,
                                                 NSString *canonical, NSString *mirror,
                                                 BOOL syncCFPrefs, BOOL *stale) {
    NSDictionary *current = IOS18LoadValidatedPrefsAtPaths(canonical, mirror, NULL);
    if (stale) *stale = ![current isEqual:displayed];
    NSMutableDictionary *next = nil;
    NSMutableArray *removed = nil;
    for (NSString *key in edits) {
        id value = edits[key] == NSNull.null ? nil : edits[key];
        id old = current[key];
        if (old == value || [old isEqual:value]) continue;
        if (!next) next = [current mutableCopy];
        if (value) {
            next[key] = value;
        } else {
            [next removeObjectForKey:key];
            if (!removed) removed = [NSMutableArray array];
            [removed addObject:key];
        }
    }
    if (!next) return current;
    BOOL repair;
    if (!AGStorePrefsAtPaths(next, removed, canonical, mirror, syncCFPrefs, &repair)) return nil;
    AGNotifyPrefsChange(current, next, repair);
    return next;
}

static inline NSDictionary *AGCommitEdits(NSDictionary *edits, NSDictionary *displayed, BOOL *stale) {
    return AGCommitEditsAtPaths(edits, displayed, kIOS18PrefsCanonicalPath, kIOS18PrefsMirrorPath, YES, stale);
}

static inline NSDictionary *AGCompatibilityResetEdits(void) {
    return @{@"autoAdaptation": NSNull.null, @"safeModeEnabled": NSNull.null,
             @"performanceProfile": NSNull.null, @"followLowPowerMode": NSNull.null,
             @"adaptiveCacheBudget": NSNull.null, @"excludedBundleIDs": NSNull.null};
}

// Only the agent listens for Apply. Compare against its running configuration
// even when the user left Settings or toggled an option back before applying.
static inline void IOS18ApplyAndRespring(int64_t delay) {
    notify_post(kIOS18ApplyIconsNotify);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay), dispatch_get_main_queue(), ^{
        notify_post(kIOS18RespringNotify);
    });
}

static inline void IOS18RefreshIconCaches(void) {
    notify_post(kIOS18PurgeNotify);
    notify_post(kIOS18RefreshSBNotify);
}

static inline void IOS18ReleaseUnusedCaches(void) {
    notify_post(kIOS18ReleaseCachesNotify);
}

static inline uint32_t IOS18MaskFromPrefsDictionary(NSDictionary *dict, BOOL iconsOnly) {
    if (!IOS18PrefsBool(dict, @"enabled", YES)) return IOS18FeatNone;

    uint32_t m = IOS18IconPreferences(dict);
    if (!(m & IOS18FeatDebugLog) &&
        (IOS18PrefsFlagFileExists("debug") || IOS18PrefsFlagFileExists("debugis"))) {
        m |= IOS18FeatDebugLog;
    }
    if (IOS18PrefsBool(dict, @"followLowPowerMode", YES))  m |= IOS18FeatFollowLowPower;
    if (IOS18PrefsBool(dict, @"adaptiveCacheBudget", YES)) m |= IOS18FeatAdaptiveCache;

    // The headless library never consults app, shell or blur preferences.
    if (iconsOnly) return m;

    if (IOS18PrefsBool(dict, @"globalCompat", YES))              m |= IOS18FeatGlobalCompat;
    if (IOS18PrefsBool(dict, @"visualEffects", YES))             m |= IOS18FeatVisualEffects;
    if (IOS18PrefsBool(dict, @"homeDock", YES))                  m |= IOS18FeatHomeDock;
    if (IOS18PrefsBool(dict, @"homeFolders", YES))               m |= IOS18FeatHomeFolders;
    if (IOS18PrefsBool(dict, @"homeSearchAndLibrary", YES))      m |= IOS18FeatHomeSearchLibrary;
    if (IOS18PrefsBool(dict, @"homeWidgetsAndClock", YES))       m |= IOS18FeatHomeWidgetsClock;
    if (IOS18PrefsBool(dict, @"classicAppZoom", YES))            m |= IOS18FeatClassicAppZoom;
    if (IOS18PrefsBool(dict, @"lockScreenClockAndActions", YES)) m |= IOS18FeatLockClockActions;
    if (IOS18PrefsBool(dict, @"lockScreenPasscode", YES))        m |= IOS18FeatLockPasscode;
    if (IOS18PrefsBool(dict, @"notificationsAndPlayer", YES))    m |= IOS18FeatNotifPlayer;
    if (IOS18PrefsBool(dict, @"controlCenter", YES))             m |= IOS18FeatControlCenter;
    if (IOS18PrefsBool(dict, @"posterEditor", YES))              m |= IOS18FeatPosterEditor;
    if (IOS18PrefsBool(dict, @"appPhone", YES))                  m |= IOS18FeatAppPhone;
    if (IOS18PrefsBool(dict, @"appCalculator", YES))             m |= IOS18FeatAppCalculator;
    if (IOS18PrefsBool(dict, @"appSafari", YES))                 m |= IOS18FeatAppSafari;
    if (IOS18PrefsBool(dict, @"appMusic", YES))                  m |= IOS18FeatAppMusic;
    if (IOS18PrefsBool(dict, @"autoAdaptation", YES))            m |= IOS18FeatAutoAdaptation;
    if (IOS18PrefsBool(dict, @"safeModeEnabled", YES))           m |= IOS18FeatSafeModeGuard;
    if (IOS18PrefsBool(dict, @"legacyBlur", NO) || IOS18PrefsFlagFileExists("legacyblur")) {
        m |= IOS18FeatLegacyBlur;
    }
    return m;
}

// The UI constructor checks the disable file before touching any settings
// or installing callbacks. Do not repeat that file lookup on its first load.
static inline uint32_t IOS18ReadPrefsMask(BOOL iconsOnly) {
    NSDictionary *dict = IOS18LoadValidatedPrefs(NULL);
    return IOS18MaskFromPrefsDictionary(dict, iconsOnly);
}

static inline uint32_t IOS18LoadFeatureMask(BOOL iconsOnly) {
    return IOS18PrefsFlagFileExists("disable") ? IOS18FeatNone : IOS18ReadPrefsMask(iconsOnly);
}
