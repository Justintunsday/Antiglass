// cc -std=c11 -O2 tools/test_icon_mask.c -o mask-test && ./mask-test [--bench]
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "../tweak/IconMaskBounds.h"

// Reference full scan, using the original alpha >= 9 threshold.
static IOS18MaskBounds reference(const uint8_t *data, size_t stride, size_t w, size_t h) {
    IOS18MaskBounds b = {w, h, 0, 0};
    for (size_t y = 0; y < h; ++y) {
        for (size_t x = 0; x < w; ++x) {
            if (data[y * stride + x] < 9) continue;
            if (x < b.left) b.left = x;
            if (x >= b.right) b.right = x + 1;
            if (y < b.top) b.top = y;
            if (y >= b.bottom) b.bottom = y + 1;
        }
    }
    return b.right ? b : (IOS18MaskBounds){0};
}

// Previous v0.1.2 edge scan, for incremental performance comparison.
static IOS18MaskBounds previousEdgeScan(const uint8_t *alpha, size_t stride,
                                                   size_t width, size_t height) {
    IOS18MaskBounds bounds = {0};
    if (!alpha || !width || stride < width) return bounds;

    for (size_t y = 0; y < height; ++y) {
        const uint8_t *row = alpha + y * stride;
        size_t x = 0;
        while (width - x >= 8 && IOS18EightTransparent(row + x)) x += 8;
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
        while (end > limit && row[end - 1] < 9) --end;
        bounds.right = end;
    }
    return bounds;
}

static void check(const uint8_t *data, size_t stride, size_t w, size_t h) {
    IOS18MaskBounds a = reference(data, stride, w, h);
    IOS18MaskBounds b = IOS18FindMaskBounds(data, stride, w, h);
    if (a.left != b.left || a.top != b.top || a.right != b.right || a.bottom != b.bottom) {
        fprintf(stderr, "Mask %zux%zu stride %zu: expected [%zu,%zu,%zu,%zu], got [%zu,%zu,%zu,%zu]\n",
                w, h, stride, a.left, a.top, a.right, a.bottom, b.left, b.top, b.right, b.bottom);
        exit(EXIT_FAILURE);
    }
}

static double measure(IOS18MaskBounds (*scan)(const uint8_t *, size_t, size_t, size_t),
                      uint8_t *data, size_t w) {
    volatile size_t result = 0;
    clock_t start = clock();
    for (size_t i = 0; i < 200; ++i) {
        data[w * (w / 2) + w / 2] = (uint8_t)i;
        IOS18MaskBounds b = scan(data, w, w, w);
        result += b.left + b.top + b.right + b.bottom;
    }
    (void)result;
    return (double)(clock() - start) * 1000 / CLOCKS_PER_SEC;
}

int main(int argc, char **argv) {
    // Exhaust every byte value in every lane, including intentionally
    // unaligned vectors. Other lanes are faint but still invisible.
    uint8_t storage[10];
    for (size_t lane = 0; lane < 8; ++lane) {
        for (unsigned value = 0; value <= 255; ++value) {
            memset(storage, 8, sizeof storage);
            storage[lane + 1] = (uint8_t)value;
            if (IOS18EightBelowThreshold(storage + 1) != (value < 9)) {
                fprintf(stderr, "Threshold mismatch at lane %zu, alpha %u\n", lane, value);
                return EXIT_FAILURE;
            }
        }
    }
    srand(42);
    for (size_t w = 1; w <= 129; ++w) {
        for (size_t pad = 0; pad < 9; ++pad) {
            size_t h = 1 + rand() % 95, stride = w + pad;
            uint8_t *storage = malloc(stride * h + 1);
            if (!storage) return EXIT_FAILURE;
            uint8_t *data = storage + 1; // force unaligned rows
            memset(data, 255, stride * h);
            check(data, stride, w, h);
            for (size_t y = 0; y < h; ++y) memset(data + y * stride, 0, w);
            check(data, stride, w, h); // opaque padding must be ignored
            for (size_t y = 0; y < h; ++y) memset(data + y * stride, 8, w);
            check(data, stride, w, h); // faint nonzero rows are also empty
            data[0] = 8;
            data[(h - 1) * stride + w - 1] = 9;
            check(data, stride, w, h);
            for (size_t y = 0; y < h; ++y) {
                for (size_t x = 0; x < w; ++x) {
                    data[y * stride + x] = rand() % 31 ? 0 : (uint8_t)(rand() % 18);
                }
            }
            check(data, stride, w, h);
            free(storage);
        }
    }

    const size_t widths[] = {180, 512, 1024};
    for (size_t i = 0; i < sizeof widths / sizeof *widths; ++i) {
        size_t w = widths[i];
        uint8_t *data = calloc(w, w);
        if (!data) return EXIT_FAILURE;
        for (size_t y = w / 4; y < 3 * w / 4; ++y) {
            memset(data + w * y + w / 4, 255, w / 2);
        }
        check(data, w, w, w);
        if (argc > 1 && !strcmp(argv[1], "--bench")) {
            double before = measure(reference, data, w);
            double after = measure(IOS18FindMaskBounds, data, w);
            double old = measure(previousEdgeScan, data, w);
            printf("%zu px, 200 scans, CPU ms: full %.2f, previous-edge %.2f, current-edge %.2f\n",
                   w, before, old, after);
            for (size_t y = 0; y < w; ++y) {
                for (size_t x = 0; x < w; ++x) {
                    if (x < w / 4 || x >= 3 * w / 4 || y < w / 4 || y >= 3 * w / 4)
                        data[y * w + x] = 8;
                }
            }
            check(data, w, w, w);
            old = measure(previousEdgeScan, data, w);
            after = measure(IOS18FindMaskBounds, data, w);
            printf("%zu px, 200 faint-halo scans, CPU ms: previous-edge %.2f, current-edge %.2f\n",
                   w, old, after);
        }
        free(data);
    }
    puts("Mask bounds match full scan.");
    return 0;
}
