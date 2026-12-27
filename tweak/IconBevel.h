#pragma once

// Pure BGRA processing shared by the headless renderer and portable tests.
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

static inline uint8_t IOS18ClampU8(double v) {
    if (v <= 0.0) return 0;
    if (v >= 255.0) return 255;
    return (uint8_t)(v + 0.5);
}

static inline double IOS18BilinearChannel(uint8_t a, uint8_t b, uint8_t c, uint8_t d,
                                          double w00, double w10, double w01, double w11) {
    return a * w00 + b * w10 + c * w01 + d * w11;
}

static inline void IOS18SampleBilinearBGRA(const uint8_t *buf, size_t stride, size_t N,
                                           double fx, double fy,
                                           double *outB, double *outG, double *outR, double *outA) {
    double maxCoord = (double)(N - 1);
    if (fx < 0.0) fx = 0.0; else if (fx > maxCoord) fx = maxCoord;
    if (fy < 0.0) fy = 0.0; else if (fy > maxCoord) fy = maxCoord;

    size_t x0 = (size_t)fx;
    size_t y0 = (size_t)fy;
    size_t x1 = (x0 + 1 < N) ? (x0 + 1) : x0;
    size_t y1 = (y0 + 1 < N) ? (y0 + 1) : y0;
    double tx = fx - (double)x0;
    double ty = fy - (double)y0;
    double omx = 1.0 - tx;
    double omy = 1.0 - ty;
    double w00 = omx * omy;
    double w10 = tx * omy;
    double w01 = omx * ty;
    double w11 = tx * ty;

    const uint8_t *p00 = buf + y0 * stride + x0 * 4;
    const uint8_t *p10 = buf + y0 * stride + x1 * 4;
    const uint8_t *p01 = buf + y1 * stride + x0 * 4;
    const uint8_t *p11 = buf + y1 * stride + x1 * 4;

    *outB = IOS18BilinearChannel(p00[0], p10[0], p01[0], p11[0], w00, w10, w01, w11);
    *outG = IOS18BilinearChannel(p00[1], p10[1], p01[1], p11[1], w00, w10, w01, w11);
    *outR = IOS18BilinearChannel(p00[2], p10[2], p01[2], p11[2], w00, w10, w01, w11);
    *outA = IOS18BilinearChannel(p00[3], p10[3], p01[3], p11[3], w00, w10, w01, w11);
}

static inline void IOS18SampleNormLumAlpha(const uint8_t *buf, size_t stride, size_t N,
                                           double nx, double ny, double *outLum, double *outAlpha) {
    double b, g, r, a;
    IOS18SampleBilinearBGRA(buf, stride, N, nx * (double)(N - 1), ny * (double)(N - 1), &b, &g, &r, &a);
    *outLum = 0.299 * r + 0.587 * g + 0.114 * b;
    *outAlpha = a;
}

static void IOS18DiagBevelMetrics(const uint8_t *buf, size_t stride, size_t N, int corner,
                                  double *outInLum, double *outPeakHi) {
    static const double kOutT[3] = { 0.028, 0.034, 0.040 };
    static const double kInT[3]  = { 0.095, 0.105, 0.115 };
    static const double kBandT[7] = { 0.050, 0.054, 0.058, 0.062, 0.066, 0.070, 0.074 };

    double outSum = 0.0, inSum = 0.0, maxBand = -1e9;
    for (int i = 0; i < 3; i++) {
        double t = kOutT[i], l = 0.0, a = 0.0;
        double nx = (corner == 0 || corner == 3) ? t : (1.0 - t);
        double ny = (corner == 0 || corner == 2) ? t : (1.0 - t);
        IOS18SampleNormLumAlpha(buf, stride, N, nx, ny, &l, &a);
        outSum += l;
    }
    for (int i = 0; i < 3; i++) {
        double t = kInT[i], l = 0.0, a = 0.0;
        double nx = (corner == 0 || corner == 3) ? t : (1.0 - t);
        double ny = (corner == 0 || corner == 2) ? t : (1.0 - t);
        IOS18SampleNormLumAlpha(buf, stride, N, nx, ny, &l, &a);
        inSum += l;
    }
    for (int i = 0; i < 7; i++) {
        double t = kBandT[i], l = 0.0, a = 0.0;
        double nx = (corner == 0 || corner == 3) ? t : (1.0 - t);
        double ny = (corner == 0 || corner == 2) ? t : (1.0 - t);
        IOS18SampleNormLumAlpha(buf, stride, N, nx, ny, &l, &a);
        if (l > maxBand) maxBand = l;
    }
    double outL = outSum / 3.0;
    double inL  = inSum / 3.0;
    if (outInLum) *outInLum = inL;
    if (outPeakHi) *outPeakHi = maxBand - fmax(outL, inL);
}

static bool IOS18EvaluateBevelSignature(const uint8_t *buf, size_t stride, size_t N,
                                        bool prescreen,
                                        bool *outSigStd, bool *outSigWhite,
                                        double *outTlHi, double *outBrHi, double *outTrHi, double *outBlHi) {
    double l1 = 0.0, a1 = 0.0, l2 = 0.0, a2 = 0.0;
    IOS18SampleNormLumAlpha(buf, stride, N, 0.03, 0.03, &l1, &a1);
    IOS18SampleNormLumAlpha(buf, stride, N, 0.97, 0.97, &l2, &a2);
    if (a1 < (prescreen ? 170.0 : 200.0) || a2 < (prescreen ? 170.0 : 200.0)) {
        return false;
    }

    double tlIn = 0.0, tlHi = 0.0, brHi = 0.0, trHi = 0.0, blHi = 0.0;
    IOS18DiagBevelMetrics(buf, stride, N, 0, &tlIn, &tlHi);
    // Most flat images fail both signatures at the first corner. Preserve
    // the white-tile exception, which does not require a top-left highlight.
    double minPeak = prescreen ? 9.0 : 14.0;
    bool standard = tlHi >= minPeak;
    bool white = tlIn >= (prescreen ? 240.0 : 245.0);
    if (!standard && !white) return false;

    IOS18DiagBevelMetrics(buf, stride, N, 1, NULL, &brHi);
    standard = standard && brHi >= minPeak;
    white = white && brHi >= (prescreen ? 6.0 : 10.0);
    if (!standard && !white) return false;

    IOS18DiagBevelMetrics(buf, stride, N, 2, NULL, &trHi);
    IOS18DiagBevelMetrics(buf, stride, N, 3, NULL, &blHi);

    double minDiag = fmin(tlHi, brHi);
    double maxOffDiag = fmax(trHi, blHi);
    bool sigStd = standard && minDiag > maxOffDiag + (prescreen ? 6.0 : 10.0);

    bool sigWhite = false;
    if (!sigStd && white && brHi > maxOffDiag + (prescreen ? 4.0 : 7.0)) {
        if (prescreen) {
            sigWhite = true;
        } else {
            static const double kEdgeX[5] = { 0.35, 0.425, 0.50, 0.575, 0.65 };
            static const double kRimY[4]  = { 0.996, 0.992, 0.986, 0.980 };
            double botIn = 0.0;
            for (int i = 0; i < 5; i++) {
                double l = 0.0, a = 0.0;
                IOS18SampleNormLumAlpha(buf, stride, N, kEdgeX[i], 0.955, &l, &a);
                botIn += l;
            }
            botIn /= 5.0;
            double botRim = -1e9;
            for (int j = 0; j < 4; j++) {
                double s = 0.0;
                for (int i = 0; i < 5; i++) {
                    double l = 0.0, a = 0.0;
                    IOS18SampleNormLumAlpha(buf, stride, N, kEdgeX[i], kRimY[j], &l, &a);
                    s += l;
                }
                s /= 5.0;
                if (s > botRim) botRim = s;
            }
            if ((botRim - botIn) >= 3.5) {
                sigWhite = true;
            }
        }
    }

    if (outSigStd) *outSigStd = sigStd;
    if (outSigWhite) *outSigWhite = sigWhite;
    if (outTlHi) *outTlHi = tlHi;
    if (outBrHi) *outBrHi = brHi;
    if (outTrHi) *outTrHi = trHi;
    if (outBlHi) *outBlHi = blHi;
    return sigStd || sigWhite;
}

static inline void IOS18ProjectPixel(uint8_t *buf, size_t stride, size_t n, size_t x, size_t y,
                                     double sx, double sy) {
    double b, g, r, a;
    IOS18SampleBilinearBGRA(buf, stride, n, sx, sy, &b, &g, &r, &a);
    uint8_t *dst = buf + y * stride + x * 4;
    dst[0] = IOS18ClampU8(b);
    dst[1] = IOS18ClampU8(g);
    dst[2] = IOS18ClampU8(r);
    dst[3] = IOS18ClampU8(a);
}

// On a straight edge the second coordinate is integral. Interpolate two
// rows and two columns only once per distance from the edge. Endpoints are
// inside the image for the supported 48..512 pixel icons.
static void IOS18ProjectEdges(uint8_t *buf, size_t stride, size_t n, size_t corner,
                              size_t edge, double sample) {
    const size_t from = (size_t)sample;
    const double t = sample - (double)from;
    const uint8_t *a = buf + from * stride;
    const uint8_t *b = a + stride;
    uint8_t *dst = buf + edge * stride;
    for (size_t i = corner * 4; i < (n - corner) * 4; ++i) {
        dst[i] = IOS18ClampU8(IOS18BilinearChannel(a[i], 0, b[i], 0, 1.0 - t, 0, t, 0));
    }
    for (size_t y = corner; y < n - corner; ++y) {
        uint8_t *row = buf + y * stride;
        for (size_t c = 0; c < 4; ++c) {
            row[edge * 4 + c] = IOS18ClampU8(IOS18BilinearChannel(
                row[from * 4 + c], row[(from + 1) * 4 + c], 0, 0, 1.0 - t, t, 0, 0));
        }
    }
}

// Process four mirrored pixels together, working from the edges towards
// the center. In each quadrant a sample moves inward on both axes or stays
// on the same coordinate. Every nonzero bilinear weight therefore reads the
// current pixel or one that has yet to be written. No source copy is needed.
static void IOS18RemoveBevelBGRA(uint8_t *buf, size_t stride, size_t n) {
    if (!buf || n < 48 || n > 512 || stride < 4 * n) return;
    const double center = 0.5 * (double)(n - 1);
    const double inset = 0.026 * (double)n;
    const double radius = 0.205 * (double)n;
    const double halfBox = 0.5 * (double)n - inset - radius;
    const double target = radius - 0.002 * (double)n;
    const size_t corner = (size_t)ceil(center - halfBox);
    for (size_t y = 0; y < corner; ++y) {
        size_t bottom = n - 1 - y;
        double oy = center - (double)y - halfBox;
        for (size_t x = 0; x < corner; ++x) {
            double ox = center - (double)x - halfBox;
            double dist = hypot(ox, oy);
            if (dist <= radius) break;
            double scale = target / dist;
            double mx = halfBox + ox * scale;
            double my = halfBox + oy * scale;
            size_t right = n - 1 - x;
            IOS18ProjectPixel(buf, stride, n, x, y, center - mx, center - my);
            IOS18ProjectPixel(buf, stride, n, right, y, center + mx, center - my);
            IOS18ProjectPixel(buf, stride, n, x, bottom, center - mx, center + my);
            IOS18ProjectPixel(buf, stride, n, right, bottom, center + mx, center + my);
        }
    }
    // Bilinear corner samples can reach one pixel into a straight strip.
    // Finish all corners before touching any of those neighboring pixels.
    for (size_t edge = 0; edge < corner; ++edge) {
        double offset = center - (double)edge - halfBox;
        if (offset <= radius) break;
        double mapped = halfBox + offset * (target / offset);
        IOS18ProjectEdges(buf, stride, n, corner, edge, center - mapped);
        IOS18ProjectEdges(buf, stride, n, corner, n - 1 - edge, center + mapped);
    }
}
