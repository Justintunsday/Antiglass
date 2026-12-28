# Changelog

All notable changes to **Antiglass** (`com.ios18spec.classicui`) are documented in this file.
Release notes and changelog entries are written in English.

## [v0.1.2 Beta] (`1:0.1.2~beta1`) — 2026-12-28

### Added
- **Compatibility Architecture (`tweak/Compatibility/`)**:
  - `AGSystemVersion.h`: Structured `(major, minor, patch)` version parser and strict range gate limited to **iOS 26.0.0 – 27.0.1** (systems outside this range keep native behavior).
  - `AGDeviceProfile.h` & `AGLayoutMetrics.h`: Adaptive iPhone geometry classification (Home button, notch, Dynamic Island, compact/standard/large displays, Display Zoom, and landscape awareness), replacing hardcoded single-device constants where appropriate.
  - `AGCapabilities.h`: Objective-C runtime class, selector, and ABI method-signature verification (`AGSafeHookInstance`, `AGSafeHookClass`) to prevent mismatched private-API hooks across builds.
  - `AGSafeMode.h`: SpringBoard boot-loop protection distinguishing intentional resprings from consecutive unclean boots, automatically suspending hooks in Safe Mode after 3 consecutive crashes within 180 seconds.
  - `AGLogger.h`: Thread-safe, bounded (512 KiB), rate-limited English structured diagnostic logging (`[Antiglass][LEVEL][Module] Message`), disabled by default with zero disk I/O and no PII/query logging.
  - `AGFeatureRegistry.h`: Per-module runtime status tracking and English compatibility report builder.
- **Performance & Power Architecture (`tweak/Performance/`)**:
  - `AGPerformanceProfile.h`: Adaptive cross-process icon cache budgets scaled by physical RAM, process role (`iconservicesagent`, `SpringBoard`, `Spotlight`, regular apps), performance profile (`Automatic`, `Performance`, `Balanced`, `Efficiency`), Low Power Mode, thermal state, and memory pressure.
  - `AGMemoryManager.h` & `AGPowerManager.h`: Event-driven dispatch memory-pressure, Low Power Mode, and thermal-state monitors with zero polling timers.
- **Settings Enhancements**:
  - Added Compatibility, Performance, and Diagnostics groups across both the Liquid Glass embedded panel and PreferenceLoader (`Automatic Adaptation`, `Safe Mode Protection`, `Compatibility Report`, `Clear Safe Mode State`, `Performance Profile`, `Follow Low Power Mode`, `Adaptive Cache Budget`, `Release Unused Caches`, `Export Diagnostic Report`, `Clear Diagnostic Logs`, `Reset Compatibility Settings`), preserving all 22 existing keys and defaults with 100% English and Simplified Chinese localization.
  - Added per-app bundle exclusion list support (`excludedBundleIDs`) for third-party applications.
- **Automated Regression Suite**:
  - Added `tools/test_compatibility_and_perf.c` and `tools/test_settings_schema.py`, and expanded `tools/test_icon_prefs.m` and `tools/test_icon_cache.m`.
- **Documentation**:
  - Added `CHANGELOG.md`, `ROADMAP.md`, and `docs/{compatibility,device-support,performance,known-issues,testing-matrix,troubleshooting}.md`.

### Fixed
- **Spotlight Hardening (`tweak/Spotlight.x`)**:
  - Made `IOS18InitSpotlightSearch` idempotent, added layout re-entry guards, deferred sibling view-hierarchy reordering out of synchronous `layoutSubviews`, restored suggestion-icon transforms on runtime disable, and generalized virtual-display `_nativePointsPerMillimeter` normalization beyond `1179×2556`.
  - Note: The pre-existing `vPhone` dictionary-lookup crash root cause remains **Unconfirmed** without a crash log; no system search or dictionary functionality was disabled.
- **Enable / Disable / Recovery Lifecycle (`tweak/Tweak.x`, `tweak/IconServicesTweak.m`, module initializers)**:
  - Made all `IOS18Init*` and `AGInstallGlassSettings` entry points idempotent via `dispatch_once` / atomic guards.
  - Kept Darwin preference listeners active in processes launched with features disabled so runtime re-enable installs hooks cleanly.
  - Fixed `IOS18IsIconServicesAgentActive()` and `kIOS18AgentActiveNotify` state synchronization in `iconservicesagent`, and ensured cache purge honors agent restart even when the cache directory is unreadable.
  - Restored Apple Music mini-player visibility and child safe-area insets when disabled at runtime.
- **Icon Mirror & Cache Synchronization (`tweak/IconMirror.h`, `tweak/IconIndex.h`, `tweak/IconServicesTweak.m`, `tweak/layout/DEBIAN/postinst`)**:
  - Added incremental Light and Dark PNG mirroring with deletion pruning, nanosecond mtime comparison (detecting same-size content edits), PNG header validation, `EACCES` mirror preservation, and corrupt-PNG fallback to native system icons.
  - Upgraded `IOS18ClassicIconIndex` signatures to hash per-file stat metadata across both Light and Dark icon directories so in-place icon replacements accurately invalidate `com.apple.IconsCache`.
- **Unified Settings Persistence & Dynamic Layout (`tweak/Prefs.h`, `tweak/SettingsPanel.m`, `tweak/prefs/AntiglassRootListController.m`)**:
  - Unified validated preference loading, corruption recovery, atomic saving, and reset across both settings panels.
  - Fixed PreferenceLoader ignoring disk write failures (now displays an error alert and reverts the switch state without updating internal state or posting change notifications).
  - Reloaded preferences in `viewWillAppear:` in both panels to prevent stale cross-panel overwrites.
  - Replaced the fixed `220 pt` height in the Liquid Glass embedded panel with dynamic `UITableViewAutomaticDimension` layout supporting Dynamic Type, Display Zoom, and small screens.
- **Repository Hygiene**:
  - Updated legacy `ios18-ui-restoration-spec` references in primary documentation to `Justintunsday/Antiglass` while retaining `com.ios18spec.classicui` and existing preference/notification identifiers for seamless upgrades.

## [v0.1.1 Beta 1] (`1:0.1.1~beta1` / `1:0.1.1~beta1+lang1`)

- Reduced temporary icon buffers (in-place bevel projection), avoided icon cache rebuilds on unrelated settings changes, and added atomic UI feature-mask reads.
- Updated Spotlight keyboard transitions, search-field layering, and suggestion row geometry.
- Added English and Simplified Chinese localization to both settings panels (`+lang1`) and fixed Rootless `/var/jb` prefix duplication.
