// FlatStack.h
// Clean-room direct CoreUI CSI multi-layer .iconstack flat renderer
// Pure Foundation + CoreGraphics + CoreFoundation (zero UIKit dependency — safe in iconservicesagent)
// Objective-C ARC compatible

#ifndef FLAT_STACK_H
#define FLAT_STACK_H

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <math.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import "IconMaskBounds.h"
#import "LayerKey.h"
#import <stdatomic.h>

// ----------------------------------------------------------------------------
// Dynamic loaders for CoreSVG & libcompression (zero private-SDK link deps)
// ----------------------------------------------------------------------------
typedef void *IOS18SVGDocRef;
typedef IOS18SVGDocRef (*IOS18SVGCreateFn)(CFDataRef data, CFDictionaryRef options);
typedef CGSize (*IOS18SVGSizeFn)(IOS18SVGDocRef doc);
typedef void (*IOS18SVGDrawFn)(CGContextRef ctx, IOS18SVGDocRef doc);
typedef void (*IOS18SVGReleaseFn)(IOS18SVGDocRef doc);
typedef size_t (*IOS18CompDecodeFn)(uint8_t *dst, size_t dstSize,
                                    const uint8_t *src, size_t srcSize,
                                    void *scratch, int algorithm);

static IOS18SVGCreateFn  sIOS18SVGCreate  = NULL;
static IOS18SVGSizeFn    sIOS18SVGSize    = NULL;
static IOS18SVGDrawFn    sIOS18SVGDraw    = NULL;
static IOS18SVGReleaseFn sIOS18SVGRelease = NULL;
static IOS18CompDecodeFn sIOS18CompDecode = NULL;

static void IOS18LoadFlatStackRuntime(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *svg = dlopen("/System/Library/PrivateFrameworks/CoreSVG.framework/CoreSVG", RTLD_LAZY | RTLD_LOCAL);
        if (svg) {
            sIOS18SVGCreate  = (IOS18SVGCreateFn)dlsym(svg, "CGSVGDocumentCreateFromData");
            sIOS18SVGSize    = (IOS18SVGSizeFn)dlsym(svg, "CGSVGDocumentGetCanvasSize");
            sIOS18SVGDraw    = (IOS18SVGDrawFn)dlsym(svg, "CGContextDrawSVGDocument");
            sIOS18SVGRelease = (IOS18SVGReleaseFn)dlsym(svg, "CGSVGDocumentRelease");
        }
        void *comp = dlopen("/usr/lib/libcompression.dylib", RTLD_LAZY | RTLD_LOCAL);
        if (comp) {
            sIOS18CompDecode = (IOS18CompDecodeFn)dlsym(comp, "compression_decode_buffer");
        }
    });
}

static CGColorSpaceRef IOS18ExtSRGBSpace(void) {
    static CGColorSpaceRef cs = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cs = CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB);
        if (!cs) cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    });
    return cs;
}

static CGColorSpaceRef IOS18DisplayP3Space(void) {
    static CGColorSpaceRef cs = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cs = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
        if (!cs) cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    });
    return cs;
}

static CGColorSpaceRef IOS18SRGBSpace(void) {
    static CGColorSpaceRef cs = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    });
    return cs;
}

static CGColorSpaceRef IOS18DeviceGraySpace(void) {
    static CGColorSpaceRef cs = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cs = CGColorSpaceCreateDeviceGray();
    });
    return cs;
}

// ----------------------------------------------------------------------------
// Internal CSI Index Structures (O(1) lookup by name and theme identifier)
// ----------------------------------------------------------------------------
@class IOS18CSILayerRef;
@interface IOS18CSIRendition : NSObject
@property (nonatomic, strong) NSArray<IOS18CSILayerRef *> *layerRefs;
@property (nonatomic, strong) NSData *key;
@property (nonatomic, strong) NSData *csi;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, assign) uint16_t layout;
@property (nonatomic, assign) uint16_t appearanceID;
// One-based position in the owning index. Zero uses the uncached path.
@property (nonatomic, assign) uint32_t ordinal;
@property (nonatomic, assign) uint32_t width;
@property (nonatomic, assign) uint32_t height;
@end
@implementation IOS18CSIRendition
@end

@interface IOS18CSILayerRef : NSObject
@property (nonatomic, assign) uint32_t flags;
@property (nonatomic, assign) CGRect frame;
@property (nonatomic, assign) int32_t blendMode;
@property (nonatomic, assign) float opacity;
@property (nonatomic, strong) NSData *keyList;
@property (nonatomic, assign) float blur;
@property (nonatomic, copy)   NSString *fillName;
@end
@implementation IOS18CSILayerRef
@end

@interface IOS18CSIIndex : NSObject
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *appearances;
@property (nonatomic, strong) NSArray<IOS18CSIRendition *> *renditions;
@property (nonatomic, strong) NSDictionary<NSString *, NSArray<IOS18CSIRendition *> *> *byName;
@property (nonatomic, strong) NSDictionary<NSNumber *, NSArray<IOS18CSIRendition *> *> *byIdentifier;
@property (nonatomic, strong) NSSet<NSNumber *> *presentAppearanceIDs;
// The index owns plans. A node never retains its descendants, even for cyclic
// or self-referential input. No image, catalog or drawing context is cached.
@property (nonatomic, strong) NSCache<NSNumber *, id> *plans;
@end
@implementation IOS18CSIIndex
@end

static NSCache<NSNumber *, id> *AGCreateCSIPlanCache(void) {
    NSCache *cache = [NSCache new];
    cache.countLimit = 64;
    cache.totalCostLimit = 1024; // units of one child pointer or 16 per gradient
    return cache;
}

// Stack/group nodes and gradient nodes have disjoint layouts. An appearance
// is the effective ID after fallback, independent of scale and canvas size.
static inline NSNumber *AGCSIPlanKey(IOS18CSIRendition *node, uint16_t appID) {
    return node.ordinal ? @(((uint64_t)node.ordinal << 16) | appID) : nil;
}

typedef struct {
    size_t width;
    size_t height;
    CGAffineTransform ctm;
    CGRect canvasRect;
    BOOL isTintable;
} IOS18StackCanvas;

// ----------------------------------------------------------------------------
// Little-endian safe unaligned readers
// ----------------------------------------------------------------------------
static inline uint16_t IOS18ReadU16(const uint8_t *p) {
    uint16_t v = 0; memcpy(&v, p, 2); return v;
}
static inline uint32_t IOS18ReadU32(const uint8_t *p) {
    uint32_t v = 0; memcpy(&v, p, 4); return v;
}
static inline int32_t IOS18ReadI32(const uint8_t *p) {
    int32_t v = 0; memcpy(&v, p, 4); return v;
}
static inline float IOS18ReadF32(const uint8_t *p) {
    float v = 0; memcpy(&v, p, 4); return v;
}
static inline double IOS18ReadF64(const uint8_t *p) {
    double v = 0; memcpy(&v, p, 8); return v;
}

// ----------------------------------------------------------------------------
// Build & cache CSI rendition index directly from CUICatalog -> _themeStore -> themeStore
// ----------------------------------------------------------------------------
static char kIOS18CSIIndexAssocKey, kIOS18HasStackCacheAssocKey, kAGCatalogGeneration;
static _Atomic(uint64_t) sAGCatalogGeneration;

static void AGInvalidateCatalogs(void) {
    atomic_fetch_add_explicit(&sAGCatalogGeneration, 1, memory_order_relaxed);
}

// Called under the existing catalog monitor. Avoid a global list of live
// catalogs. In-flight draws retain their snapshot until they finish.
static void AGRefreshCatalogIfNeeded(id catalog) {
    uint64_t generation = atomic_load_explicit(&sAGCatalogGeneration, memory_order_relaxed);
    if (!generation) return;
    NSNumber *previous = objc_getAssociatedObject(catalog, &kAGCatalogGeneration);
    if (previous.unsignedLongLongValue == generation) return;
    objc_setAssociatedObject(catalog, &kIOS18CSIIndexAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(catalog, &kAGCatalogGeneration, @(generation), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Probe-only catalogs never allocate an NSCache. All renderers obtain their
// fully initialized snapshot under this same monitor before reading plans.
static IOS18CSIIndex *AGIndexForCatalog(id catalog, BOOL forDrawing) {
    if (!catalog) return nil;
    @synchronized(catalog) {
        AGRefreshCatalogIfNeeded(catalog);
        IOS18CSIIndex *cached = objc_getAssociatedObject(catalog, &kIOS18CSIIndexAssocKey);
        if (cached) {
            if (forDrawing && !cached.plans) cached.plans = AGCreateCSIPlanCache();
            return cached;
        }

        IOS18CSIIndex *idx = [[IOS18CSIIndex alloc] init];
        id structuredStore = nil;
        id storage = nil;
        @try {
            SEL selThemeStore = NSSelectorFromString(@"_themeStore");
            if ([catalog respondsToSelector:selThemeStore]) {
                structuredStore = ((id (*)(id, SEL))objc_msgSend)(catalog, selThemeStore);
            }
            SEL selStorage = NSSelectorFromString(@"themeStore");
            if (structuredStore && [structuredStore respondsToSelector:selStorage]) {
                storage = ((id (*)(id, SEL))objc_msgSend)(structuredStore, selStorage);
            }
        } @catch (__unused NSException *e) {
            storage = nil;
        }

        if (storage) {
            NSUInteger tokenCount = 0;
            @try {
                SEL selKeyFmt = NSSelectorFromString(@"keyFormat");
                if ([storage respondsToSelector:selKeyFmt]) {
                    const uint32_t *kf = ((const uint32_t *(*)(id, SEL))objc_msgSend)(storage, selKeyFmt);
                    if (kf) {
                        uint32_t n = kf[2];
                        if (n <= 64) tokenCount = n;
                    }
                }
            } @catch (__unused NSException *e) {}

            @try {
                SEL selApp = NSSelectorFromString(@"appearances");
                if ([storage respondsToSelector:selApp]) {
                    id apps = ((id (*)(id, SEL))objc_msgSend)(storage, selApp);
                    if ([apps isKindOfClass:[NSDictionary class]]) {
                        idx.appearances = (NSDictionary *)apps;
                    }
                }
            } @catch (__unused NSException *e) {}

            NSMutableArray<IOS18CSIRendition *> *rends = [NSMutableArray array];
            NSMutableDictionary<NSString *, NSMutableArray<IOS18CSIRendition *> *> *byName = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSNumber *, NSMutableArray<IOS18CSIRendition *> *> *byIdent = [NSMutableDictionary dictionary];
            NSMutableSet<NSNumber *> *presentApps = [NSMutableSet set];
            @try {
                SEL selEnum = NSSelectorFromString(@"enumerateKeysAndObjectsUsingBlock:");
                if ([storage respondsToSelector:selEnum]) {
                    void (^enumBlock)(const void *, id) = ^(const void *keyList, id obj) {
                        if (!keyList || ![obj isKindOfClass:[NSData class]]) return;
                        NSData *csi = (NSData *)obj;
                        if (csi.length < 0xb8) return;
                        const uint8_t *bytes = (const uint8_t *)csi.bytes;
                        if (IOS18ReadU32(bytes) != 0x43545349u) return; // 'ISTC'

                        size_t maxPairs = tokenCount + 4;
                        size_t n = 0;
                        uint16_t appID = 0;
                        uint16_t ident = 0;
                        const uint8_t *kb = (const uint8_t *)keyList;
                        while (n < maxPairs) {
                            uint16_t attr = IOS18ReadU16(kb + n * 4);
                            if (attr == 0) break;
                            if (attr == 7) appID = IOS18ReadU16(kb + n * 4 + 2);       // kThemeAppearance
                            else if (attr == 17) ident = IOS18ReadU16(kb + n * 4 + 2); // kThemeIdentifier
                            n++;
                        }
                        IOS18CSIRendition *r = [[IOS18CSIRendition alloc] init];
                        r.key = [NSData dataWithBytes:keyList length:n * 4];
                        r.layout = IOS18ReadU16(bytes + 0x24);
                        r.appearanceID = appID;
                        if (r.layout == 0x3fb || r.layout == 0x3fc || r.layout == 0x3fd) {
                            NSUInteger position = rends.count;
                            if (position < UINT32_MAX) r.ordinal = (uint32_t)position + 1;
                        }
                        r.width = IOS18ReadU32(bytes + 0x0c);
                        r.height = IOS18ReadU32(bytes + 0x10);
                        // Bitmaps are fetched from the theme store by key at draw time.
                        // Retain only data read directly by the stack, SVG and fill parsers.
                        // A named color can also have a nonstandard layout (RLOC payload).
                        size_t payload = (size_t)0xb8 + IOS18ReadU32(bytes + 0xa8);
                        if (r.layout == 0x3fb || r.layout == 0x3fc || r.layout == 0x3fd ||
                            r.layout == 0x3f1 || r.layout == 0x3f9 || r.layout == 9 ||
                            (payload + 4 <= csi.length && IOS18ReadU32(bytes + payload) == 0x434f4c52u)) {
                            r.csi = csi;
                        }
                        size_t nlen = strnlen((const char *)(bytes + 0x28), 0x80);
                        NSString *nm = [[NSString alloc] initWithBytes:(bytes + 0x28)
                                                                length:nlen
                                                              encoding:NSUTF8StringEncoding];
                        r.name = nm ?: @"";
                        [rends addObject:r];
                        if (appID != 0) [presentApps addObject:@(appID)];
                        if (r.name.length > 0) {
                            NSMutableArray *bucket = byName[r.name];
                            if (!bucket) {
                                bucket = [NSMutableArray arrayWithCapacity:2];
                                byName[r.name] = bucket;
                            }
                            [bucket addObject:r];
                        }
                        if (ident != 0) {
                            NSNumber *idKey = @(ident);
                            NSMutableArray *ibucket = byIdent[idKey];
                            if (!ibucket) {
                                ibucket = [NSMutableArray arrayWithCapacity:2];
                                byIdent[idKey] = ibucket;
                            }
                            [ibucket addObject:r];
                        }
                    };
                    ((void (*)(id, SEL, id))objc_msgSend)(storage, selEnum, enumBlock);
                }
            } @catch (__unused NSException *e) {}
            if (forDrawing) idx.plans = AGCreateCSIPlanCache();
            idx.renditions = rends;
            idx.byName = byName;
            idx.byIdentifier = byIdent;
            idx.presentAppearanceIDs = presentApps;
        }

        objc_setAssociatedObject(catalog, &kIOS18CSIIndexAssocKey, idx, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return idx;
    }
}

static IOS18CSIIndex *IOS18CSIIndexForCatalog(id catalog) {
    return AGIndexForCatalog(catalog, NO);
}

static uint16_t IOS18AppearanceIDForMode(IOS18CSIIndex *idx, NSInteger appearanceMode) {
    NSString *key = @"UIAppearanceLight";
    if (appearanceMode == 1) key = @"UIAppearanceDark";
    else if (appearanceMode == 2) key = @"ISAppearanceTintable";
    NSNumber *num = idx.appearances[key];
    return num ? [num unsignedShortValue] : 0;
}

static IOS18CSIRendition *IOS18FindStackRendition(IOS18CSIIndex *idx,
                                                  NSString *imageName,
                                                  NSInteger appearanceMode,
                                                  BOOL allowDefaultFallback) {
    if (!idx || !imageName.length) return nil;
    NSString *stackName = [imageName hasSuffix:@".iconstack"]
        ? imageName : [imageName stringByAppendingString:@".iconstack"];
    uint16_t wantApp = IOS18AppearanceIDForMode(idx, appearanceMode);

    IOS18CSIRendition *fallback = nil;
    NSArray<IOS18CSIRendition *> *buckets[2] = {
        idx.byName[stackName],
        [stackName isEqualToString:imageName] ? nil : idx.byName[imageName]
    };
    for (int b = 0; b < 2; b++) {
        for (IOS18CSIRendition *r in buckets[b]) {
            if (r.layout != 0x3fb) continue;
            if (r.appearanceID == wantApp) return r;
            if (!fallback || r.appearanceID == 0) fallback = r;
        }
    }
    return allowDefaultFallback ? fallback : nil;
}

// Called under the catalog monitor. Keep raw resource names and appearance
// results in separate bits so a real name ending in "#app1" cannot collide.
static BOOL AGProbeStackLocked(id catalog, NSString *imageName) {
    IOS18CSIIndex *existing = objc_getAssociatedObject(catalog, &kIOS18CSIIndexAssocKey);
    if (existing) return IOS18FindStackRendition(existing, imageName, 0, YES) != nil;

    // Fast O(1) CoreUI/IconServices pre-check BEFORE enumerating all CSI renditions in Assets.car!
    NSString *baseName = [imageName hasSuffix:@".iconstack"]
        ? [imageName substringToIndex:imageName.length - 10] : imageName;
    BOOL fastChecked = NO;
    BOOL fastFound = NO;
    @try {
        SEL selPoss = NSSelectorFromString(@"_IS_possibleIconStackExistsWithName:platform:");
        if ([catalog respondsToSelector:selPoss]) {
            fastChecked = YES;
            fastFound = ((BOOL (*)(id, SEL, id, NSUInteger))objc_msgSend)(catalog, selPoss, baseName, 4);
        } else {
            SEL selLS = NSSelectorFromString(
                @"iconLayerStackWithName:scaleFactor:deviceIdiom:deviceSubtype:displayGamut:appearanceName:locale:");
            if ([catalog respondsToSelector:selLS]) {
                fastChecked = YES;
                id obj = ((id (*)(id, SEL, id, double, NSInteger, NSUInteger, NSInteger, id, id))objc_msgSend)(
                    catalog, selLS, baseName, 0.0, 1, 0, 1, nil, nil);
                if (!obj) {
                    obj = ((id (*)(id, SEL, id, double, NSInteger, NSUInteger, NSInteger, id, id))objc_msgSend)(
                        catalog, selLS, baseName, 0.0, 0, 0, 1, nil, nil);
                }
                fastFound = (obj != nil);
            }
        }
    } @catch (__unused NSException *e) {
        fastChecked = NO;
    }

    if (fastChecked && !fastFound) return NO;
    return IOS18FindStackRendition(IOS18CSIIndexForCatalog(catalog), imageName, 0, YES) != nil;
}

static BOOL AGCatalogQuery(id catalog, NSString *imageName, NSInteger mode) {
    if (!catalog || !imageName.length) return NO;
    @synchronized(catalog) {
        AGRefreshCatalogIfNeeded(catalog);
        NSMutableDictionary<NSString *, NSNumber *> *cache =
            objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey);
        if (!cache) {
            cache = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey, cache, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // nil means unprobed, zero means no stack. Bit 0 means present.
        // The next three pairs encode known and present for light/dark/tint.
        NSNumber *entry = cache[imageName];
        unsigned bits = entry.unsignedIntValue;
        if (!entry) {
            if (cache.count >= 256) [cache removeAllObjects];
            bits = AGProbeStackLocked(catalog, imageName) ? 1u : 0u;
            cache[imageName] = @(bits);
        }
        if (!bits || mode < 0) return bits != 0;
        if (mode > 2) mode = 0; // same default as IOS18AppearanceIDForMode
        unsigned known = 2u << (2 * mode);
        unsigned present = known << 1;
        if (bits & known) return (bits & present) != 0;
        IOS18CSIIndex *idx = IOS18CSIIndexForCatalog(catalog);
        BOOL has = IOS18FindStackRendition(idx, imageName, mode, NO) != nil;
        if (!has) {
            // The base probe already proved the shared root is present.
            uint16_t app = IOS18AppearanceIDForMode(idx, mode);
            has = app && [idx.presentAppearanceIDs containsObject:@(app)];
        }
        cache[imageName] = @(bits | known | (has ? present : 0));
        return has;
    }
}

static __attribute__((unused)) BOOL IOS18CatalogHasIconStack(id catalog, NSString *imageName) {
    return AGCatalogQuery(catalog, imageName, -1);
}

static __attribute__((unused)) BOOL IOS18CatalogHasAppearanceStack(id catalog, NSString *imageName, NSInteger appearanceMode) {
    return AGCatalogQuery(catalog, imageName, appearanceMode < 0 ? 0 : appearanceMode);
}

// ----------------------------------------------------------------------------
// Parse CSI TLV info blocks (0x3f4 layer refs + 0x3fc fillName; 0x3fd glass IGNORED)
// ----------------------------------------------------------------------------
static NSArray<IOS18CSILayerRef *> *IOS18ParseLayerRefs(NSData *csi) {
    NSMutableArray<IOS18CSILayerRef *> *refs = [NSMutableArray array];
    if (!csi || csi.length < 0xc0) return refs;
    const uint8_t *base = (const uint8_t *)csi.bytes;
    uint32_t infoLen = IOS18ReadU32(base + 0xa8);
    if (infoLen < 8 || (size_t)0xb8 + infoLen > csi.length) return refs;

    const uint8_t *cur = base + 0xb8;
    const uint8_t *end = cur + infoLen;

    while (cur + 8 <= end) {
        uint32_t tag = IOS18ReadU32(cur);
        uint32_t len = IOS18ReadU32(cur + 4);
        const uint8_t *payload = cur + 8;
        if (payload + len > end) break;
        const uint8_t *pend = payload + len;

        if (tag == 0x3f4 && len >= 0x28) {
            uint32_t count = IOS18ReadU32(payload);
            const uint8_t *entry = payload + 8;
            for (uint32_t i = 0; i < count && entry + 0x20 <= pend; i++) {
                uint32_t flags = IOS18ReadU32(entry);
                int32_t x = IOS18ReadI32(entry + 4);
                int32_t y = IOS18ReadI32(entry + 8);
                uint32_t w = IOS18ReadU32(entry + 12);
                uint32_t h = IOS18ReadU32(entry + 16);
                int32_t blend = IOS18ReadI32(entry + 20);
                float opacity = IOS18ReadF32(entry + 24);
                uint32_t klen = IOS18ReadU32(entry + 28);
                const uint8_t *kptr = entry + 0x20;
                if (kptr + klen > pend) break;

                IOS18CSILayerRef *lr = [[IOS18CSILayerRef alloc] init];
                lr.flags = flags;
                lr.frame = CGRectMake((CGFloat)x, (CGFloat)y, (CGFloat)w, (CGFloat)h);
                lr.blendMode = blend;
                lr.opacity = isfinite(opacity) ? opacity : 1.0f;
                lr.keyList = [NSData dataWithBytes:kptr length:klen];
                [refs addObject:lr];
                entry = kptr + klen;
            }
        } else if (tag == 0x3fc && len >= 0x14) {
            uint32_t count = IOS18ReadU32(payload);
            const uint8_t *entry = payload + 8;
            for (uint32_t i = 0; i < count && entry + 0x0c <= pend; i++) {
                // flags = IOS18ReadU32(entry): bit 0 is lighting -> INTENTIONALLY IGNORED!
                float blur = IOS18ReadF32(entry + 4);
                uint32_t slen = IOS18ReadU32(entry + 8);
                const uint8_t *sptr = entry + 0x0c;
                if (sptr + slen > pend) break;
                if (i < refs.count) {
                    IOS18CSILayerRef *lr = refs[i];
                    lr.blur = isfinite(blur) ? blur : 0.0f;
                    if (slen > 0) {
                        size_t actual = strnlen((const char *)sptr, slen);
                        if (actual > 0) {
                            lr.fillName = [[NSString alloc] initWithBytes:sptr
                                                                   length:actual
                                                                 encoding:NSUTF8StringEncoding];
                        }
                    }
                }
                entry = sptr + slen;
            }
        }
        // Tag 0x3fd (Liquid Glass specular / translucency / shadowStyle / shadowOpacity) is INTENTIONALLY SKIPPED!
        cur = payload + len;
    }
    return refs;
}

static IOS18CSIRendition *IOS18ResolveLayerRef(IOS18CSIIndex *idx, NSData *keyList, uint16_t appID) {
    if (!idx || !keyList) return nil;
    const uint8_t *kb = (const uint8_t *)keyList.bytes;
    size_t nPairs = keyList.length / 4;

    uint16_t targetIdent = 0;
    for (size_t i = 0; i < nPairs; i++) {
        uint16_t attr = IOS18ReadU16(kb + i * 4);
        if (attr == 0) break;
        if (attr == 17) { targetIdent = IOS18ReadU16(kb + i * 4 + 2); break; }
    }
    NSArray<IOS18CSIRendition *> *candidates = (targetIdent != 0)
        ? idx.byIdentifier[@(targetIdent)] : idx.renditions;

    IOS18CSIRendition *fallbackZero = nil;
    IOS18CSIRendition *fallbackAny = nil;
    for (IOS18CSIRendition *r in candidates) {
        NSData *key = r.key;
        if (!AGMatchesLayer(key.bytes, key.length, kb, nPairs)) continue;
        if (r.appearanceID == appID) return r;
        if (r.appearanceID == 0 && !fallbackZero) fallbackZero = r;
        if (!fallbackAny) fallbackAny = r;
    }
    return fallbackZero ?: fallbackAny;
}

static IOS18CSIRendition *IOS18FindByName(IOS18CSIIndex *idx, NSString *name, uint16_t appID) {
    if (!idx || !name.length) return nil;
    IOS18CSIRendition *fallbackZero = nil;
    IOS18CSIRendition *fallbackAny = nil;
    for (IOS18CSIRendition *r in idx.byName[name]) {
        if (r.appearanceID == appID) return r;
        if (r.appearanceID == 0 && !fallbackZero) fallbackZero = r;
        if (!fallbackAny) fallbackAny = r;
    }
    return fallbackZero ?: fallbackAny;
}

// ----------------------------------------------------------------------------
// CSI Color (0x3f1 RLOC) & Gradient (0x3fd ARGG / ARGA / ARGN)
// ----------------------------------------------------------------------------
static CGColorRef IOS18CreateCSIColor(IOS18CSIRendition *rend) CF_RETURNS_RETAINED {
    if (!rend || !rend.csi || rend.csi.length < 0xc8) return NULL;
    const uint8_t *base = (const uint8_t *)rend.csi.bytes;
    uint32_t infoLen = IOS18ReadU32(base + 0xa8);
    uint32_t payLen  = IOS18ReadU32(base + 0xb4);
    size_t payOff = (size_t)0xb8 + infoLen;
    if (payOff + payLen > rend.csi.length || payLen < 0x10) return NULL;
    const uint8_t *p = base + payOff;
    if (IOS18ReadU32(p) != 0x434f4c52u) return NULL; // 'RLOC'

    uint32_t csID = IOS18ReadU32(p + 8);
    uint32_t nComp = IOS18ReadU32(p + 12);
    if (nComp < 1 || nComp > 5 || (size_t)16 + (size_t)nComp * 8 > payLen) return NULL;

    CGFloat comps[4] = {0, 0, 0, 1};
    if (nComp <= 2) {
        CGFloat g = (CGFloat)IOS18ReadF64(p + 16);
        CGFloat a = (nComp == 2) ? (CGFloat)IOS18ReadF64(p + 24) : 1.0;
        comps[0] = g; comps[1] = g; comps[2] = g; comps[3] = a;
        return CGColorCreate(IOS18ExtSRGBSpace(), comps);
    }

    comps[0] = (CGFloat)IOS18ReadF64(p + 16);
    comps[1] = (CGFloat)IOS18ReadF64(p + 24);
    comps[2] = (CGFloat)IOS18ReadF64(p + 32);
    comps[3] = (nComp >= 4) ? (CGFloat)IOS18ReadF64(p + 40) : 1.0;

    CFStringRef csName = kCGColorSpaceSRGB;
    if (csID == 3) csName = kCGColorSpaceDisplayP3;
    else if (csID == 4) csName = kCGColorSpaceExtendedSRGB;
    else if (csID == 5) csName = kCGColorSpaceExtendedLinearSRGB;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(csName);
    if (!cs) cs = CGColorSpaceRetain(IOS18SRGBSpace());
    CGColorRef col = CGColorCreate(cs, comps);
    CGColorSpaceRelease(cs);
    return col;
}

// Retain only the immutable, size-independent result of color matching and
// gradient construction. A fill may be used as both a background and a mask.
@interface AGCSIGradient : NSObject {
@public
    CGGradientRef gradient;
    CGPoint start, end;
}
@end
@implementation AGCSIGradient
- (void)dealloc { if (gradient) CGGradientRelease(gradient); }
@end

static AGCSIGradient *AGBuildCSIGradient(IOS18CSIIndex *idx, IOS18CSIRendition *rend, uint16_t appID) {
    // Parse gradient rendition (ARGG / ARGA / ARGN)
    NSData *csi = rend.csi;
    if (!csi || csi.length < 0xc4) return nil;
    const uint8_t *base = (const uint8_t *)csi.bytes;
    uint32_t infoLen = IOS18ReadU32(base + 0xa8);
    uint32_t payLen  = IOS18ReadU32(base + 0xb4);
    size_t payOff = (size_t)0xb8 + infoLen;
    if (payOff + payLen > csi.length || payLen < 0x0c) return nil;

    const uint8_t *p = base + payOff;
    const uint8_t *pend = p + payLen;
    uint32_t magic = IOS18ReadU32(p);
    uint32_t stopCount = IOS18ReadU32(p + 4);
    uint32_t gradType  = IOS18ReadU32(p + 8);

    CGPoint startPt = CGPointZero;
    CGPoint endPt   = CGPointZero;
    size_t hdrSize = 0;

    if (magic == 0x47475241u) { // 'ARGG'
        if (payLen < 0x20) return nil;
        startPt = CGPointMake((CGFloat)IOS18ReadF32(p + 0x10), (CGFloat)IOS18ReadF32(p + 0x14));
        endPt   = CGPointMake((CGFloat)IOS18ReadF32(p + 0x18), (CGFloat)IOS18ReadF32(p + 0x1c));
        hdrSize = 0x20;
    } else if (magic == 0x41475241u) { // 'ARGA'
        hdrSize = 0x14;
    } else if (magic == 0x4e475241u) { // 'ARGN'
        hdrSize = 0x10;
    } else {
        return nil;
    }

    NSMutableArray *colors = [NSMutableArray array];
    NSMutableArray<NSNumber *> *stops = [NSMutableArray array];
    const uint8_t *sp = p + hdrSize;
    for (uint32_t i = 0; i < stopCount && sp + 8 <= pend; i++) {
        float loc = IOS18ReadF32(sp);
        uint32_t slen = IOS18ReadU32(sp + 4);
        const uint8_t *sbytes = sp + 8;
        if (sbytes + slen > pend) break;
        size_t actual = strnlen((const char *)sbytes, slen);
        NSString *cname = [[NSString alloc] initWithBytes:sbytes length:actual encoding:NSUTF8StringEncoding];
        IOS18CSIRendition *crend = IOS18FindByName(idx, cname, appID);
        CGColorRef c = crend ? IOS18CreateCSIColor(crend) : NULL;
        if (!c) return nil;
        [colors addObject:(__bridge id)c];
        CGColorRelease(c);
        [stops addObject:@((double)loc)];
        sp = sbytes + slen;
    }
    if (colors.count == 0) return nil;

    NSMutableArray *drawColors = [NSMutableArray array];
    CGFloat locs[16] = {0};

    if (gradType == 0 || colors.count == 1) {
        // Automatic 2-stop vertical gradient matching Apple's CoreUI Icon Composer derivation
        CGColorRef baseCol = (__bridge CGColorRef)colors[0];
        CGColorRef matched = CGColorCreateCopyByMatchingToColorSpace(
            IOS18ExtSRGBSpace(), kCGRenderingIntentDefault, baseCol, NULL);
        CGColorRef src = matched ? matched : baseCol;
        const CGFloat *c = CGColorGetComponents(src);
        size_t nc = CGColorGetNumberOfComponents(src);
        double r = (nc >= 1) ? c[0] : 0.0;
        double g = (nc >= 4) ? c[1] : r;
        double b = (nc >= 4) ? c[2] : r;
        double a = (nc >= 4) ? c[3] : ((nc >= 2) ? c[1] : 1.0);
        if (matched) CGColorRelease(matched);

        double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        double delta = 0.20;
        double stopDerived = 0.0;
        double stopBase = 0.7;
        if (lum <= 0.25) {
            delta = 0.20; stopDerived = 0.0; stopBase = 0.7;
        } else if (lum <= 0.50) {
            delta = 0.25; stopDerived = 0.0; stopBase = 0.7;
        } else if (lum <= 0.75) {
            delta = 0.30; stopDerived = 0.0; stopBase = 0.7;
        } else {
            delta = -0.10; stopDerived = 1.0; stopBase = 0.3;
        }

        double sr = r + (-0.20) * (lum - r);
        double sg = g + (-0.20) * (lum - g);
        double sb = b + (-0.20) * (lum - b);
        double dr = (delta < 0.0) ? (sr + delta * sr) : (sr + delta * (1.0 - sr));
        double dg = (delta < 0.0) ? (sg + delta * sg) : (sg + delta * (1.0 - sg));
        double db = (delta < 0.0) ? (sb + delta * sb) : (sb + delta * (1.0 - sb));

        CGFloat dcomps[4] = {(CGFloat)dr, (CGFloat)dg, (CGFloat)db, (CGFloat)a};
        CGColorRef derivedCol = CGColorCreate(IOS18ExtSRGBSpace(), dcomps);
        if (!derivedCol) return nil;

        if (stopDerived < stopBase) {
            locs[0] = (CGFloat)stopDerived;
            locs[1] = (CGFloat)stopBase;
            [drawColors addObject:(__bridge id)derivedCol];
            [drawColors addObject:(__bridge id)baseCol];
        } else {
            locs[0] = (CGFloat)stopBase;
            locs[1] = (CGFloat)stopDerived;
            [drawColors addObject:(__bridge id)baseCol];
            [drawColors addObject:(__bridge id)derivedCol];
        }
        CGColorRelease(derivedCol);
    } else {
        NSUInteger n = MIN(colors.count, (NSUInteger)16);
        for (NSUInteger i = 0; i < n; i++) {
            [drawColors addObject:colors[i]];
            locs[i] = (i < stops.count) ? (CGFloat)[stops[i] doubleValue] : (CGFloat)i / (CGFloat)MAX((NSUInteger)1, n - 1);
        }
    }

    if (startPt.x == endPt.x && startPt.y == endPt.y) {
        startPt = CGPointMake(0.0, 0.0);
        endPt   = CGPointMake(0.0, 1.0);
    }
    CGGradientRef grad = CGGradientCreateWithColors(IOS18ExtSRGBSpace(), (__bridge CFArrayRef)drawColors, locs);
    if (!grad) return nil;

    AGCSIGradient *plan = [AGCSIGradient new];
    plan->gradient = grad;
    plan->start = startPt;
    plan->end = endPt;
    return plan;
}

static AGCSIGradient *AGGradientForRendition(IOS18CSIIndex *idx, IOS18CSIRendition *rend, uint16_t appID) {
    NSCache *cache = idx.plans;
    NSNumber *key = cache ? AGCSIPlanKey(rend, appID) : nil;
    AGCSIGradient *plan = key ? [cache objectForKey:key] : nil;
    if (!plan) {
        plan = AGBuildCSIGradient(idx, rend, appID);
        if (plan && key) [cache setObject:plan forKey:key cost:16];
    }
    return plan;
}

static BOOL IOS18DrawCSIFill(CGContextRef ctx,
                             IOS18CSIIndex *idx,
                             NSString *fillName,
                             uint16_t appID,
                             CGRect rect,
                             BOOL isBackground) {
    if (!ctx || !idx || !fillName.length || CGRectIsEmpty(rect)) return NO;
    IOS18CSIRendition *rend = IOS18FindByName(idx, fillName, appID);
    if (!rend) return NO;

    if (rend.layout != 0x3fd) {
        CGColorRef col = IOS18CreateCSIColor(rend);
        if (!col) return NO;
        CGContextSetFillColorWithColor(ctx, col);
        CGContextFillRect(ctx, rect);
        CGColorRelease(col);
        return YES;
    }

    __attribute__((objc_precise_lifetime)) AGCSIGradient *plan = AGGradientForRendition(idx, rend, appID);
    if (!plan) return NO;
    CGPoint startPt = plan->start, endPt = plan->end;
    if (isBackground) {
        if (startPt.y > endPt.y) {
            startPt = CGPointMake(0.0, 0.90);
            endPt   = CGPointMake(0.0, 0.10);
        } else {
            startPt = CGPointMake(0.0, 0.10);
            endPt   = CGPointMake(0.0, 0.90);
        }
    }

    CGPoint p0 = CGPointMake(CGRectGetMinX(rect) + startPt.x * CGRectGetWidth(rect),
                             CGRectGetMinY(rect) + startPt.y * CGRectGetHeight(rect));
    CGPoint p1 = CGPointMake(CGRectGetMinX(rect) + endPt.x   * CGRectGetWidth(rect),
                             CGRectGetMinY(rect) + endPt.y   * CGRectGetHeight(rect));
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, rect);
    CGContextDrawLinearGradient(ctx, plan->gradient, p0, p1,
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(ctx);
    return YES;
}

// ----------------------------------------------------------------------------
// Raw SVG (DWAR raw / LZFSE 0x801) & Bitmap rendition drawing
// ----------------------------------------------------------------------------
static NSData *IOS18ExtractRawData(IOS18CSIRendition *rend) {
    if (!rend || !rend.csi || rend.csi.length < 0xb8) return nil;
    const uint8_t *base = (const uint8_t *)rend.csi.bytes;
    uint32_t infoLen = IOS18ReadU32(base + 0xa8);
    uint32_t payLen  = IOS18ReadU32(base + 0xb4);
    size_t payOff = (size_t)0xb8 + infoLen;
    if (payOff + payLen > rend.csi.length) return nil;
    const uint8_t *p = base + payOff;

    if (payLen >= 0x0c && IOS18ReadU32(p) == 0x52415744u) { // 'DWAR'
        uint32_t rawLen = IOS18ReadU32(p + 8);
        uint32_t avail = payLen - 0x0c;
        if (rawLen > avail) rawLen = avail;
        uint8_t flags = p[4];
        if ((flags & 1) == 0) {
            return [NSData dataWithBytes:(p + 0x0c) length:rawLen];
        }
        // LZFSE compressed (algorithm 0x801)
        if (rawLen > (8u * 1024u * 1024u)) return nil;
        IOS18LoadFlatStackRuntime();
        if (!sIOS18CompDecode) return nil;
        size_t cap = MAX((size_t)rawLen * 8, (size_t)65536);
        const size_t maxCap = 16u * 1024u * 1024u;
        while (cap <= maxCap) {
            NSMutableData *out = [NSMutableData dataWithLength:cap];
            size_t decoded = sIOS18CompDecode((uint8_t *)out.mutableBytes, cap,
                                              p + 0x0c, rawLen, NULL, 0x801);
            if (decoded == 0) return nil;
            if (decoded < cap) {
                [out setLength:decoded];
                return out;
            }
            cap *= 4;
        }
        return nil;
    }
    return [NSData dataWithBytes:p length:payLen];
}

static BOOL IOS18DrawCSIContents(CGContextRef ctx,
                                 id catalog,
                                 IOS18CSIRendition *rend,
                                 CGRect frame) {
    if (!ctx || !rend || CGRectIsEmpty(frame)) return NO;

    if (rend.layout == 0x3f9 || rend.layout == 9) {
        NSData *svgData = IOS18ExtractRawData(rend);
        if (!svgData || svgData.length == 0) return NO;
        IOS18LoadFlatStackRuntime();
        if (!sIOS18SVGCreate || !sIOS18SVGSize || !sIOS18SVGDraw || !sIOS18SVGRelease) return NO;

        IOS18SVGDocRef doc = sIOS18SVGCreate((__bridge CFDataRef)svgData, NULL);
        if (!doc) return NO;
        CGSize sz = sIOS18SVGSize(doc);
        BOOL ok = (sz.width > 0.0 && sz.height > 0.0);
        if (ok) {
            CGContextSaveGState(ctx);
            CGContextTranslateCTM(ctx, CGRectGetMinX(frame), CGRectGetMaxY(frame));
            CGContextScaleCTM(ctx, frame.size.width / sz.width, -(frame.size.height / sz.height));
            sIOS18SVGDraw(ctx, doc);
            CGContextRestoreGState(ctx);
        }
        sIOS18SVGRelease(doc);
        return ok;
    }

    // Bitmap rendition via [[catalog _themeStore] renditionWithKey:] -> unslicedImage
    CGImageRef cgImg = NULL;
    @try {
        // keyFormat admits at most 64 tokens plus four extra pairs.
        uint32_t words[64 + 4 + 2];
        NSData *key = rend.key;
        NSMutableData *overflow = nil;
        if (!AGPadKey((uint8_t *)words, sizeof words, key.bytes, key.length)) {
            overflow = [key mutableCopy];
            [overflow increaseLengthBy:8];
        }
        SEL selThemeStore = NSSelectorFromString(@"_themeStore");
        SEL selRendWithKey = NSSelectorFromString(@"renditionWithKey:");
        SEL selUnsliced = NSSelectorFromString(@"unslicedImage");
        id store = [catalog respondsToSelector:selThemeStore]
            ? ((id (*)(id, SEL))objc_msgSend)(catalog, selThemeStore) : nil;
        id themeRend = (store && [store respondsToSelector:selRendWithKey])
            ? ((id (*)(id, SEL, const void *))objc_msgSend)(store, selRendWithKey, overflow ? overflow.bytes : words) : nil;
        if (themeRend && [themeRend respondsToSelector:selUnsliced]) {
            cgImg = ((CGImageRef (*)(id, SEL))objc_msgSend)(themeRend, selUnsliced);
            if (cgImg) CGImageRetain(cgImg);
        }
    } @catch (__unused NSException *e) {
        cgImg = NULL;
    }
    if (!cgImg) return NO;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, CGRectGetMinX(frame), CGRectGetMaxY(frame));
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, frame.size.width, frame.size.height), cgImg);
    CGContextRestoreGState(ctx);
    CGImageRelease(cgImg);
    return YES;
}

static void IOS18ReleaseMaskContext(void *info, const void *data, size_t size) {
    (void)data;
    (void)size;
    CGContextRelease((CGContextRef)info);
}

static BOOL IOS18DrawCSIElement(CGContextRef ctx,
                                const IOS18StackCanvas *canvas,
                                id catalog,
                                IOS18CSIIndex *idx,
                                IOS18CSIRendition *rend,
                                IOS18CSILayerRef *ref,
                                uint16_t appID,
                                CGRect frame) {
    if (!ctx || !canvas || !rend || !ref) return NO;

    float opacity = ref.opacity;
    if (opacity <= 0.0001f) return YES;
    if (opacity > 1.0f) opacity = 1.0f;

    CGBlendMode blend = kCGBlendModeNormal;
    if (ref.blendMode >= kCGBlendModeNormal && ref.blendMode <= kCGBlendModePlusLighter) {
        blend = (CGBlendMode)ref.blendMode;
    }

    CGContextSaveGState(ctx);
    CGContextSetAlpha(ctx, (CGFloat)opacity);
    CGContextSetBlendMode(ctx, blend);

    BOOL ok = NO;
    if (ref.fillName.length > 0) {
        // Render element into alpha-only mask, compute tight content bounds, clip & draw fill
        CGContextRef mctx = CGBitmapContextCreate(
            NULL, canvas->width, canvas->height, 8, canvas->width, NULL,
            (CGBitmapInfo)kCGImageAlphaOnly);
        if (mctx) {
            CGContextSetInterpolationQuality(mctx, kCGInterpolationHigh);
            CGContextConcatCTM(mctx, canvas->ctm);
            if (IOS18DrawCSIContents(mctx, catalog, rend, frame)) {
                const uint8_t *alpha = (const uint8_t *)CGBitmapContextGetData(mctx);
                size_t bpr = CGBitmapContextGetBytesPerRow(mctx);
                size_t w = canvas->width, h = canvas->height;
                IOS18MaskBounds bounds = IOS18FindMaskBounds(alpha, bpr, w, h);
                CGAffineTransform inv = CGAffineTransformInvert(canvas->ctm);
                CGRect fillRect = frame;
                if (bounds.right > bounds.left) {
                    CGRect pxRect = CGRectMake((CGFloat)bounds.left,
                                               (CGFloat)(h - bounds.bottom),
                                               (CGFloat)(bounds.right - bounds.left),
                                               (CGFloat)(bounds.bottom - bounds.top));
                    fillRect = CGRectStandardize(CGRectApplyAffineTransform(pxRect, inv));
                }

                CGColorSpaceRef gray = IOS18DeviceGraySpace();
                // No more writes to mctx. Keep its pixels alive until the last
                // provider reference goes away, including deferred mask draws.
                CGDataProviderRef prov = NULL;
                if (alpha && gray) {
                    CGContextRetain(mctx);
                    prov = CGDataProviderCreateWithData(mctx, alpha, h * bpr, IOS18ReleaseMaskContext);
                    if (!prov) CGContextRelease(mctx);
                }
                CGImageRef maskImg = (prov && gray)
                    ? CGImageCreate(w, h, 8, 8, bpr, gray, (CGBitmapInfo)kCGImageAlphaNone,
                                    prov, NULL, false, kCGRenderingIntentDefault)
                    : NULL;
                if (prov) CGDataProviderRelease(prov);

                if (maskImg) {
                    CGContextBeginTransparencyLayer(ctx, NULL);
                    CGContextConcatCTM(ctx, inv);
                    CGContextClipToMask(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), maskImg);
                    CGContextConcatCTM(ctx, canvas->ctm);
                    ok = IOS18DrawCSIFill(ctx, idx, ref.fillName, appID, fillRect, NO);
                    CGContextEndTransparencyLayer(ctx);
                    CGImageRelease(maskImg);
                }
            }
            CGContextRelease(mctx);
        }
    } else if (rend.layout == 0x3f9 || rend.layout == 9) {
        // Render SVG in sRGB then tag DisplayP3 so wide-gamut Icon Composer vectors match Apple's colors
        CGContextRef sctx = CGBitmapContextCreate(
            NULL, canvas->width, canvas->height, 8, 0, IOS18SRGBSpace(),
            (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
        if (sctx) {
            CGContextConcatCTM(sctx, canvas->ctm);
            if (IOS18DrawCSIContents(sctx, catalog, rend, frame)) {
                CGImageRef sImg = CGBitmapContextCreateImage(sctx);
                if (sImg) {
                    CGImageRef p3Img = CGImageCreateCopyWithColorSpace(sImg, IOS18DisplayP3Space());
                    CGImageRef drawImg = p3Img ? p3Img : sImg;
                    CGContextSaveGState(ctx);
                    CGContextConcatCTM(ctx, CGAffineTransformInvert(canvas->ctm));
                    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)canvas->width, (CGFloat)canvas->height), drawImg);
                    CGContextRestoreGState(ctx);
                    if (p3Img) CGImageRelease(p3Img);
                    CGImageRelease(sImg);
                    ok = YES;
                }
            }
            CGContextRelease(sctx);
        }
    } else {
        ok = IOS18DrawCSIContents(ctx, catalog, rend, frame);
    }

    CGContextRestoreGState(ctx);
    return ok;
}

// NSNull denotes an authored shine layer. A missing child still fails the
// draw so that IconServices can fall back to its original renderer.
static id AGDrawableChild(IOS18CSIIndex *idx, IOS18CSILayerRef *ref, uint16_t appID) {
    IOS18CSIRendition *child = IOS18ResolveLayerRef(idx, ref.keyList, appID);
    if (child.name.length) {
        NSString *lower = [child.name lowercaseString];
        if ([lower hasSuffix:@".shine"] || [lower hasSuffix:@"_shine"] || [lower isEqualToString:@"shine"])
            return NSNull.null;
    }
    return child;
}

// Cache only complete plans for ordinary stacks. nil requests direct lookup.
// An empty result for a nonempty stack signals an unresolved reference. The
// caller discards that entire draw, without repeating the same failed search.
static NSArray *AGResolvedChildren(IOS18CSIIndex *idx, IOS18CSIRendition *node,
                                    NSArray<IOS18CSILayerRef *> *refs, uint16_t appID) {
    NSCache *cache = idx.plans;
    if (!cache || !refs.count || refs.count > 128) return nil;
    NSNumber *key = AGCSIPlanKey(node, appID);
    if (!key) return nil;
    NSArray *hit = [cache objectForKey:key];
    if (hit) return hit;

    NSMutableArray *children = [NSMutableArray arrayWithCapacity:refs.count];
    for (IOS18CSILayerRef *ref in refs) {
        id child = AGDrawableChild(idx, ref, appID);
        if (!child) return @[];
        [children addObject:child];
    }
    [cache setObject:children forKey:key cost:children.count];
    return children;
}

static BOOL IOS18DrawCSINode(CGContextRef ctx,
                             const IOS18StackCanvas *canvas,
                             id catalog,
                             IOS18CSIIndex *idx,
                             IOS18CSIRendition *node,
                             uint16_t appID,
                             unsigned depth) {
    if (!ctx || !canvas || !node || depth > 12) return NO;
    // Layer metadata is immutable and independent of render size and appearance.
    NSArray<IOS18CSILayerRef *> *refs;
    @synchronized(node) {
        if (!node.layerRefs) node.layerRefs = IOS18ParseLayerRefs(node.csi);
        refs = node.layerRefs;
    }
    BOOL allOK = YES;
    NSArray *children = AGResolvedChildren(idx, node, refs, appID);
    if (children && !children.count) return NO;
    NSUInteger position = 0;
    for (IOS18CSILayerRef *ref in refs) {
        id resolved = children ? children[position++] : AGDrawableChild(idx, ref, appID);
        if (!resolved) {
            allOK = NO;
            continue;
        }
        if (resolved == NSNull.null) continue;
        IOS18CSIRendition *child = resolved;

        CGRect frame = (ref.frame.size.width > 0.0 && ref.frame.size.height > 0.0)
            ? ref.frame : canvas->canvasRect;

        if (child.layout == 0x3fc) {
            // Layer group — transparency layer with authored opacity & blend mode, ZERO glass/shadow/specular
            CGContextSaveGState(ctx);
            float op = ref.opacity;
            if (op < 0.0f) op = 0.0f; else if (op > 1.0f) op = 1.0f;
            CGContextSetAlpha(ctx, (CGFloat)op);
            if (ref.blendMode >= kCGBlendModeNormal && ref.blendMode <= kCGBlendModePlusLighter) {
                CGContextSetBlendMode(ctx, (CGBlendMode)ref.blendMode);
            }
            CGContextBeginTransparencyLayer(ctx, NULL);
            if (!IOS18DrawCSINode(ctx, canvas, catalog, idx, child, appID, depth + 1)) {
                allOK = NO;
            }
            CGContextEndTransparencyLayer(ctx);
            CGContextRestoreGState(ctx);
        } else if (child.layout == 0x3fd || child.layout == 0x3f1) {
            // Standalone background gradient or solid color layer
            if (canvas->isTintable) continue;
            CGContextSaveGState(ctx);
            float op = ref.opacity;
            if (op < 0.0f) op = 0.0f; else if (op > 1.0f) op = 1.0f;
            CGContextSetAlpha(ctx, (CGFloat)op);
            if (!IOS18DrawCSIFill(ctx, idx, child.name, appID, canvas->canvasRect, YES)) {
                allOK = NO;
            }
            CGContextRestoreGState(ctx);
        } else {
            if (!IOS18DrawCSIElement(ctx, canvas, catalog, idx, child, ref, appID, frame)) {
                allOK = NO;
            }
        }
    }
    return allOK;
}

// ----------------------------------------------------------------------------
// Public Entry Point: Render flat full-bleed CGImageRef from live CUICatalog
// appearanceMode: 0 = Light, 1 = Dark, 2 = Tintable
// ----------------------------------------------------------------------------
static __attribute__((unused)) CGImageRef IOS18CreateFlatIconFromCatalog(id catalog,
                                                 NSString *imageName,
                                                 NSInteger appearanceMode,
                                                 size_t pixelSize) CF_RETURNS_RETAINED {
    if (!catalog || !imageName.length || pixelSize == 0) return NULL;
    if (pixelSize < 16) pixelSize = 16;
    if (pixelSize > 1024) pixelSize = 1024;

    IOS18CSIIndex *idx = AGIndexForCatalog(catalog, YES);
    if (!idx || idx.renditions.count == 0) return NULL;

    // Look up stack rendition for requested appearance; fall back to default root stack
    // while keeping requested appearance ID so child dark/tintable fills still resolve!
    IOS18CSIRendition *stack = IOS18FindStackRendition(idx, imageName, appearanceMode, YES);
    if (!stack) return NULL;

    uint16_t appID = IOS18AppearanceIDForMode(idx, appearanceMode);
    if (appearanceMode == 2 && IOS18FindStackRendition(idx, imageName, 2, NO) == nil) {
        appID = IOS18AppearanceIDForMode(idx, 0);
    }

    double sw = (stack.width > 0) ? (double)stack.width : 1024.0;
    double sh = (stack.height > 0) ? (double)stack.height : 1024.0;

    IOS18StackCanvas canvas;
    canvas.width = pixelSize;
    canvas.height = pixelSize;
    canvas.canvasRect = CGRectMake(0.0, 0.0, (CGFloat)sw, (CGFloat)sh);
    canvas.isTintable = (appearanceMode == 2);
    canvas.ctm = CGAffineTransformScale(
        CGAffineTransformMakeTranslation(0.0, (CGFloat)pixelSize),
        (CGFloat)((double)pixelSize / sw),
        (CGFloat)(-(double)pixelSize / sh));

    CGContextRef ctx = CGBitmapContextCreate(
        NULL, pixelSize, pixelSize, 8, 0, IOS18DisplayP3Space(),
        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    if (!ctx) return NULL;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextConcatCTM(ctx, canvas.ctm);

    if (canvas.isTintable) {
        CGContextSetGrayFillColor(ctx, 0.0, 1.0);
        CGContextFillRect(ctx, canvas.canvasRect);
    }

    BOOL ok = IOS18DrawCSINode(ctx, &canvas, catalog, idx, stack, appID, 0);

    // Verify at least some visible pixels were drawn
    CGImageRef outImg = NULL;
    uint8_t *data = (uint8_t *)CGBitmapContextGetData(ctx);
    size_t bpr = CGBitmapContextGetBytesPerRow(ctx);
    size_t w = CGBitmapContextGetWidth(ctx);
    size_t h = CGBitmapContextGetHeight(ctx);

    if (ok && data && w > 0 && h > 0) {
        BOOL hasVisible = NO;
        if (canvas.isTintable) {
            // Convert BGRA (32Little + PremultipliedFirst) to luminance grayscale
            for (size_t y = 0; y < h; y++) {
                uint8_t *px = data + y * bpr;
                for (size_t x = 0; x < w; x++, px += 4) {
                    uint8_t b = px[0], g = px[1], r = px[2], a = px[3];
                    if (a > 0) hasVisible = YES;
                    double lum = 0.0722 * (double)b + 0.7152 * (double)g + 0.2126 * (double)r + 0.5;
                    if (lum > 255.0) lum = 255.0;
                    uint8_t yv = (uint8_t)lum;
                    if (yv > a) yv = a;
                    px[0] = yv; px[1] = yv; px[2] = yv;
                }
            }
        } else {
            for (size_t y = 0; y < h && !hasVisible; y++) {
                const uint8_t *px = data + y * bpr;
                for (size_t x = 0; x < w; x++) {
                    if (px[x * 4 + 3] > 0) { hasVisible = YES; break; }
                }
            }
        }
        if (hasVisible) {
            outImg = CGBitmapContextCreateImage(ctx);
        }
    }

    CGContextRelease(ctx);
    return outImg;
}

@protocol IOS18CUICatalogInit <NSObject>
@optional
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
@end

#endif /* FLAT_STACK_H */
