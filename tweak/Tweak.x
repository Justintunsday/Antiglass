//
// Tweak.x — antiglass (v0.1.2 Beta)
// Core runtime entry point, strict OS version gating (iOS 26.0 .. 27.0.1),
// crash-loop Safe Mode guard, idempotent feature hooks, adaptive device helpers,
// incremental sandbox icon mirror, and event-driven memory/power management.
//

#import "Common.h"
#import "IconMirror.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <notify.h>
#import <os/lock.h>
#import <string.h>
#import <substrate.h>
#import <sys/stat.h>

_Atomic(uint32_t) kIOS18FeatureMask = IOS18FeatDefaultMask;
_Atomic(uint8_t) kAGPerfProfile = AGPerfProfileAutomatic;
_Atomic(bool) kAGSafeModeActive = false;
BOOL kIsSystemShellProcess = NO;
BOOL kIsPosterProcess = NO;
BOOL kIsSpotlightProcess = NO;
BOOL kSkipCompatDesign = NO;
IOS18ProcessKind kIOS18ProcKind = IOS18ProcOther;

// ============================================================================
// Structured English Diagnostic Logging (Zero Disk I/O When Disabled)
// ============================================================================
void IOS18LogStructured(AGLogLevel level, const char *module, NSString *line) {
    if (!IOS18FeatOn(IOS18FeatDebugLog) || !line.length) return;
    AGWriteStructuredLog(kAGMainLogPath, level, module, line);
}

void IOS18DebugLog(NSString *line) {
    IOS18LogStructured(AGLogLevelInfo, "Core", line);
}

// ============================================================================
// Shared Low-Overhead Runtime Helpers
// ============================================================================
@protocol IOS18GlassEffectTintProto <NSObject>
@optional
- (UIColor *)tintColor;
@end

UIColor *IOS18GlassEffectTintColor(UIVisualEffect *effect) {
    if (!effect || ![effect respondsToSelector:@selector(tintColor)]) return nil;
    UIColor *tint = [(id<IOS18GlassEffectTintProto>)effect tintColor];
    if ([tint isKindOfClass:[UIColor class]]) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        BOOL ok = [tint getRed:&r green:&g blue:&b alpha:&a];
        CGFloat ca = ok ? a : CGColorGetAlpha(tint.CGColor);
        if (ca > 0.01) return tint;
    }
    return nil;
}

// Fast-path UIGlassEffect classifier: 2 pointer/ISA checks skip 99.9% of calls
// (UIBlurEffect & UIVibrancyEffect) with zero NSStringFromClass allocations.
uint8_t IOS18ClassifyGlassEffect(UIVisualEffect *effect) {
    if (!effect) return 0;
    static Class sBlurCls = Nil;
    static Class sVibCls = Nil;
    static Class sGlassCls = Nil;
    static Class sGlassContainerCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sBlurCls = [UIBlurEffect class];
        sVibCls = [UIVibrancyEffect class];
        sGlassCls = NSClassFromString(@"UIGlassEffect");
        sGlassContainerCls = NSClassFromString(@"UIGlassContainerEffect");
    });
    Class cls = object_getClass(effect);
    if (cls == sBlurCls || cls == sVibCls) return 0;
    if (sGlassContainerCls && [effect isKindOfClass:sGlassContainerCls]) return 2;
    if (sGlassCls && [effect isKindOfClass:sGlassCls]) return 1;
    if ([effect isKindOfClass:sBlurCls] || [effect isKindOfClass:sVibCls]) return 0;
    const char *cname = class_getName(cls);
    if (cname) {
        if (strstr(cname, "GlassContainerEffect")) return 2;
        if (strstr(cname, "GlassEffect")) return 1;
    }
    return 0;
}

UIVisualEffect *IOS18ClassicBlurForGlass(void) {
    if (UIAccessibilityIsReduceTransparencyEnabled()) return nil;
    UIBlurEffectStyle style = UIAccessibilityDarkerSystemColorsEnabled()
        ? UIBlurEffectStyleSystemThinMaterial
        : UIBlurEffectStyleSystemUltraThinMaterial;
    return [UIBlurEffect effectWithStyle:style];
}

BOOL IOS18IsViewGlassObject(id obj) {
    if (!obj) return NO;
    static Class sViewGlassCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sViewGlassCls = NSClassFromString(@"_UIViewGlass");
    });
    if (sViewGlassCls && [obj isKindOfClass:sViewGlassCls]) return YES;
    const char *cname = class_getName(object_getClass(obj));
    return cname && (strstr(cname, "ViewGlass") != NULL || strstr(cname, "GlassGroup") != NULL);
}

void IOS18ClearViewGlass(UIView *v) {
    if (!v || ![v respondsToSelector:@selector(_setBackground:)]) return;
    if (![v respondsToSelector:@selector(_background)] || IOS18IsViewGlassObject([v _background])) {
        [v _setBackground:nil];
    }
}

void IOS18HideGlassSubviews(UIView *v) {
    if (!v) return;
    for (UIView *sub in v.subviews) {
        if (sub.hidden || sub.tag == kIOS18ClassicBlurTag) continue;
        const char *cname = class_getName(object_getClass(sub));
        if (cname && (strstr(cname, "Glass") != NULL ||
                      strstr(cname, "Rim") != NULL ||
                      strstr(cname, "Specular") != NULL)) {
            sub.hidden = YES;
            sub.alpha = 0.0;
        }
    }
}

void IOS18SetContinuousCornerRadius(UIView *v, CGFloat radius) {
    if (!v || !isfinite(radius) || radius < 0.0) return;
    if ([v respondsToSelector:@selector(_setContinuousCornerRadius:)]) {
        if ([v respondsToSelector:@selector(_continuousCornerRadius)] &&
            fabs([v _continuousCornerRadius] - radius) < 0.01) {
            return;
        }
        [v _setContinuousCornerRadius:radius];
    } else {
        CALayer *layer = v.layer;
        if (fabs(layer.cornerRadius - radius) >= 0.01) layer.cornerRadius = radius;
        if (layer.cornerCurve != kCACornerCurveContinuous) layer.cornerCurve = kCACornerCurveContinuous;
        if (!v.clipsToBounds) v.clipsToBounds = YES;
    }
}

UIUserInterfaceStyle IOS18MaterialUserInterfaceStyleForView(UIView *view) {
    UITraitCollection *traits = view.traitCollection;
    static BOOL sHasSBHHelper = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sHasSBHHelper = [UITraitCollection respondsToSelector:@selector(sbh_materialUserInterfaceStyleFromTraitCollection:)];
    });
    if (traits && sHasSBHHelper) {
        return [UITraitCollection sbh_materialUserInterfaceStyleFromTraitCollection:traits];
    }
    return traits ? traits.userInterfaceStyle : UIUserInterfaceStyleUnspecified;
}

static char kIOS18FrostedBackdropAssocKey;

void IOS18FrostedBackdropInRect(UIView *hostView, CGRect frame, CGFloat cornerRadius, CGFloat whiteAlpha, UIBlurEffectStyle style) {
    if (!hostView || hostView.bounds.size.width < 1.0 || hostView.bounds.size.height < 1.0) return;

    UIView *classicBlur = objc_getAssociatedObject(hostView, &kIOS18FrostedBackdropAssocKey);
    if (!classicBlur) {
        static Class sMTCls = Nil;
        static BOOL sMTHasRecipe = NO;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            sMTCls = NSClassFromString(@"MTMaterialView");
            sMTHasRecipe = sMTCls && [sMTCls respondsToSelector:@selector(materialViewWithRecipe:)];
        });
        BOOL legacyBlur = IOS18FeatOn(IOS18FeatLegacyBlur);
        if (legacyBlur && sMTHasRecipe) {
            MTMaterialView *mt = [sMTCls materialViewWithRecipe:19];
            if ([mt respondsToSelector:@selector(setBlurEnabled:)]) [mt setBlurEnabled:YES];
            if ([mt respondsToSelector:@selector(setWeighting:)]) mt.weighting = 1.0;
            mt.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
            classicBlur = mt;
        }
        if (!classicBlur) {
            UIBlurEffect *blur = [UIBlurEffect effectWithStyle:style];
            UIVisualEffectView *vev = [[UIVisualEffectView alloc] initWithEffect:blur];
            if (legacyBlur) {
                vev.contentView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:whiteAlpha];
            }
            classicBlur = vev;
        }
        classicBlur.tag = kIOS18ClassicBlurTag;
        classicBlur.userInteractionEnabled = NO;
        classicBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        classicBlur.layer.cornerCurve = kCACornerCurveContinuous;
        classicBlur.clipsToBounds = YES;
        [hostView insertSubview:classicBlur atIndex:0];
        objc_setAssociatedObject(hostView, &kIOS18FrostedBackdropAssocKey, classicBlur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (classicBlur.superview != hostView) {
        [hostView insertSubview:classicBlur atIndex:0];
    } else if (hostView.subviews.firstObject != classicBlur) {
        [hostView sendSubviewToBack:classicBlur];
    }

    if (!CGRectEqualToRect(classicBlur.frame, frame)) classicBlur.frame = frame;
    if (fabs(classicBlur.layer.cornerRadius - cornerRadius) >= 0.01) classicBlur.layer.cornerRadius = cornerRadius;
    if (classicBlur.hidden) classicBlur.hidden = NO;
    if (classicBlur.alpha < 0.999) classicBlur.alpha = 1.0;
}

void IOS18EnsureFrostedBackdrop(UIView *hostView, CGFloat cornerRadius, CGFloat whiteAlpha, UIBlurEffectStyle style) {
    IOS18FrostedBackdropInRect(hostView, hostView.bounds, cornerRadius, whiteAlpha, style);
}

BOOL IOS18InCC(UIView *view) {
    static Class sCCContainerCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sCCContainerCls = NSClassFromString(@"CCUIContentModuleContentContainerView");
    });
    if (!sCCContainerCls) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:sCCContainerCls]) return YES;
    }
    return NO;
}

// Adaptive screen-size category fallback for unmapped iPhone profiles when MobileGestalt returns 0.
NSInteger IOS18FixScreenSizeCategory(UIScreen *screen, NSInteger orig) {
    if (orig != 0 || !screen) return orig;
    if (screen.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return orig;
    AGDeviceMetrics m;
    memset(&m, 0, sizeof(m));
    m.isPhone = true;
    m.portraitWidth = MIN(screen.bounds.size.width, screen.bounds.size.height);
    m.portraitHeight = MAX(screen.bounds.size.width, screen.bounds.size.height);
    m.displayScale = screen.scale;
    return (NSInteger)AGComputeScreenSizeCategoryFallback(&m, (int64_t)orig);
}

// ============================================================================
// 1. System-Wide Liquid Glass Opt-Out (Single-Pass Feature Flags + Cached Compat)
// ============================================================================
static inline BOOL IOS18FeatureIsGlassName(const char *f) {
    for (const char *p = f; *p; p++) {
        char c = *p;
        if (c == 'S' || c == 's') {
            if (p[1] == 'o' && strncmp(p + 2, "larium", 6) == 0) return YES;
        } else if (c == 'L') {
            if (p[1] == 'i' && strncmp(p + 2, "quidGlass", 9) == 0) return YES;
        } else if (c == 'E') {
            if (p[1] == 'n' && strncmp(p + 2, "hancedGlass", 11) == 0) return YES;
        }
    }
    return NO;
}

static BOOL (*orig_UISolariumEnabled)(void);
static BOOL hook_UISolariumEnabled(void) {
    return (IOS18FeatOn(IOS18FeatGlobalCompat) && !kSkipCompatDesign) ? NO
        : (orig_UISolariumEnabled ? orig_UISolariumEnabled() : NO);
}

static BOOL (*orig_os_feature_enabled_impl)(const char *domain, const char *feature);
static BOOL hook_os_feature_enabled_impl(const char *domain, const char *feature) {
    uint32_t mask = IOS18RuntimeFeatureMask();
    if (mask && feature) {
        if ((mask & IOS18FeatGlobalCompat) && IOS18FeatureIsGlassName(feature)) {
            return NO;
        }
        if (domain) {
            switch (kIOS18ProcKind) {
                case IOS18ProcSpringBoard:
                case IOS18ProcPoster:
                    if ((mask & IOS18FeatLockPasscode) &&
                        domain[0] == 'S' && strcmp(domain, "SpringBoard") == 0 &&
                        (strcmp(feature, "SUTU") == 0 || strcmp(feature, "Prism") == 0)) {
                        return NO;
                    }
                    break;
                case IOS18ProcPhone:
                    if ((mask & IOS18FeatAppPhone) &&
                        domain[0] == 'T' && strcmp(domain, "TelephonyUtilities") == 0 &&
                        strcmp(feature, "PhoneClassicNewFavorites") == 0) {
                        return NO;
                    }
                    break;
                case IOS18ProcSafari:
                    if ((mask & IOS18FeatAppSafari) &&
                        domain[0] == 'S' && strcmp(domain, "Safari") == 0 &&
                        (strcmp(feature, "slm") == 0 ||
                         strcmp(feature, "ctb") == 0 ||
                         strcmp(feature, "tc") == 0)) {
                        return NO;
                    }
                    break;
                case IOS18ProcMusic:
                    if ((mask & IOS18FeatAppMusic) && domain[0] == 'M') {
                        if (strcmp(domain, "Music") == 0) {
                            if (strcmp(feature, "bilby") == 0 ||
                                strcmp(feature, "joe") == 0 ||
                                strcmp(feature, "in_with_the_new") == 0) {
                                return NO;
                            }
                        } else if (strcmp(domain, "MusicKit") == 0) {
                            if (strcmp(feature, "library_pins") == 0) return NO;
                        } else if (strcmp(domain, "MusicUI") == 0) {
                            if (strcmp(feature, "account_hub") == 0) return NO;
                        }
                    }
                    break;
                default:
                    break;
            }
        }
    }
    return orig_os_feature_enabled_impl ? orig_os_feature_enabled_impl(domain, feature) : NO;
}

// Spotlight opts in to the UIKit key only while both switches are on.
// Its keyboard must keep the system feature flags and Solarium behavior.
static inline BOOL IOS18UseCompatibilityKey(void) {
    uint32_t mask = IOS18RuntimeFeatureMask();
    return (mask & IOS18FeatGlobalCompat) && (!kIsSpotlightProcess || (mask & IOS18FeatHomeSearchLibrary));
}

static CFTypeRef (*orig_CFBundleGetValueForInfoDictionaryKey)(CFBundleRef bundle, CFStringRef key);
static CFTypeRef hook_CFBundleGetValueForInfoDictionaryKey(CFBundleRef bundle, CFStringRef key) {
    if (IOS18UseCompatibilityKey() && bundle && key &&
        bundle == CFBundleGetMainBundle() &&
        CFEqual(key, CFSTR("UIDesignRequiresCompatibility"))) {
        return kCFBooleanTrue;
    }
    return orig_CFBundleGetValueForInfoDictionaryKey(bundle, key);
}

static CFDictionaryRef (*orig_CFBundleGetInfoDictionary)(CFBundleRef bundle);
static CFDictionaryRef hook_CFBundleGetInfoDictionary(CFBundleRef bundle) {
    CFDictionaryRef orig = orig_CFBundleGetInfoDictionary(bundle);
    if (IOS18UseCompatibilityKey() && bundle && orig && bundle == CFBundleGetMainBundle()) {
        if (CFDictionaryGetValue(orig, CFSTR("UIDesignRequiresCompatibility")) != kCFBooleanTrue) {
            static CFDictionaryRef sPatchedCFDict = NULL;
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                CFMutableDictionaryRef mut = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, orig);
                if (mut) {
                    CFDictionarySetValue(mut, CFSTR("UIDesignRequiresCompatibility"), kCFBooleanTrue);
                    sPatchedCFDict = mut;
                }
            });
            if (sPatchedCFDict) return sPatchedCFDict;
        }
    }
    return orig;
}

%group CompatBundleHooks
%hook NSBundle

- (id)objectForInfoDictionaryKey:(NSString *)key {
    if (IOS18UseCompatibilityKey() &&
        self == [NSBundle mainBundle] &&
        [key isEqualToString:@"UIDesignRequiresCompatibility"]) {
        return @YES;
    }
    return %orig(key);
}

- (NSDictionary<NSString *, id> *)infoDictionary {
    NSDictionary<NSString *, id> *orig = %orig;
    if (IOS18UseCompatibilityKey() && self == [NSBundle mainBundle] && orig) {
        if (![orig[@"UIDesignRequiresCompatibility"] boolValue]) {
            static os_unfair_lock sDictLock = OS_UNFAIR_LOCK_INIT;
            static NSDictionary<NSString *, id> *sLastOrig = nil;
            static NSDictionary<NSString *, id> *sLastPatched = nil;
            os_unfair_lock_lock(&sDictLock);
            if (sLastOrig == orig && sLastPatched) {
                NSDictionary<NSString *, id> *hit = sLastPatched;
                os_unfair_lock_unlock(&sDictLock);
                return hit;
            }
            os_unfair_lock_unlock(&sDictLock);

            NSMutableDictionary *mut = [orig mutableCopy];
            mut[@"UIDesignRequiresCompatibility"] = @YES;
            NSDictionary<NSString *, id> *patched = [mut copy];

            os_unfair_lock_lock(&sDictLock);
            sLastOrig = orig;
            sLastPatched = patched;
            os_unfair_lock_unlock(&sDictLock);
            return patched;
        }
    }
    return orig;
}

%end
%end // CompatBundleHooks

// ============================================================================
// 2. Public UIVisualEffectView L1 Rollback (Fast-Path UIGlassEffect -> UIBlurEffect)
// ============================================================================
%group GlassVisualEffectHooks
%hook UIVisualEffectView

- (instancetype)initWithEffect:(UIVisualEffect *)effect {
    if (IOS18FeatOn(IOS18FeatVisualEffects) && effect) {
        uint8_t kind = IOS18ClassifyGlassEffect(effect);
        if (kind == 2) {
            return %orig(nil);
        }
        if (kind == 1) {
            if (!kIsSystemShellProcess) {
                UIColor *tint = IOS18GlassEffectTintColor(effect);
                if (tint) {
                    UIVisualEffectView *v = %orig(nil);
                    if (v) v.backgroundColor = tint;
                    return v;
                }
            }
            UIVisualEffectView *v = %orig(IOS18ClassicBlurForGlass());
            if (v) v.backgroundColor = [UIColor clearColor];
            return v;
        }
    }
    return %orig(effect);
}

- (void)setEffect:(UIVisualEffect *)effect {
    if (IOS18FeatOn(IOS18FeatVisualEffects) && effect) {
        uint8_t kind = IOS18ClassifyGlassEffect(effect);
        if (kind == 2) {
            %orig(nil);
            return;
        }
        if (kind == 1) {
            if (!kIsSystemShellProcess) {
                UIColor *tint = IOS18GlassEffectTintColor(effect);
                if (tint) {
                    %orig(nil);
                    ((UIView *)self).backgroundColor = tint;
                    return;
                }
            }
            %orig(IOS18ClassicBlurForGlass());
            ((UIView *)self).backgroundColor = [UIColor clearColor];
            return;
        }
    }
    %orig(effect);
}

%end
%end // GlassVisualEffectHooks

// ============================================================================
// 3. SpringBoard Incremental Classic Icon Sandbox Mirror & Cache Purge Listener
// ============================================================================
static void IOS18SyncClassicIconsToSandboxMirror(void) {
    // SpringBoard runs unsandboxed as mobile and can read /var/mobile/Library/IOS18Icons.
    // Incrementally mirror valid PNGs (and prune removed ones) under /private/var/tmp/ios18spec-icons
    // so Seatbelt-sandboxed iconservicesagent sees additions, replacements, and deletions accurately.
    AGIconMirrorResult res = AGSyncIconMirrorDirectories("/var/mobile/Library/IOS18Icons",
                                                         "/private/var/tmp/ios18spec-icons");
    if (res.sourceInaccessible) {
        AGLogWarn("Icons", @"Source icon directory temporarily inaccessible; preserving existing mirror.");
        return;
    }
    if (res.skippedCorrupt > 0) {
        AGLogWarn("Icons", @"Skipped %zu invalid or corrupt icon PNG files during mirror sync.", res.skippedCorrupt);
    }
    if (res.updated > 0 || res.removed > 0) {
        AGLogInfo("Icons", @"Synchronized icon mirror (updated=%zu, removed=%zu).", res.updated, res.removed);
        notify_post(kIOS18PurgeNotify);
    }
}

@protocol IOS18SBIconRefreshProto <NSObject>
@optional
+ (id)sharedInstanceIfExists;
+ (id)sharedInstance;
- (id)iconManager;
- (id)iconImageCache;
- (id)folderIconImageCache;
- (void)purgeAllCachedImages;
- (void)purgeAllCachedFolderImages;
@end

static void IOS18PurgeSpringBoardIconCaches(void) {
    if (IOS18ExternalIcons(IOS18LoadValidatedPrefs(NULL))) {
        IOS18ReleaseSpringBoardHomeCaches();
        return;
    }
    // Re-sync mirror on explicit refresh so deleted/replaced icons take effect immediately.
    if (kIsSystemShellProcess && IOS18FeatOn(IOS18FeatClassicSystemIcons)) {
        IOS18SyncClassicIconsToSandboxMirror();
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (IOS18FeatOn(IOS18FeatExternalIcons)) return;
            Class ctrlCls = NSClassFromString(@"SBIconController");
            if (!ctrlCls) return;
            id ctrl = [ctrlCls respondsToSelector:@selector(sharedInstanceIfExists)]
                ? [(id<IOS18SBIconRefreshProto>)ctrlCls sharedInstanceIfExists]
                : ([ctrlCls respondsToSelector:@selector(sharedInstance)]
                    ? [(id<IOS18SBIconRefreshProto>)ctrlCls sharedInstance] : nil);
            id mgr = (ctrl && [ctrl respondsToSelector:@selector(iconManager)])
                ? [(id<IOS18SBIconRefreshProto>)ctrl iconManager] : nil;
            id imgCache = (mgr && [mgr respondsToSelector:@selector(iconImageCache)])
                ? [(id<IOS18SBIconRefreshProto>)mgr iconImageCache] : nil;
            id fldCache = (mgr && [mgr respondsToSelector:@selector(folderIconImageCache)])
                ? [(id<IOS18SBIconRefreshProto>)mgr folderIconImageCache] : nil;
            if (imgCache && [imgCache respondsToSelector:@selector(purgeAllCachedImages)]) {
                [(id<IOS18SBIconRefreshProto>)imgCache purgeAllCachedImages];
            }
            if (fldCache && [fldCache respondsToSelector:@selector(purgeAllCachedFolderImages)]) {
                [(id<IOS18SBIconRefreshProto>)fldCache purgeAllCachedFolderImages];
            }
        } @catch (__unused NSException *e) {}
    });
}

@protocol IOS18FBSystemServiceProto <NSObject>
@optional
+ (id)sharedInstance;
- (void)exitAndRelaunch:(BOOL)relaunch;
@end

static void IOS18TriggerCleanRespring(void) {
    IOS18SyncPrefsMirror();
    // Mark intentional respring so Safe Mode crash-loop detection never miscounts it.
    AGMarkIntentionalRespring();
    AGMarkSpringBoardBootHealthy();
    AGLogInfo("Core", @"Triggering intentional SpringBoard respring.");
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            Class fbCls = NSClassFromString(@"FBSystemService");
            id svc = (fbCls && [fbCls respondsToSelector:@selector(sharedInstance)])
                ? [(id<IOS18FBSystemServiceProto>)fbCls sharedInstance] : nil;
            if (svc && [svc respondsToSelector:@selector(exitAndRelaunch:)]) {
                [(id<IOS18FBSystemServiceProto>)svc exitAndRelaunch:YES];
                return;
            }
        } @catch (__unused NSException *e) {}
        _exit(0);
    });
}

// ============================================================================
// 4. Idempotent Hook Installation & Runtime Recovery
// ============================================================================
static atomic_bool sHookedFeatureFlags = false;
static atomic_bool sHookedVisualEffects = false;
static atomic_bool sHookedCompatBundle = false;

static void IOS18UpdateRegistryForMask(uint32_t mask, BOOL safeMode) {
    AGModuleStatus (^stateFor)(BOOL on) = ^AGModuleStatus(BOOL on) {
        if (safeMode) return AGModStatusSafeModeSuspended;
        return on ? AGModStatusActive : AGModStatusDisabled;
    };
    AGFeatureRegistrySetStatus(AGModGlobalCompat, stateFor((mask & IOS18FeatGlobalCompat) != 0 && !kSkipCompatDesign), NULL);
    AGFeatureRegistrySetStatus(AGModVisualEffects, stateFor((mask & IOS18FeatVisualEffects) != 0 && !kIsSpotlightProcess), NULL);
    if (kIOS18ProcKind == IOS18ProcSpringBoard) {
        AGFeatureRegistrySetStatus(AGModHomeScreen, stateFor((mask & IOS18FeatHomeDock) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModDock, stateFor((mask & IOS18FeatHomeDock) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModFolders, stateFor((mask & IOS18FeatHomeFolders) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModAppLibrary, stateFor((mask & IOS18FeatHomeSearchLibrary) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModWidgets, stateFor((mask & IOS18FeatHomeWidgetsClock) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModLockScreen, stateFor((mask & IOS18FeatLockClockActions) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModPasscode, stateFor((mask & IOS18FeatLockPasscode) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModNotificationCenter, stateFor((mask & IOS18FeatNotifPlayer) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModControlCenter, stateFor((mask & IOS18FeatControlCenter) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModWallpaperEditor, stateFor((mask & IOS18FeatPosterEditor) != 0), NULL);
    } else if (kIOS18ProcKind == IOS18ProcSpotlight) {
        AGFeatureRegistrySetStatus(AGModSpotlight, stateFor((mask & IOS18FeatHomeSearchLibrary) != 0), NULL);
    } else if (kIOS18ProcKind == IOS18ProcPoster) {
        AGFeatureRegistrySetStatus(AGModLockScreen, stateFor((mask & IOS18FeatLockClockActions) != 0), NULL);
        AGFeatureRegistrySetStatus(AGModWallpaperEditor, stateFor((mask & IOS18FeatPosterEditor) != 0), NULL);
    } else if (kIOS18ProcKind == IOS18ProcPhone) {
        AGFeatureRegistrySetStatus(AGModPhone, stateFor((mask & IOS18FeatAppPhone) != 0), NULL);
    } else if (kIOS18ProcKind == IOS18ProcCalculator) {
        AGFeatureRegistrySetStatus(AGModCalculator, stateFor((mask & IOS18FeatAppCalculator) != 0), NULL);
    } else if (kIOS18ProcKind == IOS18ProcSafari) {
        AGFeatureRegistrySetStatus(AGModSafari, stateFor((mask & IOS18FeatAppSafari) != 0), NULL);
    } else if (kIOS18ProcKind == IOS18ProcMusic) {
        AGFeatureRegistrySetStatus(AGModMusic, stateFor((mask & IOS18FeatAppMusic) != 0), NULL);
    }
}

static void IOS18EnsureHooksInstalledForMask(uint32_t mask, uint32_t previous) {
    if (!mask || atomic_load_explicit(&kAGSafeModeActive, memory_order_relaxed)) return;

    BOOL searchCompat = kIsSpotlightProcess && (mask & IOS18FeatHomeSearchLibrary);
    kSkipCompatDesign = kIsSystemShellProcess || (kIsSpotlightProcess && !searchCompat) ||
                        kIsPosterProcess || (kIOS18ProcKind == IOS18ProcIconServicesAgent);

    if (!kIsSpotlightProcess) {
        BOOL needFF = (mask & IOS18FeatGlobalCompat) != 0 ||
                      ((kIsSystemShellProcess || kIsPosterProcess) && (mask & IOS18FeatLockPasscode)) ||
                      (kIOS18ProcKind == IOS18ProcPhone && (mask & IOS18FeatAppPhone)) ||
                      (kIOS18ProcKind == IOS18ProcSafari && (mask & IOS18FeatAppSafari)) ||
                      (kIOS18ProcKind == IOS18ProcMusic && (mask & IOS18FeatAppMusic));
        if (needFF && !atomic_exchange(&sHookedFeatureFlags, true)) {
            void *ffSym = dlsym(RTLD_DEFAULT, "_os_feature_enabled_impl");
            if (ffSym) {
                MSHookFunction(ffSym,
                               (void *)hook_os_feature_enabled_impl,
                               (void **)&orig_os_feature_enabled_impl);
            }
        }
        if ((mask & IOS18FeatVisualEffects) && !atomic_exchange(&sHookedVisualEffects, true)) {
            %init(GlassVisualEffectHooks);
        }
    }

    if (!kSkipCompatDesign && (mask & IOS18FeatGlobalCompat) && !atomic_exchange(&sHookedCompatBundle, true)) {
        MSHookFunction((void *)CFBundleGetValueForInfoDictionaryKey,
                       (void *)hook_CFBundleGetValueForInfoDictionaryKey,
                       (void **)&orig_CFBundleGetValueForInfoDictionaryKey);
        MSHookFunction((void *)CFBundleGetInfoDictionary,
                       (void *)hook_CFBundleGetInfoDictionary,
                       (void **)&orig_CFBundleGetInfoDictionary);
        void *solSym = kIsSpotlightProcess ? NULL : dlsym(RTLD_DEFAULT, "_UISolariumEnabled");
        if (solSym) {
            MSHookFunction(solSym,
                           (void *)hook_UISolariumEnabled,
                           (void **)&orig_UISolariumEnabled);
        }
        %init(CompatBundleHooks);
    }

    switch (kIOS18ProcKind) {
        case IOS18ProcSpringBoard: {
            if (IOS18ShouldSyncIconMirror(previous, mask)) {
                IOS18SyncClassicIconsToSandboxMirror();
            }
            if (mask & IOS18FeatIconPipelineMask) {
                IOS18InitIconGlassOff();
            }
            if (mask & (IOS18FeatHomeDock | IOS18FeatHomeFolders |
                        IOS18FeatHomeSearchLibrary | IOS18FeatHomeWidgetsClock |
                        IOS18FeatClassicAppZoom | IOS18FeatIconPipelineMask)) {
                IOS18InitSpringBoardHome();
            }
            if (mask & IOS18FeatControlCenter) {
                IOS18InitControlCenter();
            }
            if (mask & (IOS18FeatLockClockActions | IOS18FeatPosterEditor)) {
                IOS18InitCoverSheetPoster();
            }
            if (mask & (IOS18FeatLockPasscode | IOS18FeatNotifPlayer)) {
                IOS18InitSpringBoardCoverSheet();
            }
            break;
        }
        case IOS18ProcSpotlight:
            if (mask & IOS18FeatHomeSearchLibrary) IOS18InitSpotlightSearch();
            if (mask & IOS18FeatIconPipelineMask) IOS18InitIconGlassOff();
            break;
        case IOS18ProcPoster:
            if (mask & (IOS18FeatLockClockActions | IOS18FeatPosterEditor)) {
                IOS18InitCoverSheetPoster();
            }
            break;
        case IOS18ProcPhone:
            if (mask & IOS18FeatAppPhone) IOS18InitPhoneClassic();
            break;
        case IOS18ProcCalculator:
            if (mask & IOS18FeatAppCalculator) IOS18InitCalculatorClassic();
            break;
        case IOS18ProcSafari:
            if (mask & IOS18FeatAppSafari) IOS18InitSafariClassic();
            break;
        case IOS18ProcMusic:
            if (mask & IOS18FeatAppMusic) IOS18InitMusicClassic();
            break;
        default:
            if ((mask & (IOS18FeatLockClockActions | IOS18FeatPosterEditor)) &&
                (NSClassFromString(@"PREditorRootViewController") != nil ||
                 NSClassFromString(@"CSProminentTimeView") != nil)) {
                IOS18InitCoverSheetPoster();
            }
            break;
    }
}

static void IOS18EnsureUIPowerMonitor(uint32_t mask) {
    if (!AGNeedsUIPowerMonitor(kIsSystemShellProcess, mask)) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        AGInstallPowerAndThermalMonitor(^(BOOL lowPower, AGThermalLevel thermal) {
            if (kIsSystemShellProcess && AGStylesClock(IOS18RuntimeFeatureMask())) {
                IOS18UpdateClockBudget(AGIsEfficiencyThrottled());
            }
            if (lowPower) {
                AGLogInfo("Performance", @"Low Power Mode enabled (thermal=%u).", (unsigned)thermal);
            } else if (thermal >= AGThermalSerious) {
                AGLogWarn("Performance", @"Elevated thermal state detected (thermal=%u).", (unsigned)thermal);
            }
        });
    });
    if (kIsSystemShellProcess && AGStylesClock(mask)) IOS18UpdateClockBudget(AGIsEfficiencyThrottled());
}

static uint32_t IOS18ComputeEffectiveMaskForProcess(void) {
    if (IOS18PrefsFlagFileExists("disable")) return IOS18FeatNone;
    NSDictionary *dict = IOS18LoadValidatedPrefs(NULL);
    AGPerformanceProfile prof = IOS18PrefsPerformanceProfile(dict);
    atomic_store_explicit(&kAGPerfProfile, (uint8_t)prof, memory_order_relaxed);
    uint32_t mask = IOS18MaskFromPrefsDictionary(dict, NO);

    // Honor per-app exclusion list for third-party applications (never exclude system shell/Settings).
    if (kIOS18ProcKind == IOS18ProcOther) {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if (bid.length && ![bid isEqualToString:@"com.apple.Preferences"] &&
            IOS18BundleIsExcluded(dict, bid)) {
            mask &= ~(IOS18FeatGlobalCompat | IOS18FeatVisualEffects);
        }
    }
    return mask;
}

// ============================================================================
// 5. Constructor
// ============================================================================
%ctor {
    @autoreleasepool {
        NSString *procName = [[NSProcessInfo processInfo] processName] ?: @"";
        BOOL isPreferences = [procName isEqualToString:@"Preferences"];

        // Always install Settings panel in Preferences so the user can inspect status,
        // recover from Safe Mode, or re-enable Antiglass even when disabled.
        if (isPreferences) {
            AGInstallGlassSettings();
        }

        if (IOS18PrefsFlagFileExists("disable")) {
            atomic_store_explicit(&kIOS18FeatureMask, IOS18FeatNone, memory_order_relaxed);
            return;
        }

        // Strict system version scope gate: iOS 26.0.0 .. 27.0.1 only.
        const AGSystemRuntimeInfo *sysInfo = AGCurrentSystemInfo();
        if (sysInfo->tier == AGSystemSupportUnsupported) {
            atomic_store_explicit(&kIOS18FeatureMask, IOS18FeatNone, memory_order_relaxed);
            return;
        }

        if ([procName isEqualToString:@"SpringBoard"]) {
            kIOS18ProcKind = IOS18ProcSpringBoard;
            kIsSystemShellProcess = YES;
        } else if ([procName isEqualToString:@"Spotlight"]) {
            kIOS18ProcKind = IOS18ProcSpotlight;
            kIsSpotlightProcess = YES;
        } else if ([procName isEqualToString:@"PosterBoard"] || [procName containsString:@"Poster"]) {
            kIOS18ProcKind = IOS18ProcPoster;
            kIsPosterProcess = YES;
        } else if ([procName isEqualToString:@"iconservicesagent"]) {
            kIOS18ProcKind = IOS18ProcIconServicesAgent;
        } else if ([procName isEqualToString:@"MobilePhone"]) {
            kIOS18ProcKind = IOS18ProcPhone;
        } else if ([procName isEqualToString:@"Calculator"]) {
            kIOS18ProcKind = IOS18ProcCalculator;
        } else if ([procName isEqualToString:@"MobileSafari"]) {
            kIOS18ProcKind = IOS18ProcSafari;
        } else if ([procName isEqualToString:@"Music"]) {
            kIOS18ProcKind = IOS18ProcMusic;
        }

        uint32_t initialMask = IOS18ComputeEffectiveMaskForProcess();
        atomic_store_explicit(&kIOS18FeatureMask, initialMask, memory_order_relaxed);

        // SpringBoard crash-loop protection & recovery listeners always remain active.
        if (kIsSystemShellProcess) {
            IOS18SyncPrefsMirror();

            static int sSBRespringToken = 0;
            notify_register_dispatch(kIOS18RespringNotify,
                                     &sSBRespringToken,
                                     dispatch_get_main_queue(),
                                     ^(int token) {
                (void)token;
                IOS18TriggerCleanRespring();
            });
            static int sSBRefreshToken = 0;
            notify_register_dispatch(kIOS18RefreshSBNotify,
                                     &sSBRefreshToken,
                                     dispatch_get_main_queue(),
                                     ^(int token) {
                (void)token;
                IOS18PurgeSpringBoardIconCaches();
            });
            static int sSBResetSafeToken = 0;
            notify_register_dispatch(kIOS18ResetSafeModeNotify,
                                     &sSBResetSafeToken,
                                     dispatch_get_main_queue(),
                                     ^(int token) {
                (void)token;
                AGClearSafeModeState();
                atomic_store_explicit(&kAGSafeModeActive, false, memory_order_relaxed);
                AGLogInfo("Core", @"Safe Mode state cleared by user request.");
            });

            BOOL safeGuardEnabled = (initialMask & IOS18FeatSafeModeGuard) != 0;
            BOOL enterSafeMode = AGBeginSpringBoardBoot(safeGuardEnabled ? true : false);
            if (enterSafeMode) {
                atomic_store_explicit(&kAGSafeModeActive, true, memory_order_relaxed);
                IOS18UpdateRegistryForMask(initialMask, YES);
                AGLogWarn("Core", @"Safe Mode activated after repeated unclean SpringBoard boots.");
                return;
            }

            // One-shot settle callback (zero recurring timers) marks boot healthy after uptime threshold.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kAGSafeModeSettleSeconds * NSEC_PER_SEC),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                AGMarkSpringBoardBootHealthy();
            });
        } else if (AGIsSafeModeFlagPresent()) {
            atomic_store_explicit(&kAGSafeModeActive, true, memory_order_relaxed);
            IOS18UpdateRegistryForMask(initialMask, YES);
            return;
        }

        // Register runtime preference, cache-release, and log-clear listeners so toggling
        // features OFF and back ON recovers cleanly without requiring a reboot.
        static int sPrefsToken, sLocalPrefsToken;
        void (^reloadPrefs)(int) = ^(int token) {
            (void)token;
            if (kIsSystemShellProcess) IOS18SyncPrefsMirror();
            uint32_t nextMask = IOS18ComputeEffectiveMaskForProcess();
            uint32_t previous = atomic_exchange_explicit(&kIOS18FeatureMask, nextMask, memory_order_relaxed);
            if (kIsSystemShellProcess && AGStylesClock(previous) && !AGStylesClock(nextMask)) {
                IOS18ReleaseSpringBoardHomeCaches();
            }
            BOOL safeActive = atomic_load_explicit(&kAGSafeModeActive, memory_order_relaxed);
            IOS18EnsureUIPowerMonitor(nextMask);
            IOS18UpdateRegistryForMask(nextMask, safeActive);
            if (!safeActive && nextMask) {
                IOS18EnsureHooksInstalledForMask(nextMask, previous);
            }
        };
        notify_register_dispatch(kIOS18PrefsChangedNotify, &sPrefsToken, dispatch_get_main_queue(), reloadPrefs);
        const char *localChannel = NULL;
        switch (kIOS18ProcKind) {
            case IOS18ProcSpringBoard: localChannel = kAGShellPrefsNotify; break;
            case IOS18ProcPhone: localChannel = kAGPhonePrefsNotify; break;
            case IOS18ProcCalculator: localChannel = kAGCalculatorPrefsNotify; break;
            case IOS18ProcSafari: localChannel = kAGSafariPrefsNotify; break;
            case IOS18ProcMusic: localChannel = kAGMusicPrefsNotify; break;
            default: break;
        }
        if (localChannel) {
            notify_register_dispatch(localChannel, &sLocalPrefsToken, dispatch_get_main_queue(), reloadPrefs);
        }

        IOS18EnsureUIPowerMonitor(initialMask);

        // Only SpringBoard owns the UI cache and clears shared logs. The
        // separate IconServices library keeps its own per-process listeners.
        if (kIsSystemShellProcess) {
            static int sReleaseCacheToken = 0;
            notify_register_dispatch(kIOS18ReleaseCachesNotify,
                                     &sReleaseCacheToken,
                                     dispatch_get_main_queue(),
                                     ^(int token) {
                (void)token;
                IOS18ReleaseSpringBoardHomeCaches();
                AGLogInfo("Performance", @"Released rebuildable UI caches on user request.");
            });

            static int sClearLogsToken = 0;
            notify_register_dispatch(kIOS18ClearLogsNotify,
                                     &sClearLogsToken,
                                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0),
                                     ^(int token) {
                (void)token;
                AGClearAllDiagnosticLogs();
            });

            AGInstallMemoryPressureMonitor(^(AGMemoryPressureLevel level) {
                if (level >= AGMemPressureWarning) {
                    IOS18ReleaseSpringBoardHomeCaches();
                    AGLogInfo("Performance", @"Trimmed UI caches under memory pressure (level=%u).", (unsigned)level);
                }
            });
        }

        IOS18UpdateRegistryForMask(initialMask, NO);
        if (!initialMask) {
            return;
        }

        IOS18EnsureHooksInstalledForMask(initialMask, 0);

        AGLogInfo("Core", @"Initialization completed (version=%@, proc=%@, pid=%d, iOS=%s [%s], tier=%s, mask=0x%06x).",
                  kAGPackageVersionString, procName, (int)getpid(),
                  sysInfo->versionString, sysInfo->build,
                  AGSystemSupportTierName(sysInfo->tier), initialMask);
    }
}
