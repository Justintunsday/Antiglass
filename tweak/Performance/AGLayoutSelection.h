#pragma once
#import <Foundation/Foundation.h>
#include <stdint.h>

// The caller keeps a UIKit subviews snapshot alive until materialization.
// A larger hierarchy uses the original eager collection without truncation.
static inline NSMutableArray *AGLayoutOverflow(NSUInteger count) {
    return count > 64 ? [NSMutableArray arrayWithCapacity:52] : nil;
}

static inline void AGSelectLayoutChild(uint64_t *bits, NSMutableArray *overflow,
                                       NSUInteger position, id child) {
    if (overflow) [overflow addObject:child];
    else if (position < 64) *bits |= UINT64_C(1) << position;
}

static inline NSArray *AGLayoutChildren(NSArray *snapshot, uint64_t bits, NSMutableArray *overflow) {
    if (overflow) return overflow;
    NSMutableArray *children = [NSMutableArray arrayWithCapacity:__builtin_popcountll(bits)];
    while (bits) {
        [children addObject:snapshot[__builtin_ctzll(bits)]];
        bits &= bits - 1;
    }
    return children;
}
