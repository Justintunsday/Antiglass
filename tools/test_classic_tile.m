// macOS host, generated pixels only. No UIKit, jailbreak or external assets.
#import "../tweak/ClassicTile.h"
#include <assert.h>
#include <time.h>

static unsigned loads;
static CGImageRef source;
static CGImageRef fixture(NSString *path, AGIconGeneration *generation) CF_RETURNS_RETAINED {
    assert(generation);
    loads++;
    return [path isEqual:@"missing"] ? NULL : CGImageRetain(source);
}

static NSData *bytes(CGImageRef image) {
    assert(image);
    return CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
}

static void exercise(NSCache *cache, AGIconGeneration *token, NSUInteger budget, NSString *path,
                     size_t w, size_t h, BOOL dark, NSUInteger count) {
    CGImageRef baseline = AGCreateClassicTile(source, w, h, dark);
    NSData *expected = bytes(baseline);
    CGImageRelease(baseline);
    for (NSUInteger i = 0; i < count; i++) {
        @autoreleasepool {
            CGImageRef tile = AGCopyClassicTile(cache, budget, token, path, w, h, dark, fixture);
            assert(tile && CGImageGetWidth(tile) == w && CGImageGetHeight(tile) == h);
            assert([expected isEqual:bytes(tile)]);
            CGImageRelease(tile);
        }
    }
}

// Warm-hit control reproducing the previous two synchronized lookups. No
// private catalog methods, no cache misses and no timing gate on shared CI.
static BOOL oldAppearanceHit(id catalog, NSString *name, NSInteger mode) {
    @synchronized(catalog) {
        AGRefreshCatalogIfNeeded(catalog);
        NSDictionary *cache = objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey);
        if (![cache[name] boolValue]) return NO;
    }
    NSString *key = [NSString stringWithFormat:@"%@#app%ld", name, (long)mode];
    @synchronized(catalog) {
        AGRefreshCatalogIfNeeded(catalog);
        NSDictionary *cache = objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey);
        return [cache[key] boolValue];
    }
}

static void timeAppearanceHits(id catalog) {
    NSObject *old = [NSObject new];
    objc_setAssociatedObject(old, &kIOS18HasStackCacheAssocKey,
        @{@"logo": @YES, @"logo#app1": @YES}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (unsigned run = 0; run < 6; ++run) {
        clock_t start = clock();
        unsigned hits = 0;
        for (unsigned batch = 0; batch < 100; batch++) {
            @autoreleasepool {
                for (unsigned i = 0; i < 1000; i++)
                    hits += run % 2 ? IOS18CatalogHasAppearanceStack(catalog, @"logo", 1)
                                    : oldAppearanceHit(old, @"logo", 1);
            }
        }
        assert(hits == 100000);
        printf("Catalog %s 100000 hits %.3f ms CPU\n", run % 2 ? "packed" : "control",
               (clock() - start) * 1000.0 / CLOCKS_PER_SEC);
    }
}

static void checkCatalog(void) {
    NSObject *catalog = [NSObject new];
    IOS18CSIIndex *first = IOS18CSIIndexForCatalog(catalog);
    assert(first && first == IOS18CSIIndexForCatalog(catalog));
    IOS18CSIRendition *root = [IOS18CSIRendition new];
    root.layout = 0x3fb;
    first.byName = @{@"logo.iconstack": @[root]};
    first.appearances = @{@"UIAppearanceDark": @3, @"ISAppearanceTintable": @5};
    first.presentAppearanceIDs = [NSSet setWithObject:@3];
    // This literal name used to alias the dark answer for "logo".
    assert(!IOS18CatalogHasIconStack(catalog, @"logo#app1"));
    assert(IOS18CatalogHasAppearanceStack(catalog, @"logo", 1));
    assert(IOS18CatalogHasAppearanceStack(catalog, @"logo", 0));
    assert(!IOS18CatalogHasAppearanceStack(catalog, @"logo", 2));
    assert(!IOS18CatalogHasIconStack(catalog, @"logo#app1"));
    timeAppearanceHits(catalog);
    NSDictionary *cache = objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey);
    assert(cache.count == 2);
    for (unsigned i = 0; i < 600; i++)
        assert(!IOS18CatalogHasIconStack(catalog, [NSString stringWithFormat:@"missing%u", i]));
    assert(cache.count <= 256);
    assert(IOS18CatalogHasAppearanceStack(catalog, @"logo", 1));
    assert(!IOS18CatalogHasIconStack(catalog, @"absent"));
    assert(objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey));
    AGInvalidateCatalogs();
    assert(first != IOS18CSIIndexForCatalog(catalog));
    assert(!objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey));
    assert(!IOS18CatalogHasAppearanceStack(catalog, @"logo", 1));
}

int main(void) {
    @autoreleasepool {
        checkCatalog();
        CGContextRef ctx = CGBitmapContextCreate(NULL, 64, 64, 8, 0, IOS18DisplayP3Space(),
            (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
        assert(ctx);
        CGContextSetRGBFillColor(ctx, 0.1, 0.4, 0.8, 0.75);
        CGContextFillRect(ctx, CGRectMake(7, 13, 44, 33));
        source = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        NSCache *cache = [NSCache new];
        NSUInteger budget = 4*1024*1024;
        cache.totalCostLimit = budget;
        cache.countLimit = 64;
        AGIconGeneration *token = [AGIconGeneration new];
        exercise(nil, token, budget, @"a", 180, 180, NO, 100);
        assert(loads == 100);
        loads = 0;
        exercise(cache, token, budget, @"a", 180, 180, NO, 100);
        printf("100 identical tiles, compositions 100 -> %u\n", loads);
        assert(loads == 1);
        exercise(cache, token, budget, @"a", 180, 180, YES, 2);
        exercise(cache, token, budget, @"a", 180, 179, YES, 2);
        exercise(cache, token, budget, @"a", 179, 179, YES, 2);
        exercise(cache, token, budget, @"b", 179, 179, YES, 2);
        exercise(cache, [AGIconGeneration new], budget, @"b", 179, 179, YES, 2);
        assert(loads == 6);
        [cache removeAllObjects];
        exercise(cache, token, budget, @"a", 180, 180, NO, 2);
        assert(loads == 7);
        exercise(cache, token, 1024, @"large", 128, 128, NO, 2);
        assert(loads == 9);
        for (int i = 0; i < 2; i++)
            assert(!AGCopyClassicTile(cache, budget, token, @"missing", 64, 64, YES, fixture));
        assert(loads == 11);
        AGIconGeneration *next = [AGIconGeneration new];
        [token markFailed:@"a"];
        assert(!AGCopyClassicTile(cache, budget, token, @"a", 180, 180, NO, fixture));
        assert(loads == 11);
        exercise(cache, next, budget, @"a", 180, 180, NO, 2);
        assert(loads == 12);
        dispatch_apply(5000, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) {
            if ((i % 32) == 0) [token markFailed:@"late"];
            assert(![next failed:@"late"]);
            assert([token failed:@"a"]);
        });
        assert([token failed:@"late"]);
        CGImageRelease(source);
    }
}
