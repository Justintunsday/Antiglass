#pragma once

#import <Foundation/Foundation.h>
#import <CoreGraphics/CGGeometry.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

@protocol IOS18ISDescriptorProto <NSObject>
@optional
- (NSInteger)appearance;
- (NSInteger)appearanceVariant;
- (CGSize)size;
- (double)scale;
- (NSUInteger)shape;
- (BOOL)drawBorder;
- (BOOL)shouldApplyMask;
- (BOOL)templateVariant;
- (NSUInteger)specialIconOptions;
- (NSUInteger)background;
- (NSUInteger)badgeOptions;
- (id)tintColor;
@end

@protocol IOS18ISIconProto <NSObject>
@optional
- (id)digest;
@end

// Snapshot mutable digests. An icon without a stable digest gets its own
// token instead of a stringified address that another object could reuse.
static id IOS18IconIdentity(id<IOS18ISIconProto> icon) {
    id digest = [icon respondsToSelector:@selector(digest)] ? [icon digest] : nil;
    if ([digest isKindOfClass:[NSUUID class]]) return digest;
    if (([digest isKindOfClass:[NSString class]] || [digest isKindOfClass:[NSData class]]) &&
        [digest length]) return [digest copy];

    static char tokenKey;
    id token = objc_getAssociatedObject(icon, &tokenKey);
    if (!token) {
        token = [NSObject new];
        objc_setAssociatedObject(icon, &tokenKey, token, OBJC_ASSOCIATION_RETAIN);
    }
    return token;
}

// Fixed-width fields avoid per-lookup UUID and floating-point formatting.
// Match exact sizes and scales, including two that round to the same tenth.
typedef struct {
    double width, height, scale;
    int64_t appearance, variant;
    uint64_t shape, options, background, badge, flags;
} IOS18IconParameters;
_Static_assert(sizeof(IOS18IconParameters) == 10 * sizeof(uint64_t), "Unexpected icon key padding");

@interface IOS18IconRenderKey : NSObject
+ (instancetype)keyForIcon:(id)icon descriptor:(id<IOS18ISDescriptorProto>)descriptor;
@end

@implementation IOS18IconRenderKey {
    id _identity;
    id _tint;
    IOS18IconParameters _params;
}

+ (instancetype)keyForIcon:(id)icon descriptor:(id<IOS18ISDescriptorProto>)desc {
    if (!icon || !desc) return nil;
    CGSize size = {0};
    if ([desc respondsToSelector:@selector(size)]) {
        size = [desc size];
        if (!isfinite(size.width) || !isfinite(size.height) || size.width <= 0 || size.height <= 0) return nil;
    }
    IOS18IconRenderKey *key = [self new];
    key->_identity = IOS18IconIdentity(icon);
    IOS18IconParameters *p = &key->_params;
    p->width = size.width;
    p->height = size.height;
    p->scale = [desc respondsToSelector:@selector(scale)] ? [desc scale] : 3.0;
    if ([desc respondsToSelector:@selector(appearance)]) p->appearance = [desc appearance];
    if ([desc respondsToSelector:@selector(appearanceVariant)]) p->variant = [desc appearanceVariant];
    if ([desc respondsToSelector:@selector(shape)]) p->shape = [desc shape];
    if ([desc respondsToSelector:@selector(specialIconOptions)]) p->options = [desc specialIconOptions];
    if ([desc respondsToSelector:@selector(background)]) p->background = [desc background];
    if ([desc respondsToSelector:@selector(badgeOptions)]) p->badge = [desc badgeOptions];
    if ([desc respondsToSelector:@selector(drawBorder)] && [desc drawBorder]) p->flags |= 1;
    if (![desc respondsToSelector:@selector(shouldApplyMask)] || [desc shouldApplyMask]) p->flags |= 2;
    if ([desc respondsToSelector:@selector(templateVariant)] && [desc templateVariant]) p->flags |= 4;
    if ([desc respondsToSelector:@selector(tintColor)]) {
        id tint = [desc tintColor];
        key->_tint = [tint conformsToProtocol:@protocol(NSCopying)] ? [tint copy] : tint;
    }
    return key;
}

- (NSUInteger)hash {
    NSUInteger hash = [_identity hash] ^ [_tint hash];
    uint64_t words[sizeof(_params) / sizeof(uint64_t)];
    memcpy(words, &_params, sizeof(words));
    for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++) {
        hash = hash * 33u + (NSUInteger)(words[i] ^ (words[i] >> 32));
    }
    return hash;
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[IOS18IconRenderKey class]]) return NO;
    IOS18IconRenderKey *other = object;
    return !memcmp(&_params, &other->_params, sizeof(_params)) &&
        (_identity == other->_identity || [_identity isEqual:other->_identity]) &&
        (_tint == other->_tint || [_tint isEqual:other->_tint]);
}

@end
