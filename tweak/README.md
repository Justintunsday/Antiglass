# antiglass

当前预发布版为 [v0.1.1 Beta 1](https://github.com/Justintunsday/ios18-ui-restoration-spec/releases/tag/v0.1.1)（Debian `1:0.1.1~beta1`）。包管理器显示名称为 `antiglass`，包标识为 `com.ios18spec.classicui`。同时维护 RootHide（`iphoneos-arm64e`）和 Rootless（`iphoneos-arm64`）两种安装包。

在 **设置 → 显示与亮度 → Liquid Glass** 页面下方进入 AntiGlass，点「自定义还原选项」调整各项开关。应用更改会重启主屏幕，请先保存工作。当前测试虚拟机存在 Spotlight 词典查询崩溃，修改搜索框前也能复现。

`main` 的双语构建（`1:0.1.1~beta1+lang1`）中，Liquid Glass 和 PreferenceLoader 两个入口都跟随「设置」的首选语言。中文环境显示简体中文，其他语言显示英文。诊断日志默认关闭，开启后始终使用英文。已发布的 Beta 1 安装包仍使用原有中文界面。

## 模块结构

- [Common.h](Common.h)：通过单个原子变量读取功能开关，声明圆角、材质工具函数及各模块初始化入口。[Prefs.h](Prefs.h) 负责标记检测、设置镜像与变更通知。
- [Tweak.x](Tweak.x)：`IOS18ClassicUI.dylib` 入口（`%ctor`）、单遍 `_os_feature_enabled_impl` 分发、带缓存的 `CFBundle`/`NSBundle` 兼容模式、快速路径 `UIVisualEffectView` 回退与 SpringBoard 图标镜像同步。
- [SpringBoardHome.x](SpringBoardHome.x)：共享 `IconGlassOff`（SpringBoard + Spotlight）及主屏幕、Dock、文件夹、App 资源库、搜索栏、小组件、动态时钟表盘与经典缩放动画。
- [CoverSheet.x](CoverSheet.x)：锁屏时钟、底部快捷按钮、锁屏密码模糊背景与数字键盘、通知中心、锁屏媒体播放器及 PosterBoard 编辑器样式去重整合。
- [Spotlight.x](Spotlight.x) 处理键盘切换、搜索框的文字和背景层级、建议行的图标与标签。经典兼容模式和搜索选项同时开启时，Spotlight 使用 UIKit 兼容键，保留系统键盘和原生点击区域。
- [ControlCenter.x](ControlCenter.x)：控制中心材质、媒体会话、扩展滑块圆角与编辑页底板。
- [ClassicApps.x](ClassicApps.x)：电话、计算器（基础与科学竖屏）、Safari（状态栏/底栏/紧凑栏/蓝色工具栏图标）与 Apple Music（停靠迷你播放器与经典按钮）。
- [IconServicesTweak.m](IconServicesTweak.m) + [FlatStack.h](FlatStack.h)：纯 Objective-C/CoreGraphics/ImageIO 无头图标管线（`IOS18ClassicIcons.dylib`，零 `UIKit`/`libsubstrate`/`libellekit` 依赖），提供 O(1) 系统图标索引、O(1) CSI 索引多图层扁平渲染及两级预筛静态高光去除。

## 运行标记与停用

插件初始化时使用轻量 `access()` 检查目标进程可见的 `/private/var/tmp/ios18spec.*`：

- `ios18spec.disable`：完全停用插件并恢复原生 iOS 26 行为（需重启相应进程）。
- `ios18spec.debug`：按需开启诊断日志（默认关闭，日常运行零磁盘日志写入）。
- `ios18spec.legacyblur`：在 SpringBoard 回退到旧版浅色固定模糊配方。

仅开发调试构建（`DEBUG=1`）包含两项对照工具。开启诊断日志后，初次显示控制中心时会采集一次窗口几何、材质和图层信息。添加 `ios18spec.spotlightcompat` 标记后重启 Spotlight，可单独检查 UIKit 兼容键效果。发行包不包含这两项调试逻辑。

## 性能回归检查

图标模块的 PNG 缓存与本地生成结果缓存分别设置了 16 MiB 的 `NSCache.totalCostLimit`，以每行字节数乘高度估算开销。系统可自行决定驱逐时机。这个数值是每进程每个缓存的建议预算，实际内存占用还包括渲染缓冲区和系统框架。

系统图标的浅色和深色路径在一次索引中建立，缓存标记复用索引计数。找不到目录时，下一次请求最早在两秒后重试，空闲时不轮询。仅修改 Dock、应用布局或日志开关后点「应用」，图标服务会保留已有图标缓存。图标开关实际变化时会重新生成缓存。「立即刷新全系统图标缓存」仍强制重建，并重新查找此前缺失的图标。

在仓库根目录运行以下命令，核对遮罩边界及静态高光去除结果。高光测试覆盖 48 至 512 像素的全部整数边长，每种边长测试三种行填充。原地处理省去一份整图副本，512 × 512 的紧密排列 BGRA 图像可少分配 1 MiB 临时内存。

```sh
mkdir -p local_work
cc -std=c11 -O2 tools/test_icon_mask.c -o local_work/test-icon-mask
./local_work/test-icon-mask --bench
cc -std=c11 -O2 tools/test_icon_bevel.c -lm -o local_work/test-icon-bevel
./local_work/test-icon-bevel --bench
```

macOS 上还可验证缓存键、图标目录优先级、文件增删、设置通知与镜像写入。测试只使用临时目录和模拟通知。

```sh
mkdir -p local_work
clang -fobjc-arc -framework Foundation -framework CoreGraphics tools/test_icon_cache.m -o local_work/test-icon-cache
./local_work/test-icon-cache
clang -fobjc-arc -fblocks -framework Foundation tools/test_icon_prefs.m -o local_work/test-icon-prefs
./local_work/test-icon-prefs
```

CI 只验证正确性。可选的 `--bench` 仅测量合成图像的边界搜索和边缘重采样。验证整体性能时，在同一环境分别运行基线和改动版，关闭调试日志，保持亮度、外观和功能开关一致。冷启动与缓存预热后的结果分开记录。

- 用 Time Profiler 和 Allocations 比较连续打开主屏文件夹、App 资源库、Spotlight 和设置列表时的 CPU 时间、峰值内存与重复解码。切换浅色、深色和色调外观，核对图标填充边界。
- 在 Spotlight 中输入文字，往返切换表情键盘并检查光标、标签、图标与底部按键。切换深色外观与「降低透明度」后重复检查。既有的词典查询崩溃仍需单独排查。
- 在计算器中切换基础与科学模式，旋转后连续按键再静置。确认按键背景和点击反馈正确，用 System Trace 检查布局稳定后是否仍出现连续的延迟回调。
- 连续滚动 Safari 并切换标签，展开和收起锁屏播放器，检查材质与图层顺序。分别验证只改界面开关、图标开关切换后改回、关闭总开关、重新启用和手动刷新缓存。前两种操作不应触发图标服务清空磁盘缓存。
- vPhone 可检查行为和相对 CPU 开销。评估续航需要在相同物理设备和温度条件下另行采集功耗数据。
