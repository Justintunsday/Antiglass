# Performance, Memory & Power Optimization

## Design Principles

- **Zero Idle Timers**: No recurring background timers or polling loops. All cache trimming, power-mode adaptation, and preference reloads are strictly event-driven (`notify_register_dispatch`, `DISPATCH_SOURCE_TYPE_MEMORYPRESSURE`, `NSProcessInfoPowerStateDidChangeNotification`, `NSProcessInfoThermalStateDidChangeNotification`).
- **Zero Default Diagnostic Disk Writes**: Diagnostic logging defaults to OFF. The `AGLogInfo`/`AGLogWarn`/`AGLogError` macros check the atomic feature bitmask before formatting strings.
- **Single Atomic Feature-Gate Read**: Hot UI hooks check a single relaxed atomic load (`IOS18RuntimeFeatureMask()`) with zero disk or preference I/O.
- **Native Refresh Rate Preservation**: Antiglass never forces or locks display frame rates; ProMotion adaptive refresh behavior remains intact.

## Adaptive Cross-Process Cache Budgets

In v0.1.1, every injected process could allocate up to `16 MiB` for `sDecodedPNGs` and `16 MiB` for `sLocalImages` (up to `32 MiB` per process).
In **v0.1.2 Beta**, [`tweak/Performance/AGPerformanceProfile.h`](../tweak/Performance/AGPerformanceProfile.h) scales `NSCache` cost and count limits dynamically based on:

1. **Process Role**:
   - `iconservicesagent`: higher decoded PNG budget (`12 MiB` baseline), lower local-render budget (`4 MiB`).
   - `SpringBoard`: balanced (`10 MiB` PNG / `12 MiB` local).
   - `Spotlight`: moderate (`6 MiB` PNG / `8 MiB` local).
   - Regular third-party apps: compact (`4 MiB` PNG / `4 MiB` local) to minimize cumulative cross-process memory footprint.
2. **Physical RAM**: Devices with `<= 4 GiB` RAM scale budgets to ~66%; devices with `>= 8 GiB` RAM scale to ~125% (capped at `16 MiB` per cache).
3. **Performance Profile**: `Automatic` / `Performance` / `Balanced` / `Efficiency`.
4. **Power, Thermal & Memory Pressure**:
   - Low Power Mode (when `Follow Low Power Mode` is enabled), `Serious`/`Critical` thermal state, or `Warning` memory pressure halves cache budgets and evicts rebuildable SpringBoard clock caches.
   - `Critical` memory pressure drops budgets to `1 MiB` and flushes decoded/local caches immediately.

## On-Device Benchmarking Protocol (Required Before Stable)

No physical-device battery or frame-time measurements have been collected for `v0.1.2 Beta` yet. Never extrapolate synthetic host benchmarks into battery claims.

To evaluate real performance impact, compare three configurations on identical hardware, OS build, screen brightness, refresh rate, and network state (diagnostic logging OFF; separate cold-start vs warm-cache runs):

1. Stock iOS (tweak disabled via `ios18spec.disable` or uninstalled)
2. Antiglass `v0.1.1 Beta 1`
3. Antiglass `v0.1.2 Beta`

Record via Xcode Instruments (`Time Profiler`, `Allocations`, `Core Animation`, `Energy Log`, `Disk I/O`):
- CPU & GPU utilization
- Memory footprint & peak memory across `SpringBoard`, `iconservicesagent`, `Spotlight`, `Safari`, and `Music`
- Frame time & dropped frames (Home Screen scroll, folder open/close, App Library, Control Center, Spotlight)
- Wakeups, disk I/O, thermal state, and launch latency (SpringBoard & apps)
- Target energy delta in standard mixed usage: `<= 3%` (unverified until physical-device testing).
