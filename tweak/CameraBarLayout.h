#pragma once
#include <math.h>
#include <stdbool.h>

// Coordinates are in the full-screen viewfinder's bounds, in points.
// Leave the native shutter and both bottom corner buttons available.
typedef struct {
    double x, y, width, height;
} AGCameraRect;

typedef struct {
    AGCameraRect dial;
    AGCameraRect coveredSwitch;
} AGCameraLayout;

// 23G90 reports the entire centered shutter row (325 x 80 on D47).
// Normalize only a symmetric row with narrow equal side insets.
static inline AGCameraRect AGCameraShutterBounds(AGCameraRect row, double width) {
    if (row.width >= width * .70 && row.height >= 48 && row.height <= 100 &&
        row.x >= 20 && row.x <= 52 && fabs(width - 2 * row.x - row.width) <= 1) {
        row.x += (row.width - row.height) / 2;
        row.width = row.height;
    }
    return row;
}

static inline AGCameraLayout AGCameraBarLayout(double width, double height, double bottom,
                                              AGCameraRect shutter, double zoomBottom) {
    AGCameraLayout off = {0};
    if (!isfinite(width) || !isfinite(height) || !isfinite(bottom) ||
        !isfinite(shutter.x) || !isfinite(shutter.y) ||
        !isfinite(shutter.width) || !isfinite(shutter.height) || !isfinite(zoomBottom) ||
        width < 360 || width > 460 || height < 1.95 * width || height > 2.3 * width ||
        bottom < 0 || bottom > 50 || shutter.width < 48 || shutter.width > 100 ||
        shutter.height < 48 || shutter.height > 100 ||
        fabs(shutter.x + shutter.width / 2 - width / 2) > 10 ||
        shutter.y < 0.68 * height || zoomBottom < 0 ||
        zoomBottom > shutter.y + shutter.height) return off;

    double side = floor(width * 0.19);
    double top = fmax(ceil(shutter.y + shutter.height + 3), height - bottom - 58);
    double available = height - bottom - top;
    if (available < 44) return off;
    AGCameraRect lower = {side, top, width - 2 * side, available};
    double y = floor(shutter.y) - 46;
    if (zoomBottom > 0 && zoomBottom + 2 <= y) {
        return (AGCameraLayout){{0, y, width, 44}, lower};
    }
    // Crowded previews keep the dial between the native side buttons.
    return (AGCameraLayout){.dial = lower};
}

// Keep the contracted lens buttons clear of the 44 pt mode strip. CameraUI
// positions them from this baseline, independently of its expanded zoom dial.
static inline double AGCameraZoomReference(double original, AGCameraRect shutter) {
    double limit = floor(shutter.y) - 48;
    if (!isfinite(original) || !isfinite(limit) || limit <= 0 ||
        original <= limit || original > shutter.y) return original;
    return limit;
}

static inline double AGCameraClearZoomEdge(AGCameraRect shutter) {
    double limit = floor(shutter.y) - 48;
    return isfinite(limit) && limit > 0 ? limit : 0;
}

typedef struct {
    AGCameraRect thumbnail, flip, coveredRow;
} AGCameraCorners;

// Only replace the lower row if its thumbnail is actually at the expected
// corner. A full-width source view or a different chrome layout is ambiguous.
static inline AGCameraCorners AGCameraCornerLayout(AGCameraLayout layout, AGCameraRect shutter,
                                                   AGCameraRect nativeThumbnail, double width,
                                                   double height, double bottom) {
    AGCameraCorners off = {0};
    AGCameraRect t = nativeThumbnail;
    if (layout.coveredSwitch.width <= 0 || layout.dial.width != width ||
        !isfinite(t.x) || !isfinite(t.y) || !isfinite(t.width) || !isfinite(t.height) ||
        !isfinite(width) || !isfinite(height) || !isfinite(bottom) ||
        t.x < 0 || t.width < 28 || t.width > 64 || t.height < 28 || t.height > 64 ||
        fabs(t.width - t.height) > 4 || t.x + t.width > layout.coveredSwitch.x + 16 ||
        t.y < shutter.y + shutter.height + 2 || t.y + t.height > height - bottom + 6 ||
        t.y > layout.coveredSwitch.y + layout.coveredSwitch.height / 2 ||
        t.y + t.height < layout.coveredSwitch.y) return off;
    double y = round(shutter.y + shutter.height / 2) - 24;
    double inset = round(width * 0.107) - 24;
    double top = fmin(layout.coveredSwitch.y, floor(t.y) - 1);
    double edge = fmin(height, fmax(height - bottom + 6, ceil(t.y + t.height) + 1));
    if (y <= layout.dial.y + layout.dial.height || y + 48 >= top ||
        inset < 8 || inset + 48 > shutter.x - 8 ||
        width - inset - 48 < shutter.x + shutter.width + 8 || top >= edge) return off;
    return (AGCameraCorners){{inset, y, 48, 48}, {width - inset - 48, y, 48, 48},
                             {0, top, width, edge - top}};
}
