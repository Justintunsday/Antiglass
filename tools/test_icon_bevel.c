// cc -O2 -std=c11 tools/test_icon_bevel.c -lm -o local_work/test-bevel
// The reference keeps an untouched copy and projects each pixel independently.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "../tweak/IconBevel.h"

static void reference(uint8_t *buf, size_t stride, size_t n) {
    uint8_t *copy = malloc(n * stride);
    if (!copy) abort();
    memcpy(copy, buf, n * stride);
    const double center = 0.5 * (double)(n - 1);
    const double inset = 0.026 * (double)n, radius = 0.205 * (double)n;
    const double halfBox = 0.5 * (double)n - inset - radius;
    const double target = radius - 0.002 * (double)n;
    for (size_t y = 0; y < n; ++y) {
        double dy = (double)y - center;
        double oy = fmax(0.0, fabs(dy) - halfBox);
        // Retain the old skip over the unmodified center for benchmark parity.
        double skip = -1.0;
        if (oy <= radius) {
            skip = halfBox + (oy == 0.0 ? radius : sqrt(fmax(0.0, radius * radius - oy * oy))) - 1e-6;
        }
        for (size_t x = 0; x < n; ++x) {
            double dx = (double)x - center;
            if (fabs(dx) <= skip) {
                x = (size_t)floor(center + skip);
                continue;
            }
            double ox = fmax(0.0, fabs(dx) - halfBox);
            double dist = hypot(ox, oy);
            if (dist <= radius) continue;
            double scale = target / dist;
            double sx = center + copysign(ox > 0 ? halfBox + ox * scale : fabs(dx), dx);
            double sy = center + copysign(oy > 0 ? halfBox + oy * scale : fabs(dy), dy);
            double channels[4];
            IOS18SampleBilinearBGRA(copy, stride, n, sx, sy, channels, channels+1, channels+2, channels+3);
            for (size_t c = 0; c < 4; ++c)
                buf[y * stride + x * 4 + c] = IOS18ClampU8(channels[c]);
        }
    }
    free(copy);
}

static void checkSignature(bool white, bool highlight, bool opaque, bool bottomRim) {
    enum { N = 128 };
    uint8_t data[N * N * 4];
    for (size_t y = 0; y < N; ++y) {
        for (size_t x = 0; x < N; ++x) {
            bool tl = x < 17 && y < 17;
            bool br = x >= N-17 && y >= N-17;
            bool peak = (tl && x >= 6 && y >= 6 && x <= 9 && y <= 9) ||
                        (br && x >= N-10 && y >= N-10 && x < N-6 && y < N-6);
            uint8_t value = white && tl ? 255 : 120;
            if ((highlight && peak) || (bottomRim && y >= N-3 && x >= 32 && x < 96)) value = 255;
            uint8_t *pixel = data + (y * N + x) * 4;
            pixel[0] = pixel[1] = pixel[2] = value;
            pixel[3] = opaque ? 255 : 0;
        }
    }
    for (int probe = 0; probe < 2; ++probe) {
        bool std = false, whiteTile = false;
        bool match = IOS18EvaluateBevelSignature(data, N * 4, N, probe, &std, &whiteTile, NULL, NULL, NULL, NULL);
        bool expect = opaque && highlight && (!white || bottomRim || probe);
        if (match != expect || (match && (std == white || whiteTile != white))) {
            fprintf(stderr, "Wrong signature: white=%d peak=%d opaque=%d rim=%d probe=%d\n",
                    white, highlight, opaque, bottomRim, probe);
            exit(EXIT_FAILURE);
        }
    }
}

static double measure(void (*render)(uint8_t *, size_t, size_t), uint8_t *buf, size_t stride, size_t n) {
    clock_t start = clock();
    for (int i = 0; i < 200; ++i) {
        buf[n / 2 * stride] = (uint8_t)i;
        render(buf, stride, n);
    }
    return (double)(clock() - start) * 1000.0 / CLOCKS_PER_SEC;
}

int main(int argc, char **argv) {
    for (int flags = 0; flags < 16; ++flags) checkSignature(flags&1, flags&2, flags&4, flags&8);
    uint8_t untouched[] = {17};
    IOS18RemoveBevelBGRA(NULL, 512, 128);
    IOS18RemoveBevelBGRA(untouched, 188, 47);
    IOS18RemoveBevelBGRA(untouched, 2052, 513);
    IOS18RemoveBevelBGRA(untouched, 511, 128);
    if (untouched[0] != 17) return EXIT_FAILURE;
    uint32_t seed = 17;
    for (size_t n = 48; n <= 512; ++n) {
        const size_t padding[] = {0, 3, 64};
        for (size_t r = 0; r < 3; ++r) {
            size_t stride = n * 4 + padding[r], bytes = n * stride;
            uint8_t *old = malloc(bytes), *current = malloc(bytes);
            if (!old || !current) return EXIT_FAILURE;
            for (size_t i = 0; i < bytes; ++i) {
                seed = seed * 1664525u + 1013904223u;
                old[i] = (r == 2 && i % 2) ? 255 : (uint8_t)(seed >> 24);
            }
            memcpy(current, old, bytes);
            reference(old, stride, n);
            IOS18RemoveBevelBGRA(current, stride, n);
            if (memcmp(old, current, bytes)) {
                size_t pos = 0;
                while (old[pos] == current[pos]) ++pos;
                fprintf(stderr, "Mismatch at %zu px, stride %zu, row %zu, byte %zu: %u vs %u\n",
                        n, stride, pos / stride, pos % stride, old[pos], current[pos]);
                return EXIT_FAILURE;
            }
            if (r == 0 && argc > 1 && !strcmp(argv[1], "--bench") && (n == 180 || n == 256 || n == 512)) {
                double before = measure(reference, old, stride, n);
                double after = measure(IOS18RemoveBevelBGRA, current, stride, n);
                printf("%zu px, 200 projections, CPU ms: reference %.2f, in-place %.2f\n", n, before, after);
            }
            free(old);
            free(current);
        }
    }
    puts("Bevel signatures passed. All 1,395 buffers match the reference, including padding.");
    return 0;
}
