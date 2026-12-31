//
// IconServicesTweak.m — antiglass (v0.1.1)
// Pure Objective-C + Foundation + CoreGraphics + ImageIO
// ZERO UIKit dependency AND ZERO libsubstrate/libellekit link dependency!
//
// Unified iOS 18.5 (22F76) Icon Pipeline on iOS 26.6.2 (23G90):
//   1. Uses pure <objc/runtime.h> swizzling so it loads safely inside
//      iconservicesagent (UID 276, temporary-sandbox) on RootHide & Rootless,
//      as well as every client process using IconServices / IconFoundation / UIKit.
//   2. Disables iOS 26 Solarium / Liquid Glass / EnhancedGlass switches in
//      IconServices (ISDefaults) and IconFoundation (IFDefaults + IFSymbol).
//   3. Serves classic iOS 18.5 system app icons (40 Light + 40 Dark) at the
//      IconServices source (ISCustomIconManager, ISApplicationIdentityIcon,
//      ISRecordResourceProvider) so every system surface shares one pipeline,
//      preserving dynamic Calendar (com.apple.mobilecal) and live SpringBoard Clock.
//   4. Renders multi-layer CoreUI .iconstack / Icon Composer icons completely flat
//      via direct CSI parsing (FlatStack.h), stripping all auto-generated Liquid
//      Glass specular highlights, lighting, translucency, bevels, and extra shadows
//      while preserving authored colors, gradients, textures, opacity, and dark layers.
//   5. Restores exact iOS 18.5 continuous corner radius (0.225) and flat
//      _CUIGraphicVariantVectorGlyph rendering for Settings colored menu icons.
//   6. Dual-mode transport:
//      - When injected into iconservicesagent (real jailbroken devices), publishes
//        com.ios18spec.classicui.agentActive and serves all clients via shared
//        com.apple.IconsCache with automatic stamp-based self-invalidation.
//      - When iconservicesagent is uninjected (e.g., restricted environments/vPhone),
//        client-side ISConcreteIcon transparently executes the identical
//        ISGenerationRequest pipeline locally with an in-process LRU cache and
//        graceful fallback to original behavior on any miss or sandbox denial.
//

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <notify.h>
#import <os/lock.h>
#import <sys/stat.h>
#import <unistd.h>
#import <math.h>
#import <string.h>
#import <stdatomic.h>
#import <time.h>

#define AG_HEADLESS 1
#import "FlatStack.h"
#import "IconBevel.h"
#import "IconIndex.h"
#import "IconRenderKey.h"
#import "Prefs.h"
#import "Compatibility/AGSystemVersion.h"
#import "Compatibility/AGCapabilities.h"
#import "Compatibility/AGSafeMode.h"
#import "Compatibility/AGLogger.h"
#import "Performance/AGPerformanceProfile.h"
#import "Performance/AGMemoryManager.h"
#import "Performance/AGPowerManager.h"

// Background preference callbacks and concurrent image requests share one
// scalar snapshot. The does-this-feature-apply path needs a single load.
static _Atomic(uint32_t) sISFeatureMask = IOS18FeatDefaultMask;
static _Atomic(uint8_t) sISPerfProfile = AGPerfProfileAutomatic;
static _Atomic(bool) sISSafeModeActive = false;
static BOOL kIsIconServicesAgent = NO;
static AGProcessCacheRole kISProcessRole = AGProcessRoleApp;
static NSString *kISProcessName = nil;
static int sAgentActivePublishToken = -1;

static inline uint32_t IOS18ISFeatureMask(void) {
    if (atomic_load_explicit(&sISSafeModeActive, memory_order_relaxed)) return IOS18FeatNone;
    return atomic_load_explicit(&sISFeatureMask, memory_order_relaxed);
}

static inline BOOL IOS18ISFeatOn(uint32_t feat) {
    return (IOS18ISFeatureMask() & feat) != 0;
}

static NSString *const kIOS18IconsCacheDir =
    @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache/Library/Caches/com.apple.IconsCache";
static NSString *const kIOS18CacheStampFile = @".antiglass-stamp";
static NSString *const kIOS18PackageVersion = @"1:0.1.2~beta1";
static NSString *const kIOS18SandboxIconsDir = @"/private/var/tmp/ios18spec-icons";
static const char *const kIOS18AgentActiveNotify = "com.ios18spec.classicui.agentActive";

static void IOS18ISLogLevel(AGLogLevel level, NSString *line) {
    if (!IOS18ISFeatOn(IOS18FeatDebugLog) || !line.length) return;
    NSString *msg = [NSString stringWithFormat:@"(pid=%d, proc=%@) %@",
                     (int)getpid(), kISProcessName ?: @"?", line];
    AGWriteStructuredLog(kAGIconServicesLogPath, level, "Icons", msg);
}

static void IOS18ISLog(NSString *line) {
    IOS18ISLogLevel(AGLogLevelInfo, line);
}

static void IOS18PublishAgentActiveState(BOOL active) {
    if (!kIsIconServicesAgent) return;
    static os_unfair_lock sPubLock = OS_UNFAIR_LOCK_INIT;
    os_unfair_lock_lock(&sPubLock);
    if (sAgentActivePublishToken < 0) {
        int tok = -1;
        if (notify_register_check(kIOS18AgentActiveNotify, &tok) == NOTIFY_STATUS_OK) {
            sAgentActivePublishToken = tok;
        }
    }
    if (sAgentActivePublishToken >= 0) {
        notify_set_state(sAgentActivePublishToken, active ? (uint64_t)getpid() : 0ULL);
        notify_post(kIOS18AgentActiveNotify);
    }
    os_unfair_lock_unlock(&sPubLock);
}

// ----------------------------------------------------------------------------
// Check whether iconservicesagent itself is running antiglass
// Uses shared-memory notify_check() to avoid per-lookup Mach IPC syscalls.
// ----------------------------------------------------------------------------
static BOOL IOS18IsIconServicesAgentActive(void) {
    if (kIsIconServicesAgent) return IOS18ISFeatOn(IOS18FeatIconPipelineMask);
    static int sToken = -1;
    static atomic_bool sCachedActive = false;
    static atomic_bool sInitialized = false;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int tok = -1;
        if (notify_register_check(kIOS18AgentActiveNotify, &tok) == NOTIFY_STATUS_OK) {
            sToken = tok;
        }
    });
    if (sToken < 0) return NO;
    int changed = 0;
    if (!atomic_load(&sInitialized) ||
        (notify_check(sToken, &changed) == NOTIFY_STATUS_OK && changed != 0)) {
        uint64_t state = 0;
        BOOL active = (notify_get_state(sToken, &state) == NOTIFY_STATUS_OK && state != 0);
        atomic_store(&sCachedActive, active);
        atomic_store(&sInitialized, true);
        return active;
    }
    return atomic_load(&sCachedActive);
}

// ----------------------------------------------------------------------------
// Sandbox-safe lookup of prebuilt light and dark paths. A failed probe is
// retried on demand after two seconds. No timer runs while the app is idle.
static os_unfair_lock sIconsIndexLock = OS_UNFAIR_LOCK_INIT;
static IOS18ClassicIconIndex *sIconsIndex;
static NSMutableSet<NSString *> *sCorruptIconPaths;
static uint64_t sNextDirProbe;

static void IOS18InvalidateClassicIconsIndex(void) {
    os_unfair_lock_lock(&sIconsIndexLock);
    sIconsIndex = nil;
    [sCorruptIconPaths removeAllObjects];
    sNextDirProbe = 0;
    os_unfair_lock_unlock(&sIconsIndexLock);
}

static void IOS18MarkIconPathCorrupt(NSString *path) {
    if (!path.length) return;
    os_unfair_lock_lock(&sIconsIndexLock);
    if (!sCorruptIconPaths) sCorruptIconPaths = [NSMutableSet set];
    [sCorruptIconPaths addObject:path];
    os_unfair_lock_unlock(&sIconsIndexLock);
}

static BOOL IOS18IsIconPathCorrupt(NSString *path) {
    if (!path.length) return YES;
    os_unfair_lock_lock(&sIconsIndexLock);
    BOOL bad = [sCorruptIconPaths containsObject:path];
    os_unfair_lock_unlock(&sIconsIndexLock);
    return bad;
}

static NSArray<NSString *> *IOS18IconDirectories(void) {
    static NSArray<NSString *> *directories;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableOrderedSet<NSString *> *candidates = [NSMutableOrderedSet orderedSetWithCapacity:5];
        Dl_info info;
        if (dladdr((const void *)IOS18ISLog, &info) && info.dli_fname) {
            NSString *root = [NSString stringWithUTF8String:info.dli_fname];
            for (int i = 0; i < 4; ++i) root = root.stringByDeletingLastPathComponent;
            if (root.length > 1) {
                [candidates addObject:[root stringByAppendingPathComponent:@"Library/Application Support/IOS18ClassicUI/Icons"]];
            }
        }
        [candidates addObject:kIOS18SandboxIconsDir];
        [candidates addObject:@"/var/jb/Library/Application Support/IOS18ClassicUI/Icons"];
        [candidates addObject:@"/Library/Application Support/IOS18ClassicUI/Icons"];
        [candidates addObject:@"/var/mobile/Library/IOS18Icons"];
        directories = candidates.array;
    });
    return directories;
}

static IOS18ClassicIconIndex *IOS18CurrentClassicIcons(void) {
    os_unfair_lock_lock(&sIconsIndexLock);
    if (!sIconsIndex && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= sNextDirProbe) {
        sIconsIndex = [IOS18ClassicIconIndex indexForDirectories:IOS18IconDirectories()];
        if (!sIconsIndex) sNextDirProbe = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 2 * NSEC_PER_SEC;
    }
    IOS18ClassicIconIndex *snapshot = sIconsIndex;
    os_unfair_lock_unlock(&sIconsIndexLock);
    return snapshot;
}

// ----------------------------------------------------------------------------
// Automatic IconServices Cache Invalidation (com.apple.IconsCache)
// ----------------------------------------------------------------------------
static void IOS18PurgeIconsCacheDirectory(NSString *newStamp, BOOL exitAfterPurge) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:kIOS18IconsCacheDir error:nil];
    if (items) {
        NSUInteger removed = 0;
        for (NSString *item in items) {
            if ([item isEqualToString:kIOS18CacheStampFile]) continue;
            NSString *full = [kIOS18IconsCacheDir stringByAppendingPathComponent:item];
            if ([fm removeItemAtPath:full error:nil]) {
                removed++;
            }
        }
        NSString *stampPath = [kIOS18IconsCacheDir stringByAppendingPathComponent:kIOS18CacheStampFile];
        [newStamp writeToFile:stampPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        if (IOS18ISFeatOn(IOS18FeatDebugLog)) {
            IOS18ISLog([NSString stringWithFormat:@"Purged com.apple.IconsCache (%lu entries) -> stamp=%@",
                (unsigned long)removed, newStamp]);
        }
    } else {
        IOS18ISLogLevel(AGLogLevelWarn, @"Icon cache directory unavailable during purge; updating agent state.");
    }
    if (exitAfterPurge) {
        IOS18PublishAgentActiveState(IOS18ISFeatOn(IOS18FeatIconPipelineMask));
        _exit(0);
    }
}

static NSString *IOS18CacheStampForCurrentState(void) {
    uint32_t iconBits = IOS18ISFeatureMask() & IOS18FeatIconPipelineMask;
    if (iconBits == 0) {
        return [NSString stringWithFormat:@"antiglass:%@:r3:off", kIOS18PackageVersion];
    }
    NSString *sig = (iconBits & IOS18FeatClassicSystemIcons) ? (IOS18CurrentClassicIcons().signature ?: @"none") : @"nosys";
    return [NSString stringWithFormat:@"antiglass:%@:r3:m%02x:%@", kIOS18PackageVersion, (unsigned)(iconBits >> 2), sig];
}

static void IOS18ValidateOrPurgeIconsCache(void) {
    NSString *expected = IOS18CacheStampForCurrentState();
    BOOL active = IOS18ISFeatOn(IOS18FeatIconPipelineMask);
    NSString *stampPath = [kIOS18IconsCacheDir stringByAppendingPathComponent:kIOS18CacheStampFile];
    NSString *current = [NSString stringWithContentsOfFile:stampPath encoding:NSUTF8StringEncoding error:nil];
    if (![current isEqualToString:expected]) {
        if (!active && (!current.length || [current hasSuffix:@":off"])) {
            [expected writeToFile:stampPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            return;
        }
        IOS18PurgeIconsCacheDirectory(expected, NO);
    }
}

// ----------------------------------------------------------------------------
// Pure CoreGraphics + ImageIO loader (with decoded CGImage NSCache) & Resource
// ----------------------------------------------------------------------------
@interface IOS18CGImageBox : NSObject
@property (nonatomic, assign, readonly) CGImageRef image;
- (instancetype)initWithCGImage:(CGImageRef)img;
@end

@implementation IOS18CGImageBox
- (instancetype)initWithCGImage:(CGImageRef)img {
    self = [super init];
    if (self) {
        _image = img ? CGImageRetain(img) : NULL;
    }
    return self;
}
- (void)dealloc {
    if (_image) CGImageRelease(_image);
}
@end

// Account for decoded bytes, including row padding. Adapt per-process cache limits
// to physical RAM, process role, performance mode, Low Power Mode, thermal state, and memory pressure.
static const NSUInteger kIOS18MaxImageCacheBudget = 16u * 1024u * 1024u;

static AGCacheBudget IOS18CurrentCacheBudget(void) {
    uint32_t mask = IOS18ISFeatureMask();
    AGPerformanceProfile prof = (AGPerformanceProfile)atomic_load_explicit(&sISPerfProfile, memory_order_relaxed);
    static uint64_t physicalMemory;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ physicalMemory = [[NSProcessInfo processInfo] physicalMemory]; });
    return AGComputeAdaptiveCacheBudget(physicalMemory,
                                        kISProcessRole,
                                        prof,
                                        (mask & IOS18FeatAdaptiveCache) != 0,
                                        AGIsLowPowerModeActive() ? true : false,
                                        (mask & IOS18FeatFollowLowPower) != 0,
                                        AGCurrentThermalLevel(),
                                        AGCurrentMemoryPressureLevel());
}

static NSUInteger IOS18ImageCost(CGImageRef image, NSUInteger maxBudget) {
    if (!image || !maxBudget) return 0;
    size_t row = CGImageGetBytesPerRow(image), height = CGImageGetHeight(image);
    if (!row || height > maxBudget / row) return 0;
    return row * height;
}

// Capture the same cache for the entire request. Swapping it on purge
// prevents a render that is already running from refilling the new cache.
static os_unfair_lock sImageCacheLock = OS_UNFAIR_LOCK_INIT;
static NSCache *sDecodedPNGs, *sLocalImages;
static AGCacheBudgetSnapshot sImageBudget;

static void IOS18ApplyAdaptiveCacheLimitsLocked(void) {
    AGCacheBudget budget = IOS18CurrentCacheBudget();
    unsigned changed = AGUpdateCacheBudgetSnapshot(&sImageBudget, budget);
    if (sDecodedPNGs && (changed & AGCacheBudgetPNGChanged)) {
        sDecodedPNGs.countLimit = budget.decodedPNGCount;
        sDecodedPNGs.totalCostLimit = budget.decodedPNGBytes;
    }
    if (sLocalImages && (changed & AGCacheBudgetLocalChanged)) {
        sLocalImages.countLimit = budget.localImagesCount;
        sLocalImages.totalCostLimit = budget.localImagesBytes;
    }
}

static void IOS18RefreshAdaptiveCacheLimits(void) {
    os_unfair_lock_lock(&sImageCacheLock);
    IOS18ApplyAdaptiveCacheLimitsLocked();
    os_unfair_lock_unlock(&sImageCacheLock);
}

static NSCache *IOS18ImageCache(NSCache *__strong *slot, BOOL isDecodedPNG, NSUInteger *outMaxBytes) {
    os_unfair_lock_lock(&sImageCacheLock);
    // Constructor and state-change callbacks refresh the budget; the fallback
    // covers early/re-entrant lookups without paying for every cache hit.
    if (!sImageBudget.initialized) IOS18ApplyAdaptiveCacheLimitsLocked();
    AGCacheBudget budget = sImageBudget.budget;
    NSUInteger limitBytes = isDecodedPNG ? budget.decodedPNGBytes : budget.localImagesBytes;
    NSUInteger limitCount = isDecodedPNG ? budget.decodedPNGCount : budget.localImagesCount;
    NSCache *cache = *slot;
    if (!cache) {
        cache = [[NSCache alloc] init];
        cache.countLimit = limitCount;
        cache.totalCostLimit = limitBytes;
        *slot = cache;
    }
    if (outMaxBytes) *outMaxBytes = limitBytes;
    os_unfair_lock_unlock(&sImageCacheLock);
    return cache;
}

static void IOS18ResetImageCaches(BOOL includePNGs) {
    os_unfair_lock_lock(&sImageCacheLock);
    NSCache *oldImages = sLocalImages;
    NSCache *oldPNGs = includePNGs ? sDecodedPNGs : nil;
    sLocalImages = nil;
    if (includePNGs) sDecodedPNGs = nil;
    os_unfair_lock_unlock(&sImageCacheLock);
    // Dispose outside the lock, without creating caches in idle clients.
    [oldImages removeAllObjects];
    [oldPNGs removeAllObjects];
}

static CGImageRef IOS18LoadPNGAtPath(NSString *path) CF_RETURNS_RETAINED {
    if (!path.length || IOS18IsIconPathCorrupt(path)) return NULL;
    NSUInteger maxBytes = kIOS18MaxImageCacheBudget;
    NSCache *cache = IOS18ImageCache(&sDecodedPNGs, YES, &maxBytes);
    IOS18CGImageBox *cached = [cache objectForKey:path];
    if (cached && cached.image) {
        return CGImageRetain(cached.image);
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) {
        IOS18MarkIconPathCorrupt(path);
        IOS18ISLogLevel(AGLogLevelWarn, @"Icon resource unavailable or unreadable; using system fallback.");
        return NULL;
    }
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
    CFRelease(src);
    if (!img || CGImageGetWidth(img) == 0 || CGImageGetHeight(img) == 0) {
        if (img) CGImageRelease(img);
        IOS18MarkIconPathCorrupt(path);
        IOS18ISLogLevel(AGLogLevelWarn, @"Corrupt icon PNG detected; falling back to system icon.");
        return NULL;
    }
    NSUInteger cost = IOS18ImageCost(img, maxBytes);
    if (cost && cost < maxBytes) {
        IOS18CGImageBox *box = [[IOS18CGImageBox alloc] initWithCGImage:img];
        if (box) [cache setObject:box forKey:path cost:cost];
    }
    return img;
}

@protocol IOS18IFImageInit <NSObject>
@optional
- (instancetype)initWithCGImage:(CGImageRef)image scale:(double)scale;
- (BOOL)placeholder;
- (CGImageRef)CGImage;
- (double)scale;
@end

static char kIOS18DebevelCheckedKey;

static inline void IOS18MarkIFImageDebevelClean(id ifImg) {
    if (ifImg) {
        objc_setAssociatedObject(ifImg, &kIOS18DebevelCheckedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static inline BOOL IOS18IFImageIsDebevelChecked(id ifImg) {
    return ifImg && (objc_getAssociatedObject(ifImg, &kIOS18DebevelCheckedKey) != nil);
}

static id IOS18WrapCGImageInIFImage(CGImageRef cgImg, double scale) {
    if (!cgImg) return nil;
    static Class sIFImgCls = Nil;
    static BOOL sCanInit = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sIFImgCls = NSClassFromString(@"IFImage");
        sCanInit = sIFImgCls && [sIFImgCls instancesRespondToSelector:@selector(initWithCGImage:scale:)];
    });
    if (!sCanInit) return nil;
    return [(id<IOS18IFImageInit>)[sIFImgCls alloc] initWithCGImage:cgImg scale:(scale > 0.0 ? scale : 3.0)];
}

// ----------------------------------------------------------------------------
// Universal Xcode 26 Pre-Baked Icon Composer Bevel Stripper
//
// Some third-party apps compiled with Xcode 26 ship NO .iconstack at all; their
// Assets.car contains static 1024x1024 bitmaps exported from Icon Composer with
// the iOS 26 0.26-squircle Liquid Glass directional specular bevel baked right
// into the pixels (both Light and Dark appearances). Because iOS 26's 0.26 arc
// sits inward of iOS 18.5's 0.225 continuous corner, simply masking with 0.225
// leaves the baked specular rim visible on every surface.
//
// Detection uses the exact anisotropic physical signature of Icon Composer's
// 135°/-45° directional bevel (sharp bright ridge at t in [0.050..0.074] along
// TL & BR diagonals dramatically exceeding TR & BL, plus opaque corners). Normal
// flat icons and symmetric bordered icons never match and pass through untouched.
// Removal projects only the outer baked bevel band (inset 2.6%, corner r 20.5%)
// cleanly inward via bilinear sampling from the authored interior, preserving
// gradients, background grids, colors, and foreground artwork without dimming,
// blurring, or cropping.
// ----------------------------------------------------------------------------
static CGImageRef IOS18CreateDebeveledCGImageIfNeeded(CGImageRef src, CGSize targetSize, double targetScale) CF_RETURNS_RETAINED {
    if (!src) return NULL;
    size_t srcW = CGImageGetWidth(src);
    size_t srcH = CGImageGetHeight(src);
    if (srcW != srcH || srcW < 48 || srcW > 4096) return NULL;

    size_t N = 256;
    if (isfinite(targetSize.width) && isfinite(targetSize.height) && isfinite(targetScale) &&
        targetSize.width > 0.0 && targetSize.height > 0.0 && targetScale > 0.0) {
        double reqPx = ceil(fmax(targetSize.width, targetSize.height) * targetScale);
        N = (size_t)fmin(512.0, fmax(128.0, reqPx));
    }
    if (N > srcW) N = srcW;

    CGColorSpaceRef srcCS = CGImageGetColorSpace(src);
    CGColorSpaceRef cs = (srcCS && CGColorSpaceGetModel(srcCS) == kCGColorSpaceModelRGB)
        ? srcCS : IOS18DisplayP3Space();
    CGBitmapInfo bmi = (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);

    // Stage 0: 4 KB (32x32) corner-alpha fast reject for pre-masked icons, glyphs & transparent assets
    CGImageAlphaInfo ai = CGImageGetAlphaInfo(src);
    if (ai != kCGImageAlphaNone && ai != kCGImageAlphaNoneSkipLast && ai != kCGImageAlphaNoneSkipFirst) {
        const size_t tinyN = 32;
        CGContextRef tctx = CGBitmapContextCreate(NULL, tinyN, tinyN, 8, tinyN * 4, IOS18DisplayP3Space(), bmi);
        if (tctx) {
            CGContextSetInterpolationQuality(tctx, kCGInterpolationLow);
            CGContextDrawImage(tctx, CGRectMake(0.0, 0.0, (CGFloat)tinyN, (CGFloat)tinyN), src);
            const uint8_t *tbuf = (const uint8_t *)CGBitmapContextGetData(tctx);
            BOOL cornersOpaque = YES;
            if (tbuf) {
                double l1 = 0.0, a1 = 0.0, l2 = 0.0, a2 = 0.0;
                IOS18SampleNormLumAlpha(tbuf, tinyN * 4, tinyN, 0.03, 0.03, &l1, &a1);
                IOS18SampleNormLumAlpha(tbuf, tinyN * 4, tinyN, 0.97, 0.97, &l2, &a2);
                cornersOpaque = (a1 >= 150.0 && a2 >= 150.0);
            }
            CGContextRelease(tctx);
            if (!cornersOpaque) return NULL;
        }
    }

    // Stage 1: For high-res requests (>192px, up to 1 MB), run a 64 KB (128x128) probe first
    // so 95%+ of flat icons never allocate a full 256x256..512x512 bitmap context.
    if (N > 192) {
        const size_t probeN = 128;
        CGContextRef pctx = CGBitmapContextCreate(NULL, probeN, probeN, 8, probeN * 4, cs, bmi);
        if (!pctx && cs != IOS18DisplayP3Space()) {
            pctx = CGBitmapContextCreate(NULL, probeN, probeN, 8, probeN * 4, IOS18DisplayP3Space(), bmi);
        }
        if (pctx) {
            CGContextSetInterpolationQuality(pctx, kCGInterpolationMedium);
            CGContextDrawImage(pctx, CGRectMake(0.0, 0.0, (CGFloat)probeN, (CGFloat)probeN), src);
            const uint8_t *pbuf = (const uint8_t *)CGBitmapContextGetData(pctx);
            BOOL candidate = pbuf ? IOS18EvaluateBevelSignature(pbuf, probeN * 4, probeN, YES, NULL, NULL, NULL, NULL, NULL, NULL) : YES;
            CGContextRelease(pctx);
            if (!candidate) return NULL;
        }
    }

    CGContextRef ctx = CGBitmapContextCreate(NULL, N, N, 8, 0, cs, bmi);
    if (!ctx && cs != IOS18DisplayP3Space()) {
        ctx = CGBitmapContextCreate(NULL, N, N, 8, 0, IOS18DisplayP3Space(), bmi);
    }
    if (!ctx) return NULL;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, (CGFloat)N, (CGFloat)N), src);

    uint8_t *buf = (uint8_t *)CGBitmapContextGetData(ctx);
    size_t stride = CGBitmapContextGetBytesPerRow(ctx);
    if (!buf || stride < N * 4) {
        CGContextRelease(ctx);
        return NULL;
    }

    bool sigStd = false, sigWhite = false;
    double tlHi = 0.0, brHi = 0.0, trHi = 0.0, blHi = 0.0;
    if (!IOS18EvaluateBevelSignature(buf, stride, N, NO, &sigStd, &sigWhite, &tlHi, &brHi, &trHi, &blHi)) {
        CGContextRelease(ctx);
        return NULL;
    }

    IOS18RemoveBevelBGRA(buf, stride, N);
    CGImageRef outImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);

    if (outImg && IOS18ISFeatOn(IOS18FeatDebugLog)) {
        IOS18ISLog([NSString stringWithFormat:@"Removed bevel from static Icon Composer bitmap %zux%zu -> %zux%zu (standard=%d white=%d topLeft=%.1f bottomRight=%.1f topRight=%.1f bottomLeft=%.1f)",
                    srcW, srcH, N, N, (int)sigStd, (int)sigWhite, tlHi, brHi, trHi, blHi]);
    }
    return outImg;
}

static id IOS18DebevelIFImageIfNeeded(id ifImg, CGSize size, double scale) {
    if (!IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) || !ifImg || IOS18IFImageIsDebevelChecked(ifImg)) return ifImg;
    id<IOS18IFImageInit> img = (id<IOS18IFImageInit>)ifImg;
    if ([img respondsToSelector:@selector(placeholder)] && [img placeholder]) return ifImg;
    if (![img respondsToSelector:@selector(CGImage)]) {
        IOS18MarkIFImageDebevelClean(ifImg);
        return ifImg;
    }
    CGImageRef cg = [img CGImage];
    if (!cg) return ifImg;

    CGImageRef cleaned = IOS18CreateDebeveledCGImageIfNeeded(cg, size, scale);
    if (!cleaned) {
        IOS18MarkIFImageDebevelClean(ifImg);
        return ifImg;
    }

    double side = fmin(size.width, size.height);
    double origScale = [img respondsToSelector:@selector(scale)] ? [img scale] : scale;
    double effScale = (isfinite(side) && side > 0.0)
        ? ((double)CGImageGetWidth(cleaned) / side)
        : ((isfinite(origScale) && origScale > 0.0) ? origScale : 3.0);
    id wrapped = IOS18WrapCGImageInIFImage(cleaned, effScale);
    CGImageRelease(cleaned);
    if (wrapped) {
        IOS18MarkIFImageDebevelClean(wrapped);
        return wrapped;
    }
    IOS18MarkIFImageDebevelClean(ifImg);
    return ifImg;
}

@interface IOS18ClassicAppIconResource : NSObject
@property (nonatomic, strong) NSObject *indexToken;
@property (nonatomic, copy)   NSString *bundleIdentifier;
@property (nonatomic, copy)   NSString *lightPath;
@property (nonatomic, copy)   NSString *darkPath;
@property (nonatomic, assign) NSInteger appearance;
@property (nonatomic, assign) NSInteger appearanceVariant;
@property (nonatomic, assign) NSInteger layoutDirection;
@property (nonatomic, assign) NSUInteger platform;
@end

@implementation IOS18ClassicAppIconResource

- (BOOL)isPrecomposed {
    // Unmasked square artwork so ISiOSAppRecipe applies the exact 0.225 mask & optional border cleanly
    return NO;
}

- (BOOL)hasDarkResource {
    return self.darkPath.length > 0;
}

- (BOOL)hasTintableResource {
    return NO;
}

- (BOOL)hasResourceWithAppearance:(NSInteger)appearance {
    if (appearance == 0) return self.lightPath.length > 0;
    if (appearance == 1) return self.darkPath.length > 0;
    return NO;
}

- (BOOL)hasResourceWithAppearance:(NSInteger)appearance appearanceString:(NSString *)str {
    (void)str;
    return [self hasResourceWithAppearance:appearance];
}

- (id)imageForSize:(CGSize)size scale:(double)scale {
    if (!isfinite(size.width) || !isfinite(size.height) || size.width <= 0.0 || size.height <= 0.0) {
        return nil;
    }
    if (!isfinite(scale) || scale <= 0.0) scale = 3.0;

    BOOL wantDark = (self.appearance == 1) && (self.darkPath.length > 0);
    NSString *path = wantDark ? self.darkPath : self.lightPath;
    CGImageRef src = IOS18LoadPNGAtPath(path);
    if (!src && wantDark && self.lightPath.length > 0) {
        wantDark = NO;
        src = IOS18LoadPNGAtPath(self.lightPath);
    }
    if (!src) return nil;

    size_t pxW = (size_t)fmin(1024.0, fmax(16.0, ceil(size.width * scale)));
    size_t pxH = (size_t)fmin(1024.0, fmax(16.0, ceil(size.height * scale)));

    CGContextRef ctx = CGBitmapContextCreate(
        NULL, pxW, pxH, 8, 0, IOS18DisplayP3Space(),
        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    if (!ctx) {
        CGImageRelease(src);
        return nil;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGRect rect = CGRectMake(0.0, 0.0, (CGFloat)pxW, (CGFloat)pxH);

    if (wantDark) {
        // Cached iOS 18.5 charcoal tile ramp (49/255 top -> 20/255 bottom; CG origin bottom-left)
        static CGGradientRef sDarkTileGrad = NULL;
        static dispatch_once_t onceGrad;
        dispatch_once(&onceGrad, ^{
            CGColorSpaceRef gray = IOS18DeviceGraySpace();
            if (gray) {
                const CGFloat comps[4] = { 49.0 / 255.0, 1.0, 20.0 / 255.0, 1.0 };
                sDarkTileGrad = CGGradientCreateWithColorComponents(gray, comps, NULL, 2);
            }
        });
        if (sDarkTileGrad) {
            CGContextDrawLinearGradient(ctx, sDarkTileGrad,
                                        CGPointMake(0.0, (CGFloat)pxH),
                                        CGPointMake(0.0, 0.0),
                                        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        }
    }

    CGContextDrawImage(ctx, rect, src);
    CGImageRelease(src);

    CGImageRef outCG = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!outCG) return nil;

    double effScale = (double)pxW / size.width;
    id ifImg = IOS18WrapCGImageInIFImage(outCG, effScale);
    CGImageRelease(outCG);
    IOS18MarkIFImageDebevelClean(ifImg);
    return ifImg;
}

@end

static IOS18ClassicAppIconResource *IOS18CreateClassicResourceForBundleID(IOS18ClassicIconIndex *index, NSString *bid) {
    // Keep Calendar dynamic across every surface.
    if (!index || !bid.length || [bid isEqualToString:@"com.apple.mobilecal"]) return nil;
    NSString *light = index.lightPaths[bid];
    NSString *dark = index.darkPaths[bid];
    if (light && IOS18IsIconPathCorrupt(light)) light = nil;
    if (dark && IOS18IsIconPathCorrupt(dark)) dark = nil;
    if (!light && !dark) return nil;

    IOS18ClassicAppIconResource *res = [[IOS18ClassicAppIconResource alloc] init];
    res.indexToken = index.token;
    res.bundleIdentifier = bid;
    res.lightPath = light;
    res.darkPath = dark;
    res.platform = 4; // IFPlatformIOS
    return res;
}

// ----------------------------------------------------------------------------
// Helper protocols for private IconServices / CoreUI selectors under ARC
// ----------------------------------------------------------------------------
@protocol IOS18ISProviderProto <NSObject>
@optional
- (id)iconResource;
- (id)record;
- (BOOL)_shouldTreatLikeApp;
- (void)setAllowNonDefaultAppearances:(BOOL)allow;
- (void)setAllowAlterationsToResourceArt:(BOOL)allow;
- (void)setPlatform:(NSUInteger)platform;
- (void)setResourceType:(NSUInteger)type;
- (void)setSuggestedRecipe:(id)recipe;
- (instancetype)initWithResource:(id)resource templateResource:(id)templateResource;
@end

@protocol IOS18ISAssetCatalogProto <NSObject>
@optional
- (id)catalog;
- (NSString *)imageName;
- (instancetype)initWithCatalog:(id)catalog imageName:(NSString *)name platform:(NSUInteger)platform;
- (id)_fallbackImageForSize:(CGSize)size scale:(double)scale;
- (id)_lookupForSize:(CGSize)size scale:(double)scale;
- (id)wrappedResource;
- (id)imageForSize:(CGSize)size scale:(double)scale;
- (CGImageRef)image;
- (double)scale;
@end

@protocol IOS18ISAppIdentityProto <NSObject>
@optional
- (NSString *)identityString;
- (instancetype)initWithIdentityString:(NSString *)identityString;
- (id)findApplicationRecordWithError:(NSError **)error;
- (NSString *)bundleIdentifier;
@end

@protocol IOS18ISGenRequestProto <NSObject>
@optional
- (void)setIcon:(id)icon;
- (void)setImageDescriptor:(id)descriptor;
- (id)generateImage;
@end

// ----------------------------------------------------------------------------
// Flat .iconstack rendering helper
// ----------------------------------------------------------------------------
static NSInteger IOS18ResolvedAppearanceForCatalogResource(id res) {
    if (!res) return 0;
    @try {
        SEL selApp = @selector(appearance);
        if ([res respondsToSelector:selApp]) {
            NSInteger a = ((NSInteger (*)(id, SEL))objc_msgSend)(res, selApp);
            if (a >= 0 && a <= 2) return a;
        }
        SEL selCatApp = NSSelectorFromString(@"catalogAppearance");
        if ([res respondsToSelector:selCatApp]) {
            NSInteger a = ((NSInteger (*)(id, SEL))objc_msgSend)(res, selCatApp);
            if (a >= 0 && a <= 2) return a;
        }
        SEL selDesc = NSSelectorFromString(@"compositingDescriptor");
        if ([res respondsToSelector:selDesc]) {
            id desc = ((id (*)(id, SEL))objc_msgSend)(res, selDesc);
            if (desc && [desc respondsToSelector:selApp]) {
                NSInteger a = ((NSInteger (*)(id, SEL))objc_msgSend)(desc, selApp);
                if (a >= 0 && a <= 2) return a;
            }
        }
    } @catch (__unused NSException *e) {}
    return 0;
}

static id IOS18RenderFlatStackResource(id res, CGSize size, double scale) {
    if (!IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) return nil;
    if (!res || !isfinite(size.width) || !isfinite(size.height) || !isfinite(scale)) return nil;
    double side = fmin(size.width, size.height);
    if (side <= 0.0 || scale <= 0.0) return nil;

    id catalog = nil;
    NSString *imageName = nil;
    @try {
        SEL selCat = NSSelectorFromString(@"catalog");
        SEL selName = NSSelectorFromString(@"imageName");
        if ([res respondsToSelector:selCat]) catalog = ((id (*)(id, SEL))objc_msgSend)(res, selCat);
        if ([res respondsToSelector:selName]) imageName = ((id (*)(id, SEL))objc_msgSend)(res, selName);
    } @catch (__unused NSException *e) {
        return nil;
    }
    if (!catalog || ![imageName isKindOfClass:[NSString class]] || imageName.length == 0) return nil;
    if (!IOS18CatalogHasIconStack(catalog, imageName)) return nil;

    NSInteger appMode = IOS18ResolvedAppearanceForCatalogResource(res);
    double rawPx = ceil(side * scale);
    if (rawPx < 16.0) rawPx = 16.0;
    if (rawPx > 1024.0) rawPx = 1024.0;
    size_t px = (size_t)rawPx;

    CGImageRef cg = NULL;
    @try {
        cg = IOS18CreateFlatIconFromCatalog(catalog, imageName, appMode, px);
    } @catch (__unused NSException *e) {
        cg = NULL;
    }
    if (!cg) return nil;

    id wrapped = IOS18WrapCGImageInIFImage(cg, (double)px / side);
    CGImageRelease(cg);
    IOS18MarkIFImageDebevelClean(wrapped);
    return wrapped;
}

// ----------------------------------------------------------------------------
// Client-side ISConcreteIcon local generation cache (when agent is uninjected)
// ----------------------------------------------------------------------------
static _Thread_local int tIOS18InLocalGen = 0;

// Decide before copying a descriptor or scheduling a block. In particular,
// an async request made recursively must see the caller's thread-local guard.
static BOOL IOS18ShouldLocallyGenerateIcon(id icon, id descriptor) {
    if (!descriptor || !icon || tIOS18InLocalGen || !IOS18ISFeatOn(IOS18FeatIconPipelineMask) ||
        IOS18IsIconServicesAgentActive()) return NO;
    static Class sSymCls = Nil, sPhCls = Nil, sTrCls = Nil, sUnkCls = Nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sSymCls = NSClassFromString(@"ISSymbolIcon");
        sPhCls  = NSClassFromString(@"ISPlaceholderIcon");
        sTrCls  = NSClassFromString(@"ISTransparentIcon");
        sUnkCls = NSClassFromString(@"ISUnknownIcon");
    });
    if ((sSymCls && [icon isKindOfClass:sSymCls]) ||
        (sPhCls  && [icon isKindOfClass:sPhCls])  ||
        (sTrCls  && [icon isKindOfClass:sTrCls])  ||
        (sUnkCls && [icon isKindOfClass:sUnkCls])) {
        return NO;
    }
    return YES;
}

static id IOS18GenerateLocalImageForIcon(id icon, id descriptor) {
    IOS18IconRenderKey *key = [IOS18IconRenderKey keyForIcon:icon descriptor:descriptor];
    if (!key) return nil;
    NSUInteger maxBytes = kIOS18MaxImageCacheBudget;
    NSCache *cache = IOS18ImageCache(&sLocalImages, NO, &maxBytes);
    id cached = [cache objectForKey:key];
    if (cached) return cached;

    static Class sReqCls = Nil;
    static dispatch_once_t onceReq;
    dispatch_once(&onceReq, ^{ sReqCls = NSClassFromString(@"ISGenerationRequest"); });
    if (!sReqCls) return nil;

    id img = nil;
    tIOS18InLocalGen++;
    @try {
        id<IOS18ISGenRequestProto> req = [[sReqCls alloc] init];
        if (req && [req respondsToSelector:@selector(setIcon:)] &&
            [req respondsToSelector:@selector(setImageDescriptor:)] &&
            [req respondsToSelector:@selector(generateImage)]) {
            [req setIcon:icon];
            [req setImageDescriptor:[descriptor copy]];
            img = [req generateImage];
        }
    } @catch (__unused NSException *e) {
        img = nil;
    }
    tIOS18InLocalGen--;

    if (!img) {
        if (IOS18ISFeatOn(IOS18FeatDebugLog)) {
            IOS18ISLog([NSString stringWithFormat:@"Local icon rendering returned no image (icon=%@, descriptor=%@)",
                        NSStringFromClass([icon class]), NSStringFromClass([descriptor class])]);
        }
        return nil;
    }
    id<IOS18IFImageInit> ifImg = (id<IOS18IFImageInit>)img;
    if ([ifImg respondsToSelector:@selector(placeholder)] && [ifImg placeholder]) {
        if (IOS18ISFeatOn(IOS18FeatDebugLog)) {
            IOS18ISLog([NSString stringWithFormat:@"Local icon rendering returned a placeholder (icon=%@, descriptor=%@)",
                        NSStringFromClass([icon class]), NSStringFromClass([descriptor class])]);
        }
        return nil;
    }
    BOOL hasCGImage = [ifImg respondsToSelector:@selector(CGImage)];
    CGImageRef cg = hasCGImage ? [ifImg CGImage] : NULL;
    if (hasCGImage && !cg) {
        if (IOS18ISFeatOn(IOS18FeatDebugLog)) {
            IOS18ISLog([NSString stringWithFormat:@"Local icon rendering returned an image without a CGImage (icon=%@, descriptor=%@)",
                        NSStringFromClass([icon class]), NSStringFromClass([descriptor class])]);
        }
        return nil;
    }

    if (IOS18ISFeatOn(IOS18FeatDebugLog)) {
        IOS18ISLog([NSString stringWithFormat:@"Rendered local icon (icon=%@, size=%zux%zu)",
                    NSStringFromClass([icon class]), cg ? CGImageGetWidth(cg) : 0, cg ? CGImageGetHeight(cg) : 0]);
    }

    NSUInteger cost = IOS18ImageCost(cg, maxBytes);
    if (cost && cost < maxBytes) {
        [cache setObject:img forKey:key cost:cost];
    }
    return img;
}

// ----------------------------------------------------------------------------
// Pure ObjC Runtime Swizzling Helpers (zero libsubstrate dependency!)
// ----------------------------------------------------------------------------
static BOOL IOS18HookInstance(Class cls, SEL sel, IMP replacement, IMP *outOrig) {
    if (!cls || !sel || !replacement) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    IMP cur = method_getImplementation(m);
    if (cur == replacement) return NO;
    if (outOrig) *outOrig = cur;
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(m));
    return YES;
}

static BOOL IOS18HookInstanceSig(Class cls, SEL sel, IMP replacement, IMP *outOrig,
                                 unsigned argCount, const char *retType, const char *const *argTypes) {
    if (!cls || !sel) return NO;
    if (AGSafeHookInstance(cls, sel, replacement, outOrig, argCount, retType, argTypes)) {
        return YES;
    }
    if (class_getInstanceMethod(cls, sel) != NULL) {
        IOS18ISLogLevel(AGLogLevelWarn, [NSString stringWithFormat:
            @"Skipped ABI-mismatched instance hook -[%@ %@].",
            NSStringFromClass(cls), NSStringFromSelector(sel)]);
    }
    return NO;
}

static BOOL IOS18HookClassSig(Class cls, SEL sel, IMP replacement, IMP *outOrig,
                              unsigned argCount, const char *retType, const char *const *argTypes) {
    if (!cls || !sel) return NO;
    if (AGSafeHookClass(cls, sel, replacement, outOrig, argCount, retType, argTypes)) {
        return YES;
    }
    if (class_getClassMethod(cls, sel) != NULL) {
        IOS18ISLogLevel(AGLogLevelWarn, [NSString stringWithFormat:
            @"Skipped ABI-mismatched class hook +[%@ %@].",
            NSStringFromClass(cls), NSStringFromSelector(sel)]);
    }
    return NO;
}

// Helper for init-family method swizzling with 100% ARC-correct init ownership
static void IOS18ConfigureClassicResourceProvider(id rp, id resource) {
    if (!IOS18ISFeatOn(IOS18FeatIconPipelineMask) || !rp || ![resource isKindOfClass:[IOS18ClassicAppIconResource class]]) return;
    id<IOS18ISProviderProto> p = (id<IOS18ISProviderProto>)rp;
    if ([p respondsToSelector:@selector(setAllowNonDefaultAppearances:)]) [p setAllowNonDefaultAppearances:YES];
    if ([p respondsToSelector:@selector(setAllowAlterationsToResourceArt:)]) [p setAllowAlterationsToResourceArt:NO];
    if ([p respondsToSelector:@selector(setPlatform:)]) [p setPlatform:4];
    if ([p respondsToSelector:@selector(setResourceType:)]) [p setResourceType:1];
    static Class sAppRecipeCls = Nil;
    static dispatch_once_t onceRec;
    dispatch_once(&onceRec, ^{ sAppRecipeCls = NSClassFromString(@"ISiOSAppRecipe"); });
    if (sAppRecipeCls && [p respondsToSelector:@selector(setSuggestedRecipe:)]) {
        id recipe = [[sAppRecipeCls alloc] init];
        if (recipe) [p setSuggestedRecipe:recipe];
    }
}

@interface NSObject (IOS18ISInitSwizzles)
- (instancetype)ios18_initWithResource:(id)resource templateResource:(id)templateResource __attribute__((objc_method_family(init)));
@end

@implementation NSObject (IOS18ISInitSwizzles)
- (instancetype)ios18_initWithResource:(id)resource templateResource:(id)templateResource {
    id rp = [self ios18_initWithResource:resource templateResource:templateResource];
    IOS18ConfigureClassicResourceProvider(rp, resource);
    return rp;
}
@end

static void IOS18SwizzleInitMethod(Class cls, SEL origSel, SEL swizSel) {
    if (!cls) return;
    Method origM = class_getInstanceMethod(cls, origSel);
    Method swizSrc = class_getInstanceMethod([NSObject class], swizSel);
    if (!origM || !swizSrc) return;
    if (method_getImplementation(origM) == method_getImplementation(swizSrc)) return;
    class_addMethod(cls, swizSel, method_getImplementation(swizSrc), method_getTypeEncoding(swizSrc));
    Method swizM = class_getInstanceMethod(cls, swizSel);
    if (!swizM || origM == swizM) return;
    BOOL added = class_addMethod(cls, origSel, method_getImplementation(swizM), method_getTypeEncoding(swizM));
    if (added) {
        class_replaceMethod(cls, swizSel, method_getImplementation(origM), method_getTypeEncoding(origM));
    } else {
        method_exchangeImplementations(origM, swizM);
    }
}

// ----------------------------------------------------------------------------
// Hook Implementations: IconServices
// ----------------------------------------------------------------------------
typedef BOOL (*IOS18BoolFn)(id, SEL);
typedef void (*IOS18SetBoolFn)(id, SEL, BOOL);
typedef double (*IOS18DoubleFn)(id, SEL);
typedef void (*IOS18SetDoubleFn)(id, SEL, double);
typedef double (*IOS18DoubleLongFn)(id, SEL, long long);
typedef void (*IOS18SetDoubleLongFn)(id, SEL, double, long long);
typedef long long (*IOS18LongFn)(id, SEL);
typedef long long (*IOS18LongLongFn)(id, SEL, long long);
typedef void (*IOS18SetLongFn)(id, SEL, long long);
typedef void (*IOS18SetLongLongFn)(id, SEL, long long, long long);
typedef BOOL (*IOS18BoolLongFn)(id, SEL, long long);
typedef void (*IOS18SetBoolLongFn)(id, SEL, BOOL, long long);
typedef BOOL (*IOS18BoolULongFn)(id, SEL, unsigned long long);
typedef double (*IOS18CornerSizeFn)(id, SEL, CGSize);
typedef id (*IOS18IdFn)(id, SEL);
typedef id (*IOS18IdIdFn)(id, SEL, id);
typedef id (*IOS18IdBoolFn)(id, SEL, BOOL);
typedef void (*IOS18VoidIdFn)(id, SEL, id);
typedef void (*IOS18VoidIdBlockFn)(id, SEL, id, void (^)(id));
typedef id (*IOS18ImgSizeScaleFn)(id, SEL, CGSize, double);
typedef id (*IOS18AssetCatCreateFn)(id, SEL, NSURL *, NSString *, NSUInteger, BOOL, NSError **);
typedef id (*IOS18ResFromBundleFn)(id, SEL, NSURL *, NSDictionary *, NSUInteger);
typedef CGImageRef (*IOS18ICRRenderFn)(id, SEL, id, BOOL);
typedef id (*IOS18CUIFinalizedFn)(id, SEL, CGSize, long long, long long, unsigned long long, id, unsigned long long, BOOL);
typedef id (*IOS18CUIISImgFn)(id, SEL, CGSize, long long, unsigned long long, long long, long long, id, BOOL, unsigned long long);

// ISDefaults
static IOS18BoolFn orig_ISDefaults_isSolarium = NULL;
static BOOL hook_ISDefaults_isSolarium(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass | IOS18FeatClassicIconGeom) ? NO : orig_ISDefaults_isSolarium(self, _cmd);
}
static IOS18BoolFn orig_ISDefaults_isEnhancedGlass = NULL;
static BOOL hook_ISDefaults_isEnhancedGlass(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISDefaults_isEnhancedGlass(self, _cmd);
}
static IOS18BoolFn orig_ISDefaults_isSolariumCorner = NULL;
static BOOL hook_ISDefaults_isSolariumCorner(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom) ? NO : orig_ISDefaults_isSolariumCorner(self, _cmd);
}
static IOS18BoolFn orig_ISDefaults_iconStackAllowed = NULL;
static BOOL hook_ISDefaults_iconStackAllowed(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISDefaults_iconStackAllowed(self, _cmd);
}
static IOS18BoolFn orig_ISDefaults_enableOverrides = NULL;
static BOOL hook_ISDefaults_enableOverrides(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatClassicSystemIcons) ? YES : orig_ISDefaults_enableOverrides(self, _cmd);
}
static IOS18BoolFn orig_ISDefaults_darkDimming = NULL;
static BOOL hook_ISDefaults_darkDimming(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISDefaults_darkDimming(self, _cmd);
}
static IOS18BoolFn orig_ISDefaults_prepBagOOP = NULL;
static BOOL hook_ISDefaults_prepBagOOP(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISDefaults_prepBagOOP(self, _cmd);
}

// ISResourceProvider +resourceWithBundleURL:iconDictionary:options:
// Clear bit 3 (0x8: allow ISIconStackCompositeResource wrapping of legacy loose PNG/asset icons)
static IOS18ResFromBundleFn orig_ISRP_resFromBundle = NULL;
static id hook_ISRP_resFromBundle(id self, SEL _cmd, NSURL *url, NSDictionary *iconDict, NSUInteger options) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        options &= ~8ULL;
    }
    return orig_ISRP_resFromBundle(self, _cmd, url, iconDict, options);
}

// ISPlatformInfo
static IOS18BoolULongFn orig_ISPlatformInfo_supportsStacks = NULL;
static BOOL hook_ISPlatformInfo_supportsStacks(id self, SEL _cmd, unsigned long long platform) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISPlatformInfo_supportsStacks(self, _cmd, platform);
}

// ISCustomIconManager
static IOS18IdIdFn orig_ISCustomIconManager_override = NULL;
static id hook_ISCustomIconManager_override(id self, SEL _cmd, id bundleIdentifier) {
    if (IOS18ISFeatOn(IOS18FeatClassicSystemIcons) && [bundleIdentifier isKindOfClass:[NSString class]] && ((NSString *)bundleIdentifier).length > 0) {
        IOS18ClassicAppIconResource *res = IOS18CreateClassicResourceForBundleID(IOS18CurrentClassicIcons(), (NSString *)bundleIdentifier);
        if (res) return res;
    }
    return orig_ISCustomIconManager_override(self, _cmd, bundleIdentifier);
}

// ISApplicationIdentityIcon (Screen Time, Notifications, Shortcuts, Settings)
static IOS18IdBoolFn orig_ISAppIdentity_makeRP = NULL;
static id hook_ISAppIdentity_makeRP(id self, SEL _cmd, BOOL allowFallback) {
    IOS18ClassicIconIndex *index = IOS18ISFeatOn(IOS18FeatClassicSystemIcons) ? IOS18CurrentClassicIcons() : nil;
    if (index) {
        @try {
            id<IOS18ISAppIdentityProto> me = (id<IOS18ISAppIdentityProto>)self;
            NSString *idStr = [me respondsToSelector:@selector(identityString)] ? [me identityString] : nil;
            Class lsIdCls = NSClassFromString(@"LSApplicationIdentity");
            if (idStr.length && lsIdCls) {
                id<IOS18ISAppIdentityProto> appId = [(id<IOS18ISAppIdentityProto>)[lsIdCls alloc] initWithIdentityString:idStr];
                NSError *err = nil;
                id<IOS18ISAppIdentityProto> rec = [appId respondsToSelector:@selector(findApplicationRecordWithError:)]
                    ? [appId findApplicationRecordWithError:&err] : nil;
                NSString *bid = (rec && [rec respondsToSelector:@selector(bundleIdentifier)]) ? [rec bundleIdentifier] : nil;
                if (bid.length) {
                    IOS18ClassicAppIconResource *classic = IOS18CreateClassicResourceForBundleID(index, bid);
                    if (classic) {
                        Class rpCls = NSClassFromString(@"ISResourceProvider");
                        if (rpCls) {
                            id rp = [(id<IOS18ISProviderProto>)[rpCls alloc] initWithResource:classic templateResource:nil];
                            if (rp) return rp;
                        }
                    }
                }
            }
        } @catch (__unused NSException *e) {}
    }
    return orig_ISAppIdentity_makeRP(self, _cmd, allowFallback);
}

// ISRecordResourceProvider (catches all LSApplicationRecord-backed icon paths)
static const void *kIOS18ClassicResAssocKey = &kIOS18ClassicResAssocKey;

static IOS18IdFn orig_ISRecordRP_iconResource = NULL;
static id hook_ISRecordRP_iconResource(id self, SEL _cmd) {
    IOS18ClassicIconIndex *index = IOS18ISFeatOn(IOS18FeatClassicSystemIcons) ? IOS18CurrentClassicIcons() : nil;
    if (index) {
        // A miss is valid only for this snapshot. Do not pin it across an
        // asset refresh or when the directory was temporarily unavailable.
        id cached = objc_getAssociatedObject(self, kIOS18ClassicResAssocKey);
        if (cached == index.token) return orig_ISRecordRP_iconResource(self, _cmd);
        if ([cached isKindOfClass:[IOS18ClassicAppIconResource class]] &&
            ((IOS18ClassicAppIconResource *)cached).indexToken == index.token) return cached;
        IOS18ClassicAppIconResource *classic = nil;
        @try {
            id<IOS18ISProviderProto> p = (id<IOS18ISProviderProto>)self;
            BOOL isApp = [p respondsToSelector:@selector(_shouldTreatLikeApp)] ? [p _shouldTreatLikeApp] : NO;
            if (isApp && [p respondsToSelector:@selector(record)]) {
                id<IOS18ISAppIdentityProto> rec = [p record];
                NSString *bid = (rec && [rec respondsToSelector:@selector(bundleIdentifier)]) ? [rec bundleIdentifier] : nil;
                if (bid.length) {
                    classic = IOS18CreateClassicResourceForBundleID(index, bid);
                }
            }
        } @catch (__unused NSException *e) {}
        objc_setAssociatedObject(self, kIOS18ClassicResAssocKey, classic ?: (id)index.token, OBJC_ASSOCIATION_RETAIN);
        if (classic) {
            IOS18ConfigureClassicResourceProvider(self, classic);
            return classic;
        }
    }
    return orig_ISRecordRP_iconResource(self, _cmd);
}

static void IOS18ForwardDescriptorToClassicResource(id provider, id descriptor) {
    if (!IOS18ISFeatOn(IOS18FeatClassicSystemIcons) || !provider || !descriptor) return;
    id res = objc_getAssociatedObject(provider, kIOS18ClassicResAssocKey);
    if (![res isKindOfClass:[IOS18ClassicAppIconResource class]] ||
        ((IOS18ClassicAppIconResource *)res).indexToken != IOS18CurrentClassicIcons().token) {
        res = nil;
        id<IOS18ISProviderProto> p = (id<IOS18ISProviderProto>)provider;
        if ([p respondsToSelector:@selector(iconResource)]) {
            res = [p iconResource];
        }
    }
    if ([res isKindOfClass:[IOS18ClassicAppIconResource class]]) {
        IOS18ClassicAppIconResource *classic = (IOS18ClassicAppIconResource *)res;
        id<IOS18ISDescriptorProto> d = (id<IOS18ISDescriptorProto>)descriptor;
        if ([d respondsToSelector:@selector(appearance)]) classic.appearance = [d appearance];
        if ([d respondsToSelector:@selector(appearanceVariant)]) classic.appearanceVariant = [d appearanceVariant];
    }
}

static IOS18VoidIdFn orig_ISRP_configure = NULL;
static void hook_ISRP_configure(id self, SEL _cmd, id descriptor) {
    orig_ISRP_configure(self, _cmd, descriptor);
    IOS18ForwardDescriptorToClassicResource(self, descriptor);
}

static IOS18VoidIdFn orig_ISRecordRP_configure = NULL;
static void hook_ISRecordRP_configure(id self, SEL _cmd, id descriptor) {
    orig_ISRecordRP_configure(self, _cmd, descriptor);
    IOS18ForwardDescriptorToClassicResource(self, descriptor);
}

// ISAssetCatalogResource + ISIconStackAssetCatalogResource + ISMultisizedAppAssetCatalogResource
static IOS18AssetCatCreateFn orig_ISAssetCat_create = NULL;
static id hook_ISAssetCat_create(id self, SEL _cmd, NSURL *url, NSString *imageName,
                                 NSUInteger platform, BOOL isAppLike, NSError **error) {
    id res = orig_ISAssetCat_create(self, _cmd, url, imageName, platform, isAppLike, error);
    if (res || !IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) || !url || !imageName.length) return res;

    @try {
        NSURL *carURL = url;
        if ([url.pathExtension caseInsensitiveCompare:@"car"] != NSOrderedSame) {
            NSURL *cand = [url URLByAppendingPathComponent:@"Assets.car"];
            if ([[NSFileManager defaultManager] fileExistsAtPath:cand.path]) {
                carURL = cand;
            }
        }
        Class catCls = NSClassFromString(@"CUICatalog");
        if (catCls && [catCls instancesRespondToSelector:@selector(initWithURL:error:)]) {
            NSError *catErr = nil;
            id catalog = [(id<IOS18CUICatalogInit>)[catCls alloc] initWithURL:carURL error:&catErr];
            if (catalog && IOS18CatalogHasIconStack(catalog, imageName)) {
                id<IOS18ISAssetCatalogProto> created = [(id<IOS18ISAssetCatalogProto>)[(Class)self alloc]
                    initWithCatalog:catalog imageName:imageName platform:platform];
                if (created) {
                    if (error) *error = nil;
                    return created;
                }
            }
        }
    } @catch (__unused NSException *e) {}
    return nil;
}

static IOS18BoolFn orig_ISAssetCat_hasDark = NULL;
static BOOL hook_ISAssetCat_hasDark(id self, SEL _cmd) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        id<IOS18ISAssetCatalogProto> me = (id<IOS18ISAssetCatalogProto>)self;
        id cat = [me respondsToSelector:@selector(catalog)] ? [me catalog] : nil;
        NSString *name = [me respondsToSelector:@selector(imageName)] ? [me imageName] : nil;
        if (cat && name.length && IOS18CatalogHasAppearanceStack(cat, name, 1)) {
            return YES;
        }
    }
    return orig_ISAssetCat_hasDark(self, _cmd);
}

static IOS18ImgSizeScaleFn orig_ISAssetCat_image = NULL;
static id hook_ISAssetCat_image(id self, SEL _cmd, CGSize size, double scale) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        id flat = IOS18RenderFlatStackResource(self, size, scale);
        if (flat) return flat;
        id img = orig_ISAssetCat_image(self, _cmd, size, scale);
        return IOS18DebevelIFImageIfNeeded(img, size, scale);
    }
    return orig_ISAssetCat_image(self, _cmd, size, scale);
}

static IOS18ImgSizeScaleFn orig_ISMultisized_image = NULL;
static id hook_ISMultisized_image(id self, SEL _cmd, CGSize size, double scale) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        id flat = IOS18RenderFlatStackResource(self, size, scale);
        if (flat) return flat;
        id img = orig_ISMultisized_image(self, _cmd, size, scale);
        return IOS18DebevelIFImageIfNeeded(img, size, scale);
    }
    return orig_ISMultisized_image(self, _cmd, size, scale);
}

static IOS18ImgSizeScaleFn orig_ISStackCat_image = NULL;
static id hook_ISStackCat_image(id self, SEL _cmd, CGSize size, double scale) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        id flat = IOS18RenderFlatStackResource(self, size, scale);
        if (flat) return flat;
    }
    return orig_ISStackCat_image(self, _cmd, size, scale);
}

static IOS18ImgSizeScaleFn orig_ISMultisizedApp_image = NULL;
static id hook_ISMultisizedApp_image(id self, SEL _cmd, CGSize size, double scale) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        id flat = IOS18RenderFlatStackResource(self, size, scale);
        if (flat) return flat;
        id<IOS18ISAssetCatalogProto> me = (id<IOS18ISAssetCatalogProto>)self;
        if ([me respondsToSelector:@selector(_lookupForSize:scale:)]) {
            @try {
                id<IOS18ISAssetCatalogProto> named = [me _lookupForSize:size scale:scale];
                if (named && [named respondsToSelector:@selector(image)]) {
                    CGImageRef cg = [named image];
                    if (cg) {
                        double imgScale = [named respondsToSelector:@selector(scale)] ? [named scale] : scale;
                        if (!isfinite(imgScale) || imgScale <= 0.0) imgScale = (isfinite(scale) && scale > 0.0 ? scale : 3.0);
                        id wrapped = IOS18WrapCGImageInIFImage(cg, imgScale);
                        if (wrapped) return IOS18DebevelIFImageIfNeeded(wrapped, size, scale);
                    }
                }
            } @catch (__unused NSException *e) {}
        }
        id fallbackImg = orig_ISMultisizedApp_image(self, _cmd, size, scale);
        return IOS18DebevelIFImageIfNeeded(fallbackImg, size, scale);
    }
    return orig_ISMultisizedApp_image(self, _cmd, size, scale);
}

static IOS18ImgSizeScaleFn orig_ISStackComp_image = NULL;
static id hook_ISStackComp_image(id self, SEL _cmd, CGSize size, double scale) {
    if (IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass)) {
        id<IOS18ISAssetCatalogProto> me = (id<IOS18ISAssetCatalogProto>)self;
        if ([me respondsToSelector:@selector(wrappedResource)]) {
            id<IOS18ISAssetCatalogProto> wrapped = [me wrappedResource];
            if (wrapped && [wrapped respondsToSelector:@selector(imageForSize:scale:)]) {
                id img = [wrapped imageForSize:size scale:scale];
                if (img) return IOS18DebevelIFImageIfNeeded(img, size, scale);
            }
        }
        id origImg = orig_ISStackComp_image(self, _cmd, size, scale);
        return IOS18DebevelIFImageIfNeeded(origImg, size, scale);
    }
    return orig_ISStackComp_image(self, _cmd, size, scale);
}

// Suppress serialized Liquid Glass iconstack layerData across all stack resource classes
static IOS18ImgSizeScaleFn orig_ISMultisizedApp_layerData = NULL;
static id hook_ISMultisizedApp_layerData(id self, SEL _cmd, CGSize size, double scale) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? nil : orig_ISMultisizedApp_layerData(self, _cmd, size, scale);
}
static IOS18ImgSizeScaleFn orig_ISStackCat_layerData = NULL;
static id hook_ISStackCat_layerData(id self, SEL _cmd, CGSize size, double scale) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? nil : orig_ISStackCat_layerData(self, _cmd, size, scale);
}
static IOS18ImgSizeScaleFn orig_ISStackComp_layerData = NULL;
static id hook_ISStackComp_layerData(id self, SEL _cmd, CGSize size, double scale) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? nil : orig_ISStackComp_layerData(self, _cmd, size, scale);
}
static IOS18ImgSizeScaleFn orig_ISDynStack_layerData = NULL;
static id hook_ISDynStack_layerData(id self, SEL _cmd, CGSize size, double scale) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? nil : orig_ISDynStack_layerData(self, _cmd, size, scale);
}

// Corner radius (0.225 continuous rounded rect)
static IOS18CornerSizeFn orig_ISShapeComp_radius = NULL;
static double hook_ISShapeComp_radius(id self, SEL _cmd, CGSize size) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom) ? fmin(size.width, size.height) * 0.225 : orig_ISShapeComp_radius(self, _cmd, size);
}
static IOS18CornerSizeFn orig_ISContRect_radius = NULL;
static double hook_ISContRect_radius(id self, SEL _cmd, CGSize size) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom) ? fmin(size.width, size.height) * 0.225 : orig_ISContRect_radius(self, _cmd, size);
}
static IOS18CornerSizeFn orig_ISShapeDet_radius = NULL;
static double hook_ISShapeDet_radius(id self, SEL _cmd, CGSize size) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom) ? fmin(size.width, size.height) * 0.225 : orig_ISShapeDet_radius(self, _cmd, size);
}

// Defense-in-depth glass/specular/lighting suppression
static IOS18BoolFn orig_ISCompDesc_legacy = NULL;
static BOOL hook_ISCompDesc_legacy(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? YES : orig_ISCompDesc_legacy(self, _cmd);
}
static IOS18SetBoolFn orig_ISCompDesc_setLegacy = NULL;
static void hook_ISCompDesc_setLegacy(id self, SEL _cmd, BOOL v) {
    orig_ISCompDesc_setLegacy(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? YES : v);
}
static IOS18BoolFn orig_ISRecipeFact_preferRich = NULL;
static BOOL hook_ISRecipeFact_preferRich(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISRecipeFact_preferRich(self, _cmd);
}
static IOS18BoolFn orig_ISIconLayer_light = NULL;
static BOOL hook_ISIconLayer_light(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISIconLayer_light(self, _cmd);
}
static IOS18SetBoolFn orig_ISIconLayer_setLight = NULL;
static void hook_ISIconLayer_setLight(id self, SEL _cmd, BOOL v) {
    orig_ISIconLayer_setLight(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : v);
}

static IOS18DoubleFn orig_ISLG_shadow = NULL;
static double hook_ISLG_shadow(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0.0 : orig_ISLG_shadow(self, _cmd); }
static IOS18DoubleLongFn orig_ISLG_shadowA = NULL;
static double hook_ISLG_shadowA(id self, SEL _cmd, long long a) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0.0 : orig_ISLG_shadowA(self, _cmd, a); }
static IOS18LongFn orig_ISLG_shadowStyle = NULL;
static long long hook_ISLG_shadowStyle(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0 : orig_ISLG_shadowStyle(self, _cmd); }
static IOS18LongLongFn orig_ISLG_shadowStyleA = NULL;
static long long hook_ISLG_shadowStyleA(id self, SEL _cmd, long long a) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0 : orig_ISLG_shadowStyleA(self, _cmd, a); }
static IOS18SetDoubleFn orig_ISLG_setShadow = NULL;
static void hook_ISLG_setShadow(id self, SEL _cmd, double x) { orig_ISLG_setShadow(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0.0 : x); }
static IOS18SetDoubleLongFn orig_ISLG_setShadowA = NULL;
static void hook_ISLG_setShadowA(id self, SEL _cmd, double x, long long a) { orig_ISLG_setShadowA(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0.0 : x, a); }
static IOS18SetLongFn orig_ISLG_setShadowStyle = NULL;
static void hook_ISLG_setShadowStyle(id self, SEL _cmd, long long x) { orig_ISLG_setShadowStyle(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0 : x); }
static IOS18SetLongLongFn orig_ISLG_setShadowStyleA = NULL;
static void hook_ISLG_setShadowStyleA(id self, SEL _cmd, long long x, long long a) { orig_ISLG_setShadowStyleA(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? 0 : x, a); }
static IOS18BoolFn orig_ISLG_hasSpec = NULL;
static BOOL hook_ISLG_hasSpec(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISLG_hasSpec(self, _cmd); }
static IOS18SetBoolFn orig_ISLG_setHasSpec = NULL;
static void hook_ISLG_setHasSpec(id self, SEL _cmd, BOOL v) { orig_ISLG_setHasSpec(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : v); }
static IOS18BoolLongFn orig_ISLG_hasSpecA = NULL;
static BOOL hook_ISLG_hasSpecA(id self, SEL _cmd, long long a) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISLG_hasSpecA(self, _cmd, a); }
static IOS18SetBoolLongFn orig_ISLG_setHasSpecA = NULL;
static void hook_ISLG_setHasSpecA(id self, SEL _cmd, BOOL v, long long a) { orig_ISLG_setHasSpecA(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : v, a); }
static IOS18BoolFn orig_ISLG_overlap = NULL;
static BOOL hook_ISLG_overlap(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISLG_overlap(self, _cmd); }
static IOS18BoolLongFn orig_ISLG_overlapA = NULL;
static BOOL hook_ISLG_overlapA(id self, SEL _cmd, long long a) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISLG_overlapA(self, _cmd, a); }

static IOS18BoolFn orig_ISLE_hasEff = NULL;
static BOOL hook_ISLE_hasEff(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISLE_hasEff(self, _cmd); }
static IOS18SetBoolFn orig_ISLE_setHasEff = NULL;
static void hook_ISLE_setHasEff(id self, SEL _cmd, BOOL v) { orig_ISLE_setHasEff(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : v); }
static IOS18BoolLongFn orig_ISLE_hasEffA = NULL;
static BOOL hook_ISLE_hasEffA(id self, SEL _cmd, long long a) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISLE_hasEffA(self, _cmd, a); }
static IOS18SetBoolLongFn orig_ISLE_setHasEffA = NULL;
static void hook_ISLE_setHasEffA(id self, SEL _cmd, BOOL v, long long a) { orig_ISLE_setHasEffA(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : v, a); }

static IOS18BoolFn orig_ISDarkSeg_light = NULL;
static BOOL hook_ISDarkSeg_light(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISDarkSeg_light(self, _cmd); }
static IOS18BoolFn orig_ISTintSeg_light = NULL;
static BOOL hook_ISTintSeg_light(id self, SEL _cmd) { return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ISTintSeg_light(self, _cmd); }

// Client-side ISConcreteIcon hooks (ONLY active when iconservicesagent is NOT hooked)
static IOS18IdIdFn orig_ISConcrete_imageFromStore = NULL;
static id hook_ISConcrete_imageFromStore(id self, SEL _cmd, id descriptor) {
    if (IOS18ShouldLocallyGenerateIcon(self, descriptor)) {
        id localImg = IOS18GenerateLocalImageForIcon(self, descriptor);
        if (localImg) return localImg;
    }
    return orig_ISConcrete_imageFromStore(self, _cmd, descriptor);
}

static IOS18IdIdFn orig_ISConcrete_generate = NULL;
static id hook_ISConcrete_generate(id self, SEL _cmd, id descriptor) {
    if (IOS18ShouldLocallyGenerateIcon(self, descriptor)) {
        id localImg = IOS18GenerateLocalImageForIcon(self, descriptor);
        if (localImg) return localImg;
    }
    return orig_ISConcrete_generate(self, _cmd, descriptor);
}

static IOS18VoidIdBlockFn orig_ISConcrete_generateComp = NULL;
static void hook_ISConcrete_generateComp(id self, SEL _cmd, id descriptor, void (^completion)(id image)) {
    if (completion && IOS18ShouldLocallyGenerateIcon(self, descriptor)) {
        id descCopy = [descriptor copy];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            @autoreleasepool {
                id localImg = IOS18ISFeatOn(IOS18FeatIconPipelineMask)
                    ? IOS18GenerateLocalImageForIcon(self, descCopy) : nil;
                if (localImg) completion(localImg);
                else orig_ISConcrete_generateComp(self, _cmd, descCopy, completion);
            }
        });
        return;
    }
    orig_ISConcrete_generateComp(self, _cmd, descriptor, completion);
}

// ----------------------------------------------------------------------------
// Hook Implementations: IconFoundation, CoreUI, IconRendering
// ----------------------------------------------------------------------------
static IOS18BoolFn orig_IFDefaults_isSolarium = NULL;
static BOOL hook_IFDefaults_isSolarium(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom | IOS18FeatThirdPartyDeGlass) ? NO : orig_IFDefaults_isSolarium(self, _cmd);
}
static IOS18BoolFn orig_IFDefaults_iconStackAllowed = NULL;
static BOOL hook_IFDefaults_iconStackAllowed(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom | IOS18FeatThirdPartyDeGlass) ? NO : orig_IFDefaults_iconStackAllowed(self, _cmd);
}
static IOS18BoolFn orig_IFSymbol_useIconStack = NULL;
static BOOL hook_IFSymbol_useIconStack(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatClassicIconGeom) ? NO : orig_IFSymbol_useIconStack(self, _cmd);
}
static IOS18ImgSizeScaleFn orig_IFImageBag_image = NULL;
static id hook_IFImageBag_image(id self, SEL _cmd, CGSize size, double scale) {
    id img = orig_IFImageBag_image(self, _cmd, size, scale);
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? IOS18DebevelIFImageIfNeeded(img, size, scale) : img;
}

static IOS18DoubleFn orig_CUIGraphic_cornerRadius = NULL;
static double hook_CUIGraphic_cornerRadius(id self, SEL _cmd) {
    double r = orig_CUIGraphic_cornerRadius(self, _cmd);
    if (IOS18ISFeatOn(IOS18FeatClassicIconGeom) && r >= 0.24 && r <= 0.28) {
        return 0.225;
    }
    return r;
}

static IOS18CUIFinalizedFn orig_CUINILS_finalized = NULL;
static id hook_CUINILS_finalized(id self, SEL _cmd, CGSize size, long long scale, long long device,
                                 unsigned long long appearance, id mode, unsigned long long direction, BOOL legacy) {
    return orig_CUINILS_finalized(self, _cmd, size, scale, device, appearance, mode, direction,
                                  IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? YES : legacy);
}
static IOS18CUIISImgFn orig_CUINILS_isImg = NULL;
static id hook_CUINILS_isImg(id self, SEL _cmd, CGSize size, long long scale, unsigned long long platform,
                             long long appearance, long long variant, id color, BOOL legacy, unsigned long long bg) {
    return orig_CUINILS_isImg(self, _cmd, size, scale, platform, appearance, variant, color,
                              IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? YES : legacy, bg);
}

static IOS18BoolFn orig_ICRGlobal_effects = NULL;
static BOOL hook_ICRGlobal_effects(id self, SEL _cmd) {
    return IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : orig_ICRGlobal_effects(self, _cmd);
}
static IOS18SetBoolFn orig_ICRGlobal_setEffects = NULL;
static void hook_ICRGlobal_setEffects(id self, SEL _cmd, BOOL v) {
    orig_ICRGlobal_setEffects(self, _cmd, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? NO : v);
}
static IOS18ICRRenderFn orig_ICRFinal_render = NULL;
static CGImageRef hook_ICRFinal_render(id self, SEL _cmd, id cfg, BOOL excludeSpec) {
    return orig_ICRFinal_render(self, _cmd, cfg, IOS18ISFeatOn(IOS18FeatThirdPartyDeGlass) ? YES : excludeSpec);
}

// ----------------------------------------------------------------------------
// Idempotent Hook Installation (supports both launch-time and lazy dlopen)
// ----------------------------------------------------------------------------
static atomic_bool sInstalledIS = false;
static atomic_bool sInstalledIF = false;
static atomic_bool sInstalledCUI = false;
static atomic_bool sInstalledICR = false;

static void IOS18InstallIconServicesHooks(void) {
    Class isDefaults = NSClassFromString(@"ISDefaults");
    if (!isDefaults) return;
    if (atomic_exchange(&sInstalledIS, true)) return;

    // Conform IOS18ClassicAppIconResource to ISAssetCatalogResource's protocols
    Class refCls = NSClassFromString(@"ISAssetCatalogResource");
    if (refCls) {
        unsigned int pCount = 0;
        Protocol * __unsafe_unretained *protos = class_copyProtocolList(refCls, &pCount);
        if (protos) {
            for (unsigned int i = 0; i < pCount; i++) {
                class_addProtocol([IOS18ClassicAppIconResource class], protos[i]);
            }
            free(protos);
        }
    }

    IOS18HookInstance(isDefaults, NSSelectorFromString(@"isSolariumEnabled"), (IMP)hook_ISDefaults_isSolarium, (IMP *)&orig_ISDefaults_isSolarium);
    IOS18HookInstance(isDefaults, NSSelectorFromString(@"isEnhancedGlassEnabled"), (IMP)hook_ISDefaults_isEnhancedGlass, (IMP *)&orig_ISDefaults_isEnhancedGlass);
    IOS18HookInstance(isDefaults, NSSelectorFromString(@"isSolariumCornerRadiusEnabled"), (IMP)hook_ISDefaults_isSolariumCorner, (IMP *)&orig_ISDefaults_isSolariumCorner);
    IOS18HookInstance(isDefaults, NSSelectorFromString(@"iconStackAppIconsAllowed"), (IMP)hook_ISDefaults_iconStackAllowed, (IMP *)&orig_ISDefaults_iconStackAllowed);
    IOS18HookInstance(isDefaults, NSSelectorFromString(@"enableAppIconOverides"), (IMP)hook_ISDefaults_enableOverrides, (IMP *)&orig_ISDefaults_enableOverrides);
    IOS18HookInstance(isDefaults, NSSelectorFromString(@"isDarkIconDimmingForDedicatedAssetsEnabled"), (IMP)hook_ISDefaults_darkDimming, (IMP *)&orig_ISDefaults_darkDimming);
    IOS18HookInstance(isDefaults, NSSelectorFromString(@"prepareImageBagIconsOutOfProcess"), (IMP)hook_ISDefaults_prepBagOOP, (IMP *)&orig_ISDefaults_prepBagOOP);

    Class platInfo = NSClassFromString(@"ISPlatformInfo");
    IOS18HookInstance(platInfo, NSSelectorFromString(@"supportsRequestingIconStacksForPlatform:"), (IMP)hook_ISPlatformInfo_supportsStacks, (IMP *)&orig_ISPlatformInfo_supportsStacks);

    Class customMgr = NSClassFromString(@"ISCustomIconManager");
    IOS18HookInstance(customMgr, NSSelectorFromString(@"overrideResourceForBundleIdentifier:"), (IMP)hook_ISCustomIconManager_override, (IMP *)&orig_ISCustomIconManager_override);

    Class appIdIcon = NSClassFromString(@"ISApplicationIdentityIcon");
    IOS18HookInstance(appIdIcon, NSSelectorFromString(@"_makeResourceProviderAllowIconResourceFallback:"), (IMP)hook_ISAppIdentity_makeRP, (IMP *)&orig_ISAppIdentity_makeRP);

    Class rpCls = NSClassFromString(@"ISResourceProvider");
    static const char *const kResFromBundleArgs[3] = { "@", "@", @encode(NSUInteger) };
    IOS18HookClassSig(rpCls, NSSelectorFromString(@"resourceWithBundleURL:iconDictionary:options:"),
                      (IMP)hook_ISRP_resFromBundle, (IMP *)&orig_ISRP_resFromBundle,
                      3, "@", kResFromBundleArgs);
    IOS18SwizzleInitMethod(rpCls, NSSelectorFromString(@"initWithResource:templateResource:"), @selector(ios18_initWithResource:templateResource:));
    IOS18HookInstance(rpCls, NSSelectorFromString(@"configureProviderFromDescriptor:"), (IMP)hook_ISRP_configure, (IMP *)&orig_ISRP_configure);

    Class recRP = NSClassFromString(@"ISRecordResourceProvider");
    IOS18HookInstance(recRP, NSSelectorFromString(@"iconResource"), (IMP)hook_ISRecordRP_iconResource, (IMP *)&orig_ISRecordRP_iconResource);
    IOS18HookInstance(recRP, NSSelectorFromString(@"configureProviderFromDescriptor:"), (IMP)hook_ISRecordRP_configure, (IMP *)&orig_ISRecordRP_configure);

    Class assetCat = NSClassFromString(@"ISAssetCatalogResource");
    static const char *const kAssetCatCreateArgs[5] = { "@", "@", @encode(NSUInteger), @encode(BOOL), "^@" };
    IOS18HookClassSig(assetCat, NSSelectorFromString(@"assetCatalogResourceWithURL:imageName:platform:isAppLike:error:"),
                      (IMP)hook_ISAssetCat_create, (IMP *)&orig_ISAssetCat_create,
                      5, "@", kAssetCatCreateArgs);
    IOS18HookInstance(assetCat, NSSelectorFromString(@"hasDarkResource"), (IMP)hook_ISAssetCat_hasDark, (IMP *)&orig_ISAssetCat_hasDark);
    IOS18HookInstance(assetCat, NSSelectorFromString(@"imageForSize:scale:"), (IMP)hook_ISAssetCat_image, (IMP *)&orig_ISAssetCat_image);

    Class multiBase = NSClassFromString(@"ISMultisizedAssetCatalogResource");
    if (multiBase && multiBase != assetCat) {
        Method mBase = class_getInstanceMethod(multiBase, NSSelectorFromString(@"imageForSize:scale:"));
        Method mCat  = class_getInstanceMethod(assetCat, NSSelectorFromString(@"imageForSize:scale:"));
        if (mBase && mBase != mCat) {
            IOS18HookInstance(multiBase, NSSelectorFromString(@"imageForSize:scale:"), (IMP)hook_ISMultisized_image, (IMP *)&orig_ISMultisized_image);
        }
    }

    Class stackCat = NSClassFromString(@"ISIconStackAssetCatalogResource");
    IOS18HookInstance(stackCat, NSSelectorFromString(@"imageForSize:scale:"), (IMP)hook_ISStackCat_image, (IMP *)&orig_ISStackCat_image);
    IOS18HookInstance(stackCat, NSSelectorFromString(@"layerDataForSize:scale:"), (IMP)hook_ISStackCat_layerData, (IMP *)&orig_ISStackCat_layerData);

    Class multiCat = NSClassFromString(@"ISMultisizedAppAssetCatalogResource");
    IOS18HookInstance(multiCat, NSSelectorFromString(@"imageForSize:scale:"), (IMP)hook_ISMultisizedApp_image, (IMP *)&orig_ISMultisizedApp_image);
    IOS18HookInstance(multiCat, NSSelectorFromString(@"layerDataForSize:scale:"), (IMP)hook_ISMultisizedApp_layerData, (IMP *)&orig_ISMultisizedApp_layerData);

    Class stackComp = NSClassFromString(@"ISIconStackCompositeResource");
    IOS18HookInstance(stackComp, NSSelectorFromString(@"imageForSize:scale:"), (IMP)hook_ISStackComp_image, (IMP *)&orig_ISStackComp_image);
    IOS18HookInstance(stackComp, NSSelectorFromString(@"layerDataForSize:scale:"), (IMP)hook_ISStackComp_layerData, (IMP *)&orig_ISStackComp_layerData);

    Class dynStack = NSClassFromString(@"ISDynamicIconStackResource");
    IOS18HookInstance(dynStack, NSSelectorFromString(@"layerDataForSize:scale:"), (IMP)hook_ISDynStack_layerData, (IMP *)&orig_ISDynStack_layerData);

    static const char *const kSizeArg[1] = { @encode(CGSize) };
    Class shapeComp = NSClassFromString(@"ISShapeCompositorResource");
    IOS18HookClassSig(shapeComp, NSSelectorFromString(@"continuousCornerRadiusForSize:"),
                      (IMP)hook_ISShapeComp_radius, (IMP *)&orig_ISShapeComp_radius,
                      1, @encode(double), kSizeArg);

    Class contRect = NSClassFromString(@"ISContinuousRoundedRect");
    IOS18HookInstance(contRect, NSSelectorFromString(@"_cornerRadiusForSize:"), (IMP)hook_ISContRect_radius, (IMP *)&orig_ISContRect_radius);

    Class shapeDet = NSClassFromString(@"ISShapeDetection");
    IOS18HookClassSig(shapeDet, NSSelectorFromString(@"standardCornerRadiusForSize:"),
                      (IMP)hook_ISShapeDet_radius, (IMP *)&orig_ISShapeDet_radius,
                      1, @encode(double), kSizeArg);

    Class compDesc = NSClassFromString(@"ISCompositingDescriptor");
    IOS18HookInstance(compDesc, NSSelectorFromString(@"useLegacyCompatibilityMode"), (IMP)hook_ISCompDesc_legacy, (IMP *)&orig_ISCompDesc_legacy);
    IOS18HookInstance(compDesc, NSSelectorFromString(@"setUseLegacyCompatibilityMode:"), (IMP)hook_ISCompDesc_setLegacy, (IMP *)&orig_ISCompDesc_setLegacy);

    Class recipeFact = NSClassFromString(@"ISRecipeFactory");
    IOS18HookInstance(recipeFact, NSSelectorFromString(@"preferRichRecipe"), (IMP)hook_ISRecipeFact_preferRich, (IMP *)&orig_ISRecipeFact_preferRich);

    Class iconLayer = NSClassFromString(@"ISIconLayer");
    IOS18HookInstance(iconLayer, NSSelectorFromString(@"hasLightEffects"), (IMP)hook_ISIconLayer_light, (IMP *)&orig_ISIconLayer_light);
    IOS18HookInstance(iconLayer, NSSelectorFromString(@"setHasLightEffects:"), (IMP)hook_ISIconLayer_setLight, (IMP *)&orig_ISIconLayer_setLight);

    Class lg = NSClassFromString(@"ISIconLayerGroup");
    IOS18HookInstance(lg, NSSelectorFromString(@"shadow"), (IMP)hook_ISLG_shadow, (IMP *)&orig_ISLG_shadow);
    IOS18HookInstance(lg, NSSelectorFromString(@"shadowForAppearance:"), (IMP)hook_ISLG_shadowA, (IMP *)&orig_ISLG_shadowA);
    IOS18HookInstance(lg, NSSelectorFromString(@"shadowStyle"), (IMP)hook_ISLG_shadowStyle, (IMP *)&orig_ISLG_shadowStyle);
    IOS18HookInstance(lg, NSSelectorFromString(@"shadowStyleForAppearance:"), (IMP)hook_ISLG_shadowStyleA, (IMP *)&orig_ISLG_shadowStyleA);
    IOS18HookInstance(lg, NSSelectorFromString(@"setShadow:"), (IMP)hook_ISLG_setShadow, (IMP *)&orig_ISLG_setShadow);
    IOS18HookInstance(lg, NSSelectorFromString(@"setShadow:forAppearance:"), (IMP)hook_ISLG_setShadowA, (IMP *)&orig_ISLG_setShadowA);
    IOS18HookInstance(lg, NSSelectorFromString(@"setShadowStyle:"), (IMP)hook_ISLG_setShadowStyle, (IMP *)&orig_ISLG_setShadowStyle);
    IOS18HookInstance(lg, NSSelectorFromString(@"setShadowStyle:forAppearance:"), (IMP)hook_ISLG_setShadowStyleA, (IMP *)&orig_ISLG_setShadowStyleA);
    IOS18HookInstance(lg, NSSelectorFromString(@"hasSpecular"), (IMP)hook_ISLG_hasSpec, (IMP *)&orig_ISLG_hasSpec);
    IOS18HookInstance(lg, NSSelectorFromString(@"setHasSpecular:"), (IMP)hook_ISLG_setHasSpec, (IMP *)&orig_ISLG_setHasSpec);
    IOS18HookInstance(lg, NSSelectorFromString(@"hasSpecularForAppearance:"), (IMP)hook_ISLG_hasSpecA, (IMP *)&orig_ISLG_hasSpecA);
    IOS18HookInstance(lg, NSSelectorFromString(@"setHasSpecular:forAppearance:"), (IMP)hook_ISLG_setHasSpecA, (IMP *)&orig_ISLG_setHasSpecA);
    IOS18HookInstance(lg, NSSelectorFromString(@"hasOverlappingChildSpecularsCombined"), (IMP)hook_ISLG_overlap, (IMP *)&orig_ISLG_overlap);
    IOS18HookInstance(lg, NSSelectorFromString(@"hasOverlappingChildSpecularsCombinedForAppearance:"), (IMP)hook_ISLG_overlapA, (IMP *)&orig_ISLG_overlapA);

    Class le = NSClassFromString(@"ISIconLayerElement");
    IOS18HookInstance(le, NSSelectorFromString(@"hasEffects"), (IMP)hook_ISLE_hasEff, (IMP *)&orig_ISLE_hasEff);
    IOS18HookInstance(le, NSSelectorFromString(@"setHasEffects:"), (IMP)hook_ISLE_setHasEff, (IMP *)&orig_ISLE_setHasEff);
    IOS18HookInstance(le, NSSelectorFromString(@"hasEffectsForAppearance:"), (IMP)hook_ISLE_hasEffA, (IMP *)&orig_ISLE_hasEffA);
    IOS18HookInstance(le, NSSelectorFromString(@"setHasEffects:forAppearance:"), (IMP)hook_ISLE_setHasEffA, (IMP *)&orig_ISLE_setHasEffA);

    Class darkSeg = NSClassFromString(@"ISFallbackIconDarkSegmented");
    IOS18HookInstance(darkSeg, NSSelectorFromString(@"drawsLightingEffects"), (IMP)hook_ISDarkSeg_light, (IMP *)&orig_ISDarkSeg_light);

    Class tintSeg = NSClassFromString(@"ISFallbackIconTintedSegmented");
    IOS18HookInstance(tintSeg, NSSelectorFromString(@"drawsLightingEffects"), (IMP)hook_ISTintSeg_light, (IMP *)&orig_ISTintSeg_light);

    // Client-side local ISGenerationRequest fallback (transparently inactive when iconservicesagent is hooked)
    if (!kIsIconServicesAgent) {
        Class concrete = NSClassFromString(@"ISConcreteIcon");
        IOS18HookInstance(concrete, NSSelectorFromString(@"_imageFromStoreForDescriptor:"), (IMP)hook_ISConcrete_imageFromStore, (IMP *)&orig_ISConcrete_imageFromStore);
        IOS18HookInstance(concrete, NSSelectorFromString(@"generateImageWithDescriptor:"), (IMP)hook_ISConcrete_generate, (IMP *)&orig_ISConcrete_generate);
        IOS18HookInstance(concrete, NSSelectorFromString(@"generateImageWithDescriptor:completion:"), (IMP)hook_ISConcrete_generateComp, (IMP *)&orig_ISConcrete_generateComp);
    }
}

static void IOS18InstallIconFoundationHooks(void) {
    Class ifDefaults = NSClassFromString(@"IFDefaults");
    Class ifSym = NSClassFromString(@"IFSymbol");
    if (!ifDefaults && !ifSym) return;
    if (atomic_exchange(&sInstalledIF, true)) return;

    IOS18HookInstance(ifDefaults, NSSelectorFromString(@"isSolariumEnabled"), (IMP)hook_IFDefaults_isSolarium, (IMP *)&orig_IFDefaults_isSolarium);
    IOS18HookInstance(ifDefaults, NSSelectorFromString(@"iconStackAppIconsAllowed"), (IMP)hook_IFDefaults_iconStackAllowed, (IMP *)&orig_IFDefaults_iconStackAllowed);
    IOS18HookInstance(ifSym, NSSelectorFromString(@"_useIconStack"), (IMP)hook_IFSymbol_useIconStack, (IMP *)&orig_IFSymbol_useIconStack);

    Class ifBag = NSClassFromString(@"IFImageBag");
    IOS18HookInstance(ifBag, NSSelectorFromString(@"imageForSize:scale:"), (IMP)hook_IFImageBag_image, (IMP *)&orig_IFImageBag_image);
}

static void IOS18InstallCoreUIHooks(void) {
    Class graphicOpts = NSClassFromString(@"CUIVectorGlyphGraphicVariantOptions");
    Class layerStack = NSClassFromString(@"CUINamedIconLayerStack");
    if (!graphicOpts && !layerStack) return;
    if (atomic_exchange(&sInstalledCUI, true)) return;

    IOS18HookInstanceSig(graphicOpts, NSSelectorFromString(@"roundedRectCornerRadius"),
                         (IMP)hook_CUIGraphic_cornerRadius, (IMP *)&orig_CUIGraphic_cornerRadius,
                         0, @encode(double), NULL);
    static const char *const kFinalizedArgs[7] = {
        @encode(CGSize), @encode(long long), @encode(long long),
        @encode(unsigned long long), "@", @encode(unsigned long long), @encode(BOOL)
    };
    IOS18HookInstanceSig(layerStack,
                         NSSelectorFromString(@"finalizedIconWithSize:scale:deviceClass:appearance:renderingMode:layoutDirection:isLegacyContent:"),
                         (IMP)hook_CUINILS_finalized, (IMP *)&orig_CUINILS_finalized,
                         7, "@", kFinalizedArgs);
    static const char *const kISImgArgs[8] = {
        @encode(CGSize), @encode(long long), @encode(unsigned long long),
        @encode(long long), @encode(long long), "@", @encode(BOOL), @encode(unsigned long long)
    };
    IOS18HookInstanceSig(layerStack,
                         NSSelectorFromString(@"_IS_imageWithSize:scale:platform:appearance:appearanceVariant:tintColor:isLegacy:background:"),
                         (IMP)hook_CUINILS_isImg, (IMP *)&orig_CUINILS_isImg,
                         8, "@", kISImgArgs);
}

static void IOS18InstallIconRenderingHooks(void) {
    Class icrGlobal = NSClassFromString(@"ICRGlobalConfiguration");
    Class icrFinal = NSClassFromString(@"ICRFinalizedIcon");
    if (!icrGlobal && !icrFinal) return;
    if (atomic_exchange(&sInstalledICR, true)) return;

    IOS18HookInstanceSig(icrGlobal, NSSelectorFromString(@"effectsAreEnabled"),
                         (IMP)hook_ICRGlobal_effects, (IMP *)&orig_ICRGlobal_effects,
                         0, @encode(BOOL), NULL);
    static const char *const kBoolArg[1] = { @encode(BOOL) };
    IOS18HookInstanceSig(icrGlobal, NSSelectorFromString(@"setEffectsAreEnabled:"),
                         (IMP)hook_ICRGlobal_setEffects, (IMP *)&orig_ICRGlobal_setEffects,
                         1, @encode(void), kBoolArg);
    static const char *const kRenderArgs[2] = { "@", @encode(BOOL) };
    IOS18HookInstanceSig(icrFinal,
                         NSSelectorFromString(@"renderedFullBleedIconWithConfiguration:excludeChicletSpecularHighlights:"),
                         (IMP)hook_ICRFinal_render, (IMP *)&orig_ICRFinal_render,
                         2, @encode(CGImageRef), kRenderArgs);
}

static void IOS18InstallAllAvailableHooks(void) {
    if (!atomic_load(&sInstalledIS)) IOS18InstallIconServicesHooks();
    if (!atomic_load(&sInstalledIF)) IOS18InstallIconFoundationHooks();
    if (!atomic_load(&sInstalledCUI)) IOS18InstallCoreUIHooks();
    if (!atomic_load(&sInstalledICR)) IOS18InstallIconRenderingHooks();
}

static inline bool IOS18AllIconHooksInstalled(void) {
    return atomic_load(&sInstalledIS) && atomic_load(&sInstalledIF) &&
           atomic_load(&sInstalledCUI) && atomic_load(&sInstalledICR);
}

static atomic_bool sCtorReady = false;
static atomic_bool sDyldRegistered = false;

static void IOS18DyldImageAdded(const struct mach_header *mh, intptr_t vmaddr_slide) {
    (void)vmaddr_slide;
    if (!atomic_load(&sCtorReady) || !IOS18ISFeatOn(IOS18FeatIconPipelineMask)) return;
    if (IOS18AllIconHooksInstalled()) return;
    Dl_info info;
    if (!dladdr(mh, &info) || !info.dli_fname) return;
    const char *p = info.dli_fname;
    if (strstr(p, "IconServices") || strstr(p, "IconFoundation") ||
        strstr(p, "CoreUI") || strstr(p, "IconRendering")) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            IOS18InstallAllAvailableHooks();
        });
    }
}

static void IOS18EnsureIconHooksAndDyldRegistered(void) {
    if (!IOS18ISFeatOn(IOS18FeatIconPipelineMask)) return;
    IOS18InstallAllAvailableHooks();
    if (!IOS18AllIconHooksInstalled() && !atomic_exchange(&sDyldRegistered, true)) {
        // Registration synchronously replays every loaded image. Ignore
        // that replay instead of calling dladdr for each binary. Recheck
        // missing classes once after enabling future image notifications
        // to cover loads racing with registration.
        _dyld_register_func_for_add_image(IOS18DyldImageAdded);
        atomic_store(&sCtorReady, true);
        IOS18InstallAllAvailableHooks();
    } else {
        atomic_store(&sCtorReady, true);
    }
}

static BOOL IOS18ISReloadPrefs(void) {
    BOOL safeActive = AGIsSafeModeFlagPresent() ? YES : NO;
    atomic_store_explicit(&sISSafeModeActive, safeActive ? true : false, memory_order_relaxed);
    NSDictionary *dict = IOS18LoadValidatedPrefs(NULL);
    atomic_store_explicit(&sISPerfProfile, (uint8_t)IOS18PrefsPerformanceProfile(dict), memory_order_relaxed);
    uint32_t mask = (IOS18PrefsFlagFileExists("disable") || safeActive)
        ? IOS18FeatNone
        : IOS18MaskFromPrefsDictionary(dict, YES);
    uint32_t previous = atomic_exchange_explicit(&sISFeatureMask, mask, memory_order_relaxed);
    IOS18RefreshAdaptiveCacheLimits();
    return IOS18IconRenderingChanged(previous, mask);
}

static void IOS18UpdateIconCaches(BOOL force) {
    // Serialize the two Darwin callbacks, not render requests. Do not flush
    // for debug changes or an Apply that leaves effective icon bits unchanged.
    @synchronized([IOS18CGImageBox class]) {
        BOOL changed = IOS18ISReloadPrefs();
        if (IOS18ISFeatOn(IOS18FeatIconPipelineMask)) {
            IOS18EnsureIconHooksAndDyldRegistered();
        }
        if (kIsIconServicesAgent) {
            IOS18PublishAgentActiveState(IOS18ISFeatOn(IOS18FeatIconPipelineMask));
        }
        if (!force && !changed) return;
        if (force || kIsIconServicesAgent) IOS18InvalidateClassicIconsIndex();
        if (kIsIconServicesAgent) {
            IOS18PurgeIconsCacheDirectory(IOS18CacheStampForCurrentState(), YES);
        } else {
            IOS18ResetImageCaches(force || !IOS18ISFeatOn(IOS18FeatClassicSystemIcons));
        }
    }
}

// ----------------------------------------------------------------------------
// Constructor
// ----------------------------------------------------------------------------
__attribute__((constructor))
static void IOS18ClassicIconsInit(void) {
    @autoreleasepool {
        // Strict system version scope gate: iOS 26.0.0 .. 27.0.1 only.
        if (!AGIsSupportedSystemVersion()) {
            atomic_store_explicit(&sISFeatureMask, IOS18FeatNone, memory_order_relaxed);
            return;
        }

        kISProcessName = [[[NSProcessInfo processInfo] processName] copy] ?: @"";
        kIsIconServicesAgent = [kISProcessName isEqualToString:@"iconservicesagent"];
        if (kIsIconServicesAgent) {
            kISProcessRole = AGProcessRoleIconServicesAgent;
        } else if ([kISProcessName isEqualToString:@"SpringBoard"]) {
            kISProcessRole = AGProcessRoleSpringBoard;
        } else if ([kISProcessName isEqualToString:@"Spotlight"]) {
            kISProcessRole = AGProcessRoleSpotlight;
        } else {
            kISProcessRole = AGProcessRoleApp;
        }

        IOS18ISReloadPrefs();

        if (kIsIconServicesAgent) {
            IOS18ValidateOrPurgeIconsCache();
            IOS18PublishAgentActiveState(IOS18ISFeatOn(IOS18FeatIconPipelineMask));
        }

        if (IOS18PrefsFlagFileExists("disable")) {
            return;
        }

        // Settings changes update client rendering immediately (including re-enabling
        // a process that launched while icons were disabled). Only Apply asks the
        // agent to reconcile its shared on-disk cache.
        dispatch_queue_t updates = kIsIconServicesAgent ? dispatch_get_main_queue()
            : dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
        static int sPurgeToken, sUpdateToken, sReleaseToken;
        notify_register_dispatch(kIOS18PurgeNotify, &sPurgeToken, updates, ^(int token) {
            (void)token;
            IOS18UpdateIconCaches(YES);
        });
        notify_register_dispatch(kIsIconServicesAgent ? kIOS18ApplyIconsNotify : kIOS18IconPrefsChangedNotify,
                                 &sUpdateToken, updates, ^(int token) {
            (void)token;
            IOS18UpdateIconCaches(NO);
        });
        notify_register_dispatch(kIOS18ReleaseCachesNotify, &sReleaseToken, updates, ^(int token) {
            (void)token;
            IOS18ResetImageCaches(YES);
            IOS18ISLog(@"Released icon image caches on user request.");
        });

        // Event-driven memory pressure & power/thermal monitors (zero polling timers).
        AGInstallMemoryPressureMonitor(^(AGMemoryPressureLevel level) {
            IOS18RefreshAdaptiveCacheLimits();
            if (level >= AGMemPressureWarning) {
                IOS18ResetImageCaches(level == AGMemPressureCritical);
                if (IOS18ISFeatOn(IOS18FeatDebugLog)) {
                    IOS18ISLog([NSString stringWithFormat:@"Trimmed icon caches under memory pressure (level=%u).", (unsigned)level]);
                }
            }
        });
        AGInstallPowerAndThermalMonitor(^(BOOL lowPower, AGThermalLevel thermal) {
            (void)lowPower;
            (void)thermal;
            IOS18RefreshAdaptiveCacheLimits();
        });
        // The monitor seeds the current power/thermal state without calling
        // its change callback. Honor that initial state before installing hooks.
        IOS18RefreshAdaptiveCacheLimits();

        if (!IOS18ISFeatOn(IOS18FeatIconPipelineMask)) {
            if (kIsIconServicesAgent) {
                IOS18ISLog(@"Icon pipeline disabled in iconservicesagent by settings, Safe Mode, or disable flag.");
            }
            return;
        }

        IOS18EnsureIconHooksAndDyldRegistered();

        if (IOS18ISFeatOn(IOS18FeatDebugLog) &&
            (kIsIconServicesAgent ||
             [kISProcessName isEqualToString:@"SpringBoard"] ||
             [kISProcessName isEqualToString:@"Preferences"] ||
             [kISProcessName isEqualToString:@"Spotlight"] ||
             [kISProcessName isEqualToString:@"SharingViewService"])) {
            const AGSystemRuntimeInfo *sys = AGCurrentSystemInfo();
            IOS18ISLog([NSString stringWithFormat:
                @"Icon pipeline active (version=%@, iOS=%s [%s], agent=%d, agentActive=%d, mask=0x%06x, IS=%d, IF=%d, CUI=%d, ICR=%d, icons=%@)",
                kIOS18PackageVersion,
                sys->versionString,
                sys->build,
                (int)kIsIconServicesAgent,
                (int)IOS18IsIconServicesAgentActive(),
                IOS18ISFeatureMask(),
                (int)atomic_load(&sInstalledIS),
                (int)atomic_load(&sInstalledIF),
                (int)atomic_load(&sInstalledCUI),
                (int)atomic_load(&sInstalledICR),
                IOS18CurrentClassicIcons().directory ?: @"none"]);
        }
    }
}
