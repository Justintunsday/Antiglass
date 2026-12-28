#pragma once

// AGLayoutMetrics.h — Dynamic layout metric helpers shared across Home Screen,
// Lock Screen, Control Center, Spotlight, and Stock Apps.
// Pure C11 calculations so every layout rule can be verified across simulated iPhone profiles.

#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include "AGDeviceProfile.h"

// iOS 18.5 design constants (distinct from device measurements and build-specific calibrations).
static const double kAGDesignClassicIconCornerRatio = 0.225;
static const double kAGDesignClassicGridIconSide    = 60.0;
static const double kAGDesignClassicGridSideInset   = 31.0;
static const double kAGDesignSearchFieldCorner      = 16.0;
static const double kAGDesignSafariCapsuleCorner    = 12.0;
static const double kAGDesignMusicMiniPlayerHeight  = 64.0;

// Dynamic Phone keypad geometry adapted to portrait screen height and width.
typedef struct {
    double outerCircleDiameter;
    double horizontalPadding;
    double verticalPadding;
    bool shouldOverride;
} AGPhoneKeypadMetrics;

static inline AGPhoneKeypadMetrics AGComputePhoneKeypadMetrics(const AGDeviceMetrics *m,
                                                               double origDiameter,
                                                               double origHPadding,
                                                               double origVPadding) {
    AGPhoneKeypadMetrics out = { origDiameter, origHPadding, origVPadding, false };
    if (!m || !m->isPhone) return out;
    if (m->portraitHeight >= 840.0) {
        if (origDiameter > 0.0 && origDiameter < 70.0) {
            out.outerCircleDiameter = 75.0;
            out.shouldOverride = true;
        }
        if (origHPadding > 0.0 && origHPadding < 5.0) {
            out.horizontalPadding = 13.6;
            out.shouldOverride = true;
        }
        if (origVPadding > 0.0 && origVPadding < 5.0) {
            out.verticalPadding = 7.5;
            out.shouldOverride = true;
        }
    }
    return out;
}

// Compute 1-physical-pixel hairline thickness from active display scale (avoids UIScreen.mainScreen).
static inline double AGHairlineThickness(double displayScale) {
    double scale = (isfinite(displayScale) && displayScale >= 1.0) ? displayScale : 3.0;
    return 1.0 / scale;
}

// Compute iOS 26 dock bloat padding delta in points, pixel-aligned to displayScale.
static inline double AGComputeDockExtraPad(double iconHeight, double displayScale) {
    if (!isfinite(iconHeight) || iconHeight < 48.0 || iconHeight > 90.0) return 0.0;
    double scale = (isfinite(displayScale) && displayScale >= 1.0) ? displayScale : 3.0;
    return round(iconHeight * 0.1 * scale) / scale;
}

// Compute Lock Screen quick-action button diameter (classic iOS 18.5 phone proportions).
static inline double AGComputeQuickActionDiameter(double originalDiameter, bool isPhone, bool prominentVariant) {
    if (!isPhone || !isfinite(originalDiameter)) return originalDiameter;
    if (prominentVariant) {
        if (AGDoubleApproxEqual(originalDiameter, 58.0, 0.5)) return 50.0;
        if (AGDoubleApproxEqual(originalDiameter, 64.0, 0.5)) return 55.0;
    } else {
        if (AGDoubleApproxEqual(originalDiameter, 58.0, 0.5) ||
            AGDoubleApproxEqual(originalDiameter, 63.0, 0.5)) {
            return originalDiameter - 8.0;
        }
    }
    return originalDiameter;
}
