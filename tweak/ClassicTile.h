#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "FlatStack.h"
#import "IconIndex.h"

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

static NSUInteger IOS18ImageCost(CGImageRef image, NSUInteger maxBudget) {
    if (!image || !maxBudget) return 0;
    size_t row = CGImageGetBytesPerRow(image), height = CGImageGetHeight(image);
    if (!row || height > maxBudget / row) return 0;
    return row * height;
}

// Immutable pixel output only. Never cache an IFImage wrapper or retain
// the catalog. The token separates identical paths across asset refreshes.
@interface AGTileKey : NSObject {
@public
    NSObject *token;
    NSString *path;
    size_t width, height;
    BOOL dark;
}
@end
@implementation AGTileKey
- (NSUInteger)hash {
    return token.hash ^ path.hash ^ (width * 65537u + height * 31u + dark);
}
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:AGTileKey.class]) return NO;
    AGTileKey *k = other;
    return token == k->token && dark == k->dark && width == k->width &&
           height == k->height && [path isEqualToString:k->path];
}
@end

static CGImageRef AGCreateClassicTile(CGImageRef src, size_t pxW, size_t pxH,
                                       BOOL wantDark) CF_RETURNS_RETAINED {
    CGContextRef ctx = CGBitmapContextCreate(
        NULL, pxW, pxH, 8, 0, IOS18DisplayP3Space(),
        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    if (!ctx) return NULL;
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

    CGImageRef outCG = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return outCG;
}

// Loaders return a +1 CGImageRef, released by AGCopyClassicTile.
typedef CGImageRef (*AGTileLoader)(NSString *, AGIconGeneration *);

static CGImageRef AGCopyClassicTile(NSCache *cache, NSUInteger budget, AGIconGeneration *token,
                                    NSString *path, size_t width, size_t height,
                                    BOOL dark, AGTileLoader load) CF_RETURNS_RETAINED {
    if (!path.length || [token failed:path]) return NULL;
    AGTileKey *key = nil;
    // Reserve room for other sizes. Dimensions are clamped to 16..1024.
    if (cache && token && width * height * 4 <= budget / 8) {
        key = [AGTileKey new];
        key->token = token;
        key->path = [path copy];
        key->width = width;
        key->height = height;
        key->dark = dark;
        IOS18CGImageBox *hit = [cache objectForKey:key];
        if (hit.image) return CGImageRetain(hit.image);
    }
    CGImageRef src = load(path, token);
    if (!src) return NULL;
    CGImageRef result = AGCreateClassicTile(src, width, height, dark);
    CGImageRelease(src);
    if (key && result) {
        NSUInteger cost = IOS18ImageCost(result, budget / 8);
        if (cost) [cache setObject:[[IOS18CGImageBox alloc] initWithCGImage:result] forKey:key cost:cost];
    }
    return result;
}
