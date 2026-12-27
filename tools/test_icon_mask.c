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
            printf("%zu px, 200 scans, CPU ms: full %.2f, edge %.2f\n", w, before, after);
        }
        free(data);
    }
    puts("Mask bounds match full scan.");
    return 0;
}
