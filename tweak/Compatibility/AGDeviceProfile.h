#pragma once

// AGDeviceProfile.h — Adaptive iPhone device geometry, form-factor classification,
// and dynamic layout metric calculations.
// Pure C11 calculations (unit-testable across all iPhone profiles) + optional UIKit reader.

#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum : uint8_t {
    AGFormFactorUnknown       = 0,
    AGFormFactorHomeButton    = 1, // SE 2 / SE 3 (375x667 @2x)
    AGFormFactorNotchCompact  = 2, // 12 mini / 13 mini (375x812 @3x)
    AGFormFactorNotchStandard = 3, // 11 (414x896 @2x), 12/13/14/16e (390x844 @3x)
    AGFormFactorNotchLarge    = 4, // 11 Pro Max (414x896 @3x), 12/13 Pro Max / 14 Plus (428x926 @3x)
    AGFormFactorIslandStd     = 5, // 14 Pro / 15 / 15 Pro / 16 (393x852 @3x), 16 Pro / 17 (402x874 @3x)
    AGFormFactorIslandLarge   = 6, // 14/15 Pro Max / 15/16 Plus (430x932 @3x), 16 Pro Max / 17 Pro Max (440x956 @3x), Air
} AGDeviceFormFactor;

typedef struct {
    double portraitWidth;       // Logical portrait width in pt (min(w, h))
    double portraitHeight;      // Logical portrait height in pt (max(w, h))
    double currentWidth;        // Current orientation width in pt
    double currentHeight;       // Current orientation height in pt
    double displayScale;        // Effective point-to-pixel scale (2.0 or 3.0)
    double nativeScale;         // Physical native scale
    double nativeWidthPx;       // Native portrait pixel width
    double nativeHeightPx;      // Native portrait pixel height
    double safeTop;             // Safe area top inset in pt
    double safeBottom;          // Safe area bottom inset in pt
    double displayCornerRadius; // Screen corner radius in pt (0 for Home button)
    uint64_t physicalMemory;    // Device RAM in bytes
    int32_t maxRefreshRateHz;   // 60 or 120
    bool isPhone;
    bool isLandscape;
    bool isDisplayZoomed;
} AGDeviceMetrics;

static inline bool AGDoubleApproxEqual(double a, double b, double tol) {
    return isfinite(a) && isfinite(b) && fabs(a - b) <= tol;
}

static inline AGDeviceFormFactor AGClassifyDeviceFormFactor(const AGDeviceMetrics *m) {
    if (!m || !m->isPhone || m->portraitWidth <= 0.0 || m->portraitHeight <= 0.0) {
        return AGFormFactorUnknown;
    }
    if (m->safeBottom < 1.0 && m->displayCornerRadius < 1.0 && m->portraitHeight <= 740.0) {
        return AGFormFactorHomeButton;
    }
    if (m->safeTop >= 52.0 || m->portraitHeight >= 850.0) {
        if (m->portraitWidth >= 420.0 || m->portraitHeight >= 910.0) {
            return (m->safeTop >= 52.0 || m->portraitHeight >= 930.0)
                ? AGFormFactorIslandLarge
                : AGFormFactorNotchLarge;
        }
        return (m->safeTop >= 52.0 || m->portraitHeight >= 850.0)
            ? AGFormFactorIslandStd
            : AGFormFactorNotchStandard;
    }
    if (m->portraitWidth <= 376.0 && m->portraitHeight >= 780.0) {
        return AGFormFactorNotchCompact;
    }
    if (m->portraitWidth >= 412.0 && m->portraitHeight >= 890.0) {
        return (m->displayScale >= 2.5) ? AGFormFactorNotchLarge : AGFormFactorNotchStandard;
    }
    return AGFormFactorNotchStandard;
}

// Compute UIScreen -screenSizeCategory fallback when MobileGestalt returns 0 (e.g., virtual/unmapped devices).
static inline int64_t AGComputeScreenSizeCategoryFallback(const AGDeviceMetrics *m, int64_t orig) {
    if (orig != 0 || !m || !m->isPhone) return orig;
    double maxPt = m->portraitHeight;
    if (maxPt >= 920.0 && maxPt <= 980.0) return 10; // Plus / Pro Max (428x926, 430x932, 440x956)
    if (maxPt >= 850.0 && maxPt <= 890.0) return 5;  // 393x852 / 402x874
    if (maxPt >= 840.0 && maxPt < 850.0)  return 5;  // 390x844
    if (maxPt >= 800.0 && maxPt < 840.0)  return 4;  // 375x812 (mini / Display Zoom)
    if (maxPt >= 660.0 && maxPt <= 740.0) return 2;  // 375x667 (SE 2 / SE 3)
    return orig;
}

// Compute PHUIConfiguration +screenSize fallback when Phone returns 0.
static inline uint64_t AGComputePhoneScreenSizeFallback(const AGDeviceMetrics *m, uint64_t orig) {
    if (orig != 0 || !m || !m->isPhone) return orig;
    double maxPx = m->nativeHeightPx;
    double maxPt = m->portraitHeight;
    if (AGDoubleApproxEqual(maxPx, 2556.0, 16.0) || AGDoubleApproxEqual(maxPx, 2622.0, 16.0) ||
        (maxPt >= 850.0 && maxPt <= 880.0)) {
        return 12;
    }
    if (AGDoubleApproxEqual(maxPx, 2796.0, 16.0) || AGDoubleApproxEqual(maxPx, 2868.0, 16.0) ||
        (maxPt >= 920.0 && maxPt <= 980.0)) {
        return 14;
    }
    if (AGDoubleApproxEqual(maxPx, 2532.0, 16.0) || (maxPt >= 840.0 && maxPt < 850.0)) {
        return 12;
    }
    if (maxPt >= 800.0 && maxPt < 840.0) {
        return 10;
    }
    return orig;
}

// Normalize invalid low _nativePointsPerMillimeter reported by virtual display profiles (< 2.0 pt/mm).
// Real iPhones report ~6.03 pt/mm (@3x ~460 PPI) or ~6.42 pt/mm (@2x ~326 PPI).
static inline double AGComputeNativePointsPerMillimeterFallback(double reported, double nativeScale, bool isPhone) {
    if (!isPhone || !isfinite(reported) || reported >= 2.0 || !isfinite(nativeScale) || nativeScale < 1.5) {
        return reported;
    }
    double ppi = (nativeScale >= 2.5) ? 460.0 : 326.0;
    return ppi / (nativeScale * 25.4);
}

// Portrait Lock Screen clock font size calibration (exact verified values for 393x852 & 430x932;
// returns 0.0 for landscape or uncalibrated profiles so native system sizing is preserved safely).
static inline double AGTargetPortraitClockFontSize(const AGDeviceMetrics *m) {
    if (!m || !m->isPhone || m->isLandscape) return 0.0;
    if (AGDoubleApproxEqual(m->portraitWidth, 393.0, 1.0) &&
        AGDoubleApproxEqual(m->portraitHeight, 852.0, 1.0) &&
        AGDoubleApproxEqual(m->displayScale, 3.0, 0.1)) {
        return 100.0;
    }
    if (AGDoubleApproxEqual(m->portraitWidth, 430.0, 1.0) &&
        AGDoubleApproxEqual(m->portraitHeight, 932.0, 1.0)) {
        return 108.0;
    }
    return 0.0;
}

// Control Center expanded slider continuous corner radius across all iPhone widths and scales.
static inline double AGComputeExpandedSliderCornerRadius(const AGDeviceMetrics *m, double originalRadius) {
    if (!m || !m->isPhone || !isfinite(originalRadius) || originalRadius < 60.0) {
        return originalRadius;
    }
    double width = m->portraitWidth;
    double scale = (isfinite(m->displayScale) && m->displayScale >= 1.0) ? m->displayScale : 3.0;
    if (width >= 428.0) return 46.0;
    if (width >= 414.0) return (scale >= 2.5) ? 45.0 : 42.0;
    if (width >= 393.0) return 40.0;
    if (width >= 390.0) return 42.0;
    if (width >= 375.0) return (scale >= 2.5) ? 41.0 : 38.0;
    return 34.0;
}

// Dynamic Dock corner radius calculation for both Home-button and full-screen iPhones.
static inline double AGComputeDockCornerRadius(double bgWidth,
                                               double bgHeight,
                                               double originalRadius,
                                               double displayCornerRadius,
                                               double leftInset,
                                               double rightInset,
                                               double bottomInset,
                                               double displayScale,
                                               bool isPortraitPhone) {
    double maxHalf = (isfinite(bgHeight) && bgHeight > 2.0) ? (bgHeight * 0.5) : 49.0;
    double radius = (isfinite(originalRadius) && originalRadius > 8.0) ? fmin(maxHalf, originalRadius) : 0.0;
    double scale = (isfinite(displayScale) && displayScale >= 1.0) ? displayScale : 3.0;

    if (radius <= 0.0 && isPortraitPhone && bgWidth >= 2.0 * bgHeight) {
        if (isfinite(displayCornerRadius) && displayCornerRadius > 0.0 &&
            leftInset >= 0.0 && rightInset >= 0.0 && bottomInset >= 0.0 &&
            fabs(leftInset - rightInset) <= 1.0 && leftInset <= 40.0 &&
            displayCornerRadius > bottomInset) {
            double inset = ((leftInset + rightInset) * 0.5 + bottomInset) * 0.5;
            double optAdj = (displayCornerRadius >= 44.0) ? -2.0 : 0.0;
            radius = fmin(maxHalf, round((displayCornerRadius - inset + optAdj) * scale) / scale);
        } else if (displayCornerRadius <= 0.0) {
            // Home-button iPhones (SE 2 / SE 3) use classic full-width or ~24-31pt rounded dock.
            radius = fmin(maxHalf, 28.0);
        }
    }
    if (!isfinite(radius) || radius <= 0.0) {
        radius = fmin(maxHalf, 41.0);
    }
    return radius;
}

static inline const char *AGFormFactorName(AGDeviceFormFactor ff) {
    switch (ff) {
        case AGFormFactorHomeButton:    return "HomeButton";
        case AGFormFactorNotchCompact:  return "NotchCompact";
        case AGFormFactorNotchStandard: return "NotchStandard";
        case AGFormFactorNotchLarge:    return "NotchLarge";
        case AGFormFactorIslandStd:     return "DynamicIslandStandard";
        case AGFormFactorIslandLarge:   return "DynamicIslandLarge";
        case AGFormFactorUnknown:
        default:                        return "Unknown";
    }
}

#if defined(__OBJC__) && !defined(AG_HEADLESS)
#import <UIKit/UIKit.h>

@protocol AGScreenDisplayGeometry <NSObject>
@optional
- (CGFloat)_displayCornerRadius;
@end

static inline UIWindowScene *AGActiveWindowScene(void) {
    if (![NSThread isMainThread]) return nil;
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return nil;
    UIWindowScene *fallback = nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!fallback) fallback = ws;
    }
    return fallback;
}

static inline UIScreen *AGScreenForView(UIView *view) {
    if (view.window.windowScene.screen) return view.window.windowScene.screen;
    UIWindowScene *ws = AGActiveWindowScene();
    if (ws.screen) return ws.screen;
    return [NSThread isMainThread] ? UIScreen.mainScreen : nil;
}

static inline CGFloat AGDisplayScaleForView(UIView *view) {
    if (view && view.traitCollection.displayScale >= 1.0) {
        return view.traitCollection.displayScale;
    }
    UIScreen *scr = AGScreenForView(view);
    if (scr && scr.scale >= 1.0) return scr.scale;
    return 3.0;
}

static inline AGDeviceMetrics AGCurrentDeviceMetricsForView(UIView *view) {
    AGDeviceMetrics m;
    memset(&m, 0, sizeof(m));
    m.physicalMemory = [[NSProcessInfo processInfo] physicalMemory];
    m.displayScale = 3.0;
    m.nativeScale = 3.0;
    m.maxRefreshRateHz = 60;

    if (![NSThread isMainThread]) {
        m.isPhone = YES;
        return m;
    }

    UIWindow *win = view.window;
    UIWindowScene *ws = win.windowScene ?: AGActiveWindowScene();
    UIScreen *scr = ws.screen ?: UIScreen.mainScreen;

    UIUserInterfaceIdiom idiom = view ? view.traitCollection.userInterfaceIdiom : UIDevice.currentDevice.userInterfaceIdiom;
    if (idiom == UIUserInterfaceIdiomUnspecified) {
        idiom = scr ? scr.traitCollection.userInterfaceIdiom : UIDevice.currentDevice.userInterfaceIdiom;
    }
    m.isPhone = (idiom == UIUserInterfaceIdiomPhone);

    CGRect bounds = win ? win.bounds : (scr ? scr.bounds : CGRectZero);
    m.currentWidth = bounds.size.width;
    m.currentHeight = bounds.size.height;
    m.portraitWidth = MIN(bounds.size.width, bounds.size.height);
    m.portraitHeight = MAX(bounds.size.width, bounds.size.height);
    m.isLandscape = (bounds.size.width > bounds.size.height + 1.0);

    if (scr) {
        m.displayScale = (scr.scale >= 1.0) ? scr.scale : 3.0;
        m.nativeScale = (scr.nativeScale >= 1.0) ? scr.nativeScale : m.displayScale;
        CGSize nb = scr.nativeBounds.size;
        m.nativeWidthPx = MIN(nb.width, nb.height);
        m.nativeHeightPx = MAX(nb.width, nb.height);
        m.isDisplayZoomed = (m.nativeScale > m.displayScale + 0.05) ||
                            (m.portraitWidth > 0.0 && fabs(m.nativeWidthPx / m.nativeScale - m.portraitWidth) > 2.0);
        if ([scr respondsToSelector:@selector(_displayCornerRadius)]) {
            CGFloat cr = [(id<AGScreenDisplayGeometry>)scr _displayCornerRadius];
            if (isfinite(cr) && cr > 0.0) m.displayCornerRadius = cr;
        }
        if ([scr respondsToSelector:@selector(maximumFramesPerSecond)]) {
            NSInteger fps = scr.maximumFramesPerSecond;
            if (fps > 0) m.maxRefreshRateHz = (int32_t)fps;
        }
    }

    UIWindow *insetWin = win ?: ws.windows.firstObject;
    if (insetWin) {
        UIEdgeInsets sa = insetWin.safeAreaInsets;
        m.safeTop = sa.top;
        m.safeBottom = sa.bottom;
    }
    return m;
}
#endif /* __OBJC__ && !AG_HEADLESS */
