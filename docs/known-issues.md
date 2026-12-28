# Known Issues & Limitations

## 1. Spotlight Dictionary Lookup Crash on `vPhone` (P0 — Root Cause Unconfirmed)

- **Symptom**: On the `vPhone` (`iOS 26.6.2 / 23G90`) test VM, typing in Spotlight can crash during dictionary lookup.
- **Observation**: The same crash was reproduced prior to Antiglass search-field modifications.
- **Root Cause Status**: **Unconfirmed** (no crash log `.ips`/`.crash` is available in this repository yet).
- **v0.1.2 Beta Mitigations**:
  - Made `IOS18InitSpotlightSearch` idempotent.
  - Added layout re-entry guards (`tAGInSpotlightLayout`).
  - Deferred sibling view z-order adjustments (`AGScheduleKeepFieldVisible`) out of synchronous `layoutSubviews` enumeration.
  - Added runtime disable cleanup for suggestion cell transforms.
  - Generalized `_nativePointsPerMillimeter` fallback across phone display scales.
  - Preserved all native Spotlight search, dictionary lookup, and input method functionality (never masked via disabling system search).
- **Required Next Step**: Collect an actual `.ips` crash report on `vPhone` across the A/B matrix (disabled, Global Compat only, Spotlight UI only, Icons only, all enabled; Chinese/English/Emoji IME; Dark/Light toggle) to confirm whether the crash is VM/OS-intrinsic or hook-related.

## 2. Linux Cross-Build `arm64e` ABI Subtype vs macOS Xcode CI

- Local Linux Theos builds using the legacy `clang-11` Linux iOS toolchain emit `arm64e` Mach-O CPU subtype `0x00000002` (ABI v0), whereas modern iOS 26/27 `arm64e` systems require `0x80000002` (ABI v2).
- **Always** produce installable release `.deb` packages via the GitHub Actions `macos-15` Xcode workflow ([`.github/workflows/build-tweak.yml`](../.github/workflows/build-tweak.yml)), which enforces `0x80000002` verification on every binary.

## 3. Unverified OS Versions & Physical Hardware

- Only `iOS 26.6.2 (23G90)` on `vPhone` (`393×852 @3×`) has live visual verification (from v0.1.1 baseline).
- `iOS 26.0`–`26.5.x`, `26.7+`, `27.0`, `27.0.1`, and physical iPhones (SE, mini, Plus, Pro Max, iPhone 17/Air) currently rely on the compatibility architecture, runtime ABI checks, and automated unit tests, and are marked `Untested` until live verification is performed.

## 4. Classic System Icon Assets Not Bundled

- For legal and copyright compliance, Apple system app icon PNGs are **not** included in this repository or `.deb` packages.
- Users supplying their own legally obtained PNG assets must place them in `/var/mobile/Library/IOS18Icons/` (and `/var/mobile/Library/IOS18Icons/dark/` for Dark Mode). Without user-supplied PNGs, third-party de-glassing, `.iconstack` flattening, bevel stripping, `0.225` geometry, and all UI material restorations continue to work normally while system icons fall back to system assets.

## 5. Processes Requiring Restart for Full Effect

- While v0.1.2 Beta supports runtime toggle recovery and lazy hook installation, `UIDesignRequiresCompatibility` (`CFBundle`/`NSBundle`), `_os_feature_enabled_impl` early boot checks, and `iconservicesagent` shared-cache changes require tapping **Apply Changes and Respring** (for SpringBoard / icons) or closing and reopening affected apps from the App Switcher to take full effect.
