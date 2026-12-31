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

## Offline icon-path performance follow-up

- Cache budgets are now computed at initialization and on existing preference,
  memory-pressure, low-power, and thermal events. A warm image-cache lookup reads
  the previously computed budget under the existing lock. RAM is sampled once;
  unchanged budget values do not reset `NSCache` limits. The initial power state
  is reconciled before hooks are installed. The actual cache limits, invalidation,
  rendering, and memory-pressure eviction policy are unchanged.
- Mask bounds still use alpha >= 9. After the original zero-byte fast path,
  eight below-threshold nonzero bytes can be skipped together; row padding
  is never read. Tests exhaust all 256 alpha values in all eight byte lanes,
  compare against a full scan, and cover unaligned, padded, random, and faint
  masks.
- Reproduce the synthetic CPU benchmark on a host (no iPhone or VM needed):
  `cc -std=c11 -O2 -Wall -Wextra -Werror tools/test_icon_mask.c -o /tmp/ag-mask && /tmp/ag-mask --bench`.
  It compares the prior edge scan and the current one for ordinary transparent
  and alpha-8 halo margins. On the Linux development host, a five-run
  alternating 2,000-scan benchmark measured median speedups of about 3.0x
  (180 px), 4.1x (512 px), and 4.1x (1024 px) for the synthetic faint margin
  case; ordinary zero margins were approximately unchanged. These are C
  algorithm measurements, not end-to-end iOS render, energy or FPS measurements.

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

## 复用图标堆栈的绘制信息

每份 CSI 索引在首次绘制时创建独立的 NSCache。只查询堆栈或外观时无需分配这个缓存。用索引内序号和生效的外观 ID 区分图层列表、渐变。按需复用完整的图层解析结果、跳过高光层的决定，以及已构建的渐变。背景和遮罩分别从原始端点计算自己的绘制坐标。当前尺寸、位图、绘图上下文、透明度与混合顺序仍在每次绘制时处理。

缓存的建议上限为 64 项和 1024 个成本单位。每个子图层计 1 单位，每个渐变计 16 单位，单位不代表字节。单节点超过 128 个引用时走直接解析。索引管理缓存，子节点之间不互相持有，异常循环仍受原递归深度限制。缓存可被系统驱逐。外观或资源变化沿用原有刷新机制，在下次查询时换代，正在绘制的请求可完成本次读取。

在 macOS 仓库根目录可以用以下命令复现。夹具不需要 UIKit、已安装的主题或用户图标。

~~~sh
tmp=$(mktemp -d)
clang -Werror -O2 -fobjc-arc -fblocks -framework Foundation -framework CoreGraphics \
  -Itweak tools/test_stack_plans.m -o "$tmp/stack"
"$tmp/stack" "$tmp/current.bgra"
~~~

针对 PR #6 的持续集成任务还用基线头文件独立编译同一夹具，对照三个外观和八种尺寸的所有有效 BGRA 字节。测试覆盖嵌套组、背景与遮罩共用渐变、自动渐变、高光跳过、缺失引用、循环、缓存驱逐、并发绘制和换代。120 次绘制统计实际键比较和渐变构建调用，另有五轮各 600 次完整绘制的主机 CPU 计时。共享主机的计时只用于观察，不作为通过阈值。合成样本不代表系统目录分布、真机命中率、功耗、帧率或 SnowBoard 运行结果。
