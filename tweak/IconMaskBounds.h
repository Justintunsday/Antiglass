#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

// Alpha-only bitmap in memory row order. Right and bottom are exclusive.
// A zero width denotes an empty mask. Never examine row padding.
typedef struct {
    size_t left, top, right, bottom;
} IOS18MaskBounds;

static inline int IOS18EightTransparent(const uint8_t *p) {
    uint64_t pixels;
    memcpy(&pixels, p, sizeof pixels);
    return pixels == 0;
}

// Test eight independent unsigned alpha bytes against the actual visibility
// threshold (9), including faint nonzero antialiasing halos. Set each lane's
// top bit before subtracting 9 so no subtraction can borrow across lanes.
// Original high bits also indicate visible pixels (128...255).
static inline int IOS18EightBelowThreshold(const uint8_t *p) {
    uint64_t pixels;
    memcpy(&pixels, p, sizeof pixels); // Rows may be unaligned.
    const uint64_t high = UINT64_C(0x8080808080808080);
    const uint64_t nine = UINT64_C(0x0909090909090909);
    return (((pixels | high) - nine) | pixels) & high ? 0 : 1;
}

static inline IOS18MaskBounds IOS18FindMaskBounds(const uint8_t *alpha, size_t stride,
                                                   size_t width, size_t height) {
    IOS18MaskBounds bounds = {0};
    if (!alpha || !width || stride < width) return bounds;

    for (size_t y = 0; y < height; ++y) {
        const uint8_t *row = alpha + y * stride;
        size_t x = 0;
        while (width - x >= 8 && IOS18EightTransparent(row + x)) x += 8;
        // Keep the zero-only loop fast; use the wider threshold scan only
        // when a nonzero but invisible alpha stops that initial scan.
        if (width - x >= 8 && row[x] < 9) {
            while (width - x >= 8 && IOS18EightBelowThreshold(row + x)) x += 8;
        }
        while (x < width && row[x] < 9) ++x;
        if (x == width) continue;

        if (!bounds.right) {
            bounds.left = x;
            bounds.top = y;
        } else if (x < bounds.left) {
            bounds.left = x;
        }
        bounds.bottom = y + 1;

        // The interior cannot change the bounds. Only search the right
        // margin beyond the known edge and the first visible pixel.
        size_t limit = bounds.right > x + 1 ? bounds.right : x + 1;
        size_t end = width;
        while (end - limit >= 8 && IOS18EightTransparent(row + end - 8)) end -= 8;
        if (end - limit >= 8 && row[end - 1] < 9) {
            while (end - limit >= 8 && IOS18EightBelowThreshold(row + end - 8)) end -= 8;
        }
        while (end > limit && row[end - 1] < 9) --end;
        bounds.right = end;
    }
    return bounds;
}
