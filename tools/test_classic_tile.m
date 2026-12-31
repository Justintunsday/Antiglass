// macOS host, generated pixels only. No UIKit, jailbreak or external assets.
#import "../tweak/ClassicTile.h"
#include <assert.h>

static unsigned loads;
static CGImageRef source;
static CGImageRef fixture(NSString *path) CF_RETURNS_RETAINED {
    loads++;
    return [path isEqual:@"missing"] ? NULL : CGImageRetain(source);
}

static NSData *bytes(CGImageRef image) {
    assert(image);
    return CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
}

static void exercise(NSCache *cache, NSObject *token, NSUInteger budget, NSString *path,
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

static void checkCatalog(void) {
    NSObject *catalog = [NSObject new];
    IOS18CSIIndex *first = IOS18CSIIndexForCatalog(catalog);
    assert(first && first == IOS18CSIIndexForCatalog(catalog));
    assert(!IOS18CatalogHasIconStack(catalog, @"absent"));
    assert(objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey));
    AGInvalidateCatalogs();
    assert(first != IOS18CSIIndexForCatalog(catalog));
    assert(!objc_getAssociatedObject(catalog, &kIOS18HasStackCacheAssocKey));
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
        NSObject *token = [NSObject new];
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
        exercise(cache, [NSObject new], budget, @"b", 179, 179, YES, 2);
        assert(loads == 6);
        [cache removeAllObjects];
        exercise(cache, token, budget, @"a", 180, 180, NO, 2);
        assert(loads == 7);
        exercise(cache, token, 1024, @"large", 128, 128, NO, 2);
        assert(loads == 9);
        for (int i = 0; i < 2; i++)
            assert(!AGCopyClassicTile(cache, budget, token, @"missing", 64, 64, YES, fixture));
        assert(loads == 11);
        CGImageRelease(source);
    }
}
