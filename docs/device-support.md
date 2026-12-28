# Device Support & Adaptive Layout

Antiglass targets iPhones capable of running **iOS 26.0 – iOS 27.0.1** in RootHide (`iphoneos-arm64e`) or Rootless (`iphoneos-arm64`) environments.

> **Verification Honesty Note**: Only the `393×852 pt @3×` (`vPhone`, iPhone 16 profile, iOS 26.6.2 / `23G90`) environment has been verified live to date. Other device form factors are supported through dynamic geometry calculations and unit tests in `tools/test_compatibility_and_perf.c`, and still require physical-device verification (see [testing-matrix.md](testing-matrix.md)).

## Dynamic Adaptation Principles

Instead of branching purely on hardware model identifiers, [`tweak/Compatibility/AGDeviceProfile.h`](../tweak/Compatibility/AGDeviceProfile.h) and [`tweak/Compatibility/AGLayoutMetrics.h`](../tweak/Compatibility/AGLayoutMetrics.h) read runtime window, scene, trait collection, safe-area, and display-scale metrics:

1. **iOS 18.5 Design Constants** (preserved): `0.225` continuous icon corner ratio, `60 pt` regular Home Screen icon side, `16 pt` search field corner radius, `12 pt` Safari URL card corner radius, `64 pt` docked Music mini-player height.
2. **Dynamic Device Measurements** (never hardcoded): Active `UIWindowScene` / `UIWindow` bounds, `traitCollection.displayScale`, `safeAreaInsets`, `_displayCornerRadius`, `maximumFramesPerSecond`, `physicalMemory`, orientation (`isLandscape`), and Display Zoom detection.
3. **Build-Specific Calibrations** (scoped strictly): Exact `23G90` `393×852 @3×` portrait Lock Screen clock offsets apply only when portrait dimensions match that calibrated profile; uncalibrated profiles preserve native positioning cleanly.
4. **Virtual Display Corrections** (guarded): Spotlight's `_nativePointsPerMillimeter` fallback triggers only when the reported value is invalid (`< 2.0 pt/mm`), computing the scale-appropriate fallback for both `@2×` and `@3×` phone displays.

## Target iPhone Form Factors

| Form Factor | Example Devices | Logical Portrait Bounds | Scale | Status |
| :--- | :--- | :--- | :--- | :--- |
| Home Button | iPhone SE (2nd / 3rd gen) | `375×667 pt` | `2×` | Untested on hardware (layout math unit-tested) |
| Compact Notch | iPhone 12 mini / 13 mini | `375×812 pt` | `3×` | Untested on hardware (layout math unit-tested) |
| Standard Notch | iPhone 11 (`414×896 @2×`), 12/13/14/16e (`390×844 @3×`) | `390×844` / `414×896 pt` | `2×` / `3×` | Untested on hardware (layout math unit-tested) |
| Large Notch | iPhone 11 Pro Max, 12/13 Pro Max, 14 Plus | `414×896` / `428×926 pt` | `3×` | Untested on hardware (layout math unit-tested) |
| Dynamic Island Standard | iPhone 14 Pro, 15/15 Pro, 16 (`393×852`), 16 Pro / 17 (`402×874`) | `393×852` / `402×874 pt` | `3×` | `393×852 @3×` vPhone Verified (baseline v0.1.1); v0.1.2 pending live re-test |
| Dynamic Island Large | iPhone 14/15 Pro Max, 15/16 Plus (`430×932`), 16/17 Pro Max (`440×956`), iPhone Air | `430×932` / `440×956 pt` | `3×` | Untested on hardware (layout math unit-tested) |

## Accessibility & Dynamic Type

- Embedded Liquid Glass Settings panel uses `UITableViewAutomaticDimension` and dynamically sizes its table footer to accommodate Dynamic Type, Accessibility text sizes, Display Zoom, and long English labels.
- Visual effects respect `UIAccessibilityIsReduceTransparencyEnabled()` and `UIAccessibilityDarkerSystemColorsEnabled()`.
- App launch/close zoom respects `UIAccessibilityIsReduceMotionEnabled()`.
