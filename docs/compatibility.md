# System Compatibility Policy & Architecture

## Strict Supported OS Range

- **Minimum Supported Version**: `iOS 26.0` (`26.0.0`)
- **Maximum Supported Version**: `iOS 27.0.1` (`27.0.1`)
- **Platform**: iPhone (`UIUserInterfaceIdiomPhone`) on `arm64` / `arm64e` (RootHide and Rootless)

Systems **outside** `[26.0.0, 27.0.1]` (iOS 25 and earlier, iOS 27.0.2+, iPadOS, macOS, visionOS, watchOS) are explicitly out of scope. On unsupported OS versions, both `IOS18ClassicUI.dylib` and `IOS18ClassicIcons.dylib` skip UI and icon hooks and preserve native system behavior (the Settings panel remains accessible in Preferences for inspection or removal).

## Structured Version Comparison

Version checks in [`tweak/Compatibility/AGSystemVersion.h`](../tweak/Compatibility/AGSystemVersion.h) strictly compare structured integer tuples `(major, minor, patch)`. Floating-point or lexicographical string comparisons are forbidden.

| Support Tier | Criteria | Runtime Policy |
| :--- | :--- | :--- |
| **Verified** | iOS `26.6.2` build `23G90` (`vPhone`) | Full verified hook set |
| **Compatible** | Other iOS `26.6.x` builds | Full hook set guarded by runtime ABI checks |
| **Unverified** | iOS `26.0.x`–`26.5.x`, `26.7+`, `27.0`, `27.0.1` | Conservative mode: keep safe hooks and rely on runtime class/selector/ABI signature checks; fall back to native behavior whenever an interface differs |
| **Unsupported** | `< 26.0.0` or `> 27.0.1` | Hooks not installed; native system behavior preserved |

## Runtime Capability & ABI Verification

[`tweak/Compatibility/AGCapabilities.h`](../tweak/Compatibility/AGCapabilities.h) validates:
- Class existence (`NSClassFromString`)
- Instance and class method presence (`class_getInstanceMethod` / `class_getClassMethod`)
- Exact argument count (`method_getNumberOfArguments`)
- Structural return and parameter type encoding compatibility (`AGMethodMatchesSignature`)

Multi-argument private hooks in `IconServices`, `CoreUI`, `IconRendering`, and `PosterKit` skip installation rather than calling a mismatched `IMP`.

## Per-Module Independent Degradation

[`tweak/Compatibility/AGFeatureRegistry.h`](../tweak/Compatibility/AGFeatureRegistry.h) tracks each subsystem independently (`Active`, `Degraded`, `Incompatible`, `SafeModeSuspended`, `Disabled`) so an unavailable class in one subsystem (such as Spotlight or PosterBoard) does not break other subsystems.

## Upgrade Compatibility

Upgrading from `v0.1.1` (`1:0.1.1~beta1` or `1:0.1.1~beta1+lang1`) to `v0.1.2 Beta` (`1:0.1.2~beta1`) preserves:
- Package ID (`com.ios18spec.classicui`)
- Preference domain and canonical/mirror paths
- All 22 existing user switches and defaults
- All existing Darwin notification names
