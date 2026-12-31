// macOS host fixture. The renderer sees only generated CSI records, bitmap
// pixels and an in-memory test catalog. The same file builds against the PR base.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "LayerKey.h"
#include <assert.h>
#include <time.h>

static bool counting;
static unsigned comparisons, gradients;
static bool countedMatch(const uint8_t *k, size_t n, const uint8_t *q, size_t m) {
    if (counting) ++comparisons;
    return AGMatchesLayer(k, n, q, m);
}
static CGGradientRef countedGradient(CGColorSpaceRef space, CFArrayRef colors,
                                     const CGFloat *locations) CF_RETURNS_RETAINED {
    if (counting) ++gradients;
    return CGGradientCreateWithColors(space, colors, locations);
}
#define AGMatchesLayer countedMatch
#define CGGradientCreateWithColors countedGradient
#import "FlatStack.h"
#undef CGGradientCreateWithColors
#undef AGMatchesLayer

static void put32(uint8_t *bytes, size_t offset, uint32_t value) {
    memcpy(bytes + offset, &value, 4);
}

static NSData *record(const char *name, uint16_t layout, NSData *info, NSData *data) {
    NSMutableData *result = [NSMutableData dataWithLength:0xb8];
    uint8_t *p = result.mutableBytes;
    put32(p, 0, 0x43545349);
    put32(p, 0x0c, 64);
    put32(p, 0x10, 64);
    put32(p, 0x24, layout);
    assert(strlen(name) < 128);
    memcpy(p + 0x28, name, strlen(name));
    put32(p, 0xa8, (uint32_t)info.length);
    put32(p, 0xb4, (uint32_t)data.length);
    if (info) [result appendData:info];
    if (data) [result appendData:data];
    return result;
}

// Sequential, little-endian pairs, with a separate authored fill for the mask.
static NSData *layers(NSArray<NSNumber *> *ids, BOOL mask) {
    uint32_t n = (uint32_t)ids.count;
    uint32_t header[] = {0x3f4, 8 + 36*n, n, 0};
    NSMutableData *data = [NSMutableData dataWithBytes:header length:sizeof header];
    for (NSNumber *ident in ids) {
        BOOL inset = ident.intValue == 5;
        uint32_t entry[] = {0, inset ? 9U : 0U, inset ? 13U : 0U,
                            inset ? 43U : 64U, inset ? 33U : 64U, 0, 0, 4,
                            17u | (ident.unsignedIntValue << 16)};
        float alpha = ident.intValue == 3 ? 0.55f : 1.0f;
        memcpy(&entry[6], &alpha, 4);
        [data appendBytes:entry length:sizeof entry];
    }
    if (mask) {
        uint32_t fill[] = {0x3fc, 24, 1, 0, 0, 0, 4};
        [data appendBytes:fill length:sizeof fill];
        [data appendBytes:"wash" length:4];
    }
    return data;
}

static NSData *color(double r, double g, double b) {
    uint32_t words[] = {0x434f4c52, 0, 3, 4};
    double rgba[] = {r, g, b, 1};
    NSMutableData *data = [NSMutableData dataWithBytes:words length:sizeof words];
    [data appendBytes:rgba length:sizeof rgba];
    return data;
}

static NSData *gradient(BOOL automatic) {
    uint32_t head[] = {0x47475241, automatic ? 1U : 2U, automatic ? 0U : 1U, 0};
    float ends[] = {0.1f, 0.9f, 0.8f, 0.2f};
    NSMutableData *data = [NSMutableData dataWithBytes:head length:sizeof head];
    [data appendBytes:ends length:sizeof ends];
    for (unsigned i = 0; i < head[1]; i++) {
        float loc = (float)i;
        uint32_t len = 4;
        [data appendBytes:&loc length:4];
        [data appendBytes:&len length:4];
        [data appendBytes:i ? "edge" : "base" length:4];
    }
    return data;
}

@interface FixtureCatalog : NSObject
@property(nonatomic) BOOL reverse, broken, cycle;
@end
@implementation FixtureCatalog {
    CGImageRef _bitmap;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        CGContextRef ctx = CGBitmapContextCreate(NULL, 24, 24, 8, 0, IOS18SRGBSpace(),
            (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
        assert(ctx);
        CGContextSetRGBFillColor(ctx, 0.8, 0.5, 0.4, 0.7);
        CGContextFillEllipseInRect(ctx, CGRectMake(2, 1, 20, 20));
        _bitmap = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
    }
    return self;
}
- (void)dealloc { CGImageRelease(_bitmap); }
- (id)_themeStore { return self; }
- (id)themeStore { return self; }
- (id)renditionWithKey:(const void *)key {
    assert(IOS18ReadU16(key) == 17 && IOS18ReadU16((const uint8_t *)key + 2) == 5);
    return self;
}
- (CGImageRef)unslicedImage { return _bitmap; }
- (NSDictionary *)appearances {
    return @{@"UIAppearanceLight": @1, @"UIAppearanceDark": @2, @"ISAppearanceTintable": @5};
}
- (void)enumerateKeysAndObjectsUsingBlock:(void (^)(const void *, id))visit {
    void (^emit)(uint16_t, uint16_t, NSData *) = ^(uint16_t ident, uint16_t app, NSData *data) {
        const uint16_t key[] = {17, ident, 7, app, 0, 0};
        visit(key, data);
    };
    emit(1, 0, record("Test.iconstack", 0x3fb, layers(@[@2, @3, @4], NO), nil));
    emit(2, 0, record("wash", 0x3fd, nil, gradient(NO)));
    emit(3, 0, record("group", 0x3fc, layers(self.cycle ? @[@3] : @[@5, @6], YES), nil));
    emit(4, 0, record("Top.ShInE", 1, nil, nil));
    if (!self.broken) emit(5, 0, record("shape", 1, nil, nil));
    emit(6, 0, record("auto", 0x3fd, nil, gradient(YES)));
    emit(7, 1, record("base", 0x3f1, nil, color(self.reverse ? 0.1 : 0.9, 0.2, 0.3)));
    emit(7, 2, record("base", 0x3f1, nil, color(0.2, 0.5, 0.9)));
    emit(8, 0, record("edge", 0x3f1, nil, color(0.1, 0.8, 0.2)));
}
@end

static NSData *pixels(FixtureCatalog *catalog, NSInteger mode, size_t side) {
    CGImageRef image = IOS18CreateFlatIconFromCatalog(catalog, @"Test", mode, side);
    assert(image && CGImageGetWidth(image) == side && CGImageGetHeight(image) == side);
    NSData *data = CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
    NSMutableData *packed = [NSMutableData dataWithCapacity:4 * side * side];
    for (size_t y = 0; y < side; y++)
        [packed appendBytes:(const uint8_t *)data.bytes + CGImageGetBytesPerRow(image) * y length:4 * side];
    CGImageRelease(image);
    return packed;
}

static void draws(FixtureCatalog *catalog, unsigned count) {
    for (unsigned i = 0; i < count; ++i) {
        @autoreleasepool {
            CGImageRef image = IOS18CreateFlatIconFromCatalog(catalog, @"Test", i % 3, 40 + 8 * (i % 4));
            assert(image);
            CGImageRelease(image);
        }
    }
}

#ifndef AG_REFERENCE
static void checkBoundaries(void) {
    for (int i = 0; i < 100; i++) {
        @autoreleasepool {
            FixtureCatalog *probe = [FixtureCatalog new];
            assert(IOS18CatalogHasIconStack(probe, @"Test"));
            assert(IOS18CatalogHasAppearanceStack(probe, @"Test", 1));
            assert(IOS18CSIIndexForCatalog(probe).plans == nil);
        }
    }
    puts("CSI 100 probe-only catalogs: 0 plan caches allocated");
    FixtureCatalog *catalog = [FixtureCatalog new];
    IOS18CSIIndex *idx = AGIndexForCatalog(catalog, YES);
    IOS18CSIRendition *root = idx.byName[@"Test.iconstack"].firstObject;
    IOS18CSILayerRef *ref = IOS18ParseLayerRefs(root.csi).firstObject;
    NSMutableArray *refs = [NSMutableArray array];
    for (unsigned i = 0; i < 128; i++) [refs addObject:ref];
    NSArray *resolved = AGResolvedChildren(idx, root, refs, UINT16_MAX);
    assert(resolved.count == 128 && resolved.firstObject == idx.byName[@"wash"].firstObject);
    [refs addObject:ref];
    assert(!AGResolvedChildren(idx, root, refs, UINT16_MAX));
    assert(AGDrawableChild(idx, ref, UINT16_MAX) == resolved.lastObject);
    assert(!AGResolvedChildren(idx, root, @[], 0));
    assert(![AGCSIPlanKey(root, UINT16_MAX) isEqual:AGCSIPlanKey(idx.byName[@"wash"].firstObject, 0)]);
}
#endif

static void measure(void) {
    FixtureCatalog *catalog = [FixtureCatalog new];
    counting = true;
    draws(catalog, 120);
    counting = false;
    printf("CSI 120 draws: %u layer key comparisons, %u gradient builds\n", comparisons, gradients);
#ifndef AG_REFERENCE
    assert(comparisons == 10 && gradients == 4);
#endif
    for (unsigned pass = 0; pass < 5; ++pass) {
        clock_t start = clock();
        draws(catalog, 600);
        printf("CSI 600 full draws CPU %.3f ms\n", (clock() - start) * 1000.0 / CLOCKS_PER_SEC);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        FILE *file = fopen(argv[1], "wb");
        assert(file);
        FixtureCatalog *catalog = [FixtureCatalog new];
        NSArray *sizes = @[@16, @37, @60, @120, @180, @256, @512, @1024];
        for (NSNumber *n in sizes) {
            @autoreleasepool {
                NSMutableArray *modes = [NSMutableArray array];
                for (int mode = 0; mode < 3; ++mode) {
                    NSData *expected = pixels(catalog, mode, n.unsignedIntegerValue);
                    [modes addObject:expected];
                    assert(fwrite(expected.bytes, 1, expected.length, file) == expected.length);
#ifndef AG_REFERENCE
                    IOS18CSIIndex *idx = IOS18CSIIndexForCatalog(catalog);
                    NSCache *cache = idx.plans;
                    assert(cache && cache.countLimit == 64 && cache.totalCostLimit == 1024);
                    // Zero ordinals exercise the direct path with no cached
                    // references or gradients, including after a warm hit.
                    NSArray<NSNumber *> *saved = [idx.renditions valueForKey:@"ordinal"];
                    for (IOS18CSIRendition *r in idx.renditions) r.ordinal = 0;
                    assert([expected isEqual:pixels(catalog, mode, n.unsignedIntegerValue)]);
                    NSUInteger pos = 0;
                    for (IOS18CSIRendition *r in idx.renditions) r.ordinal = saved[pos++].unsignedIntValue;
                    [cache removeAllObjects];
#endif
                    assert([expected isEqual:pixels(catalog, mode, n.unsignedIntegerValue)]);
                }
                assert(![modes[0] isEqual:modes[1]] && ![modes[1] isEqual:modes[2]]);
            }
        }
        assert(fclose(file) == 0);
        NSData *light = pixels(catalog, 0, 60);
        NSData *dark = pixels(catalog, 1, 60);
        dispatch_apply(240, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) {
            @autoreleasepool {
                assert([(i % 2 ? dark : light) isEqual:pixels(catalog, i % 2, 60)]);
            }
        });
        catalog.reverse = YES;
        assert([light isEqual:pixels(catalog, 0, 60)]);
        AGInvalidateCatalogs();
        assert(![light isEqual:pixels(catalog, 0, 60)]);
        catalog.broken = YES;
        AGInvalidateCatalogs();
        assert(!IOS18CreateFlatIconFromCatalog(catalog, @"Test", 0, 60));
        __weak IOS18CSIRendition *weakGroup;
        @autoreleasepool {
            catalog.broken = NO;
            catalog.cycle = YES;
            AGInvalidateCatalogs();
            assert(!IOS18CreateFlatIconFromCatalog(catalog, @"Test", 0, 60));
            weakGroup = IOS18CSIIndexForCatalog(catalog).byName[@"group"].firstObject;
            assert(weakGroup);
            AGInvalidateCatalogs();
            (void)IOS18CSIIndexForCatalog(catalog);
        }
        assert(!weakGroup);
        puts("CSI 24 pixel fixtures, concurrent draws, invalidation, missing layers and cycle release passed");
#ifndef AG_REFERENCE
        checkBoundaries();
#endif
        measure();
    }
}
