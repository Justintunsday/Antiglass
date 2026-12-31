# SnowBoard 图标共存与离线验证

在「设置 → AntiGlass → 图标与符号」或原生面板的「自定义外观」中开启「优先使用 SnowBoard 图标」，应用更改并注销主屏幕，然后重新打开受影响的应用。切换主题时保持开启，在 SnowBoard 中应用主题。若仍显示旧图标，先重新应用主题并重开应用。此模式下 AntiGlass 的刷新按钮只清理自有缓存。停用或卸载 SnowBoard 后可关闭此开关再应用，原图标选项仍保留。

## 选择依据与限制

- [SparkDev 产品页](https://sparkdev.me/package/com.spark.snowboard)介绍了主题引擎及 rootless 支持。[公开软件源索引](https://sparkdev.me/Packages)列出 com.spark.snowboard，包括 iphoneos-arm64。此处没有可核实的活动主题、启用状态、逐应用覆盖或切换通知契约，也没有据此确认 RootHide 版本的运行时行为。
- 安装或升级 AntiGlass 时，postinst 只查询一次该包的 dpkg 状态。检测到安装或解包会建立空目录 /private/var/tmp/ios18spec.snowboard 作为默认提示，同时尝试 /rootfs 前缀。明确未安装则撤销提示。查询失败保留原提示。提示可能因沙盒、重启清理、包名变化或先后安装顺序而不可见或过期。没有提示和显式设置时沿用原图标配置。**后来才安装 SnowBoard、检测不确定或使用重打包版本时，请先手动开启。** 已安装但关闭引擎时请手动关闭。若希望固定自动开启的选项，可在配置主题前将开关关掉再打开，然后应用一次。
- 显式开关优先于安装提示，重置偏好后恢复提示逻辑。损坏的主配置优先使用有效镜像，均损坏时保守让出图标。目录提示不包含可执行内容，不加载插件或探测私有类。两个包都没有新增依赖。
- 开启时系统图标、第三方去光泽、图标几何、经典网格尺寸、动态表盘均让出，包含没有主题图案的应用。保留 Dock 材料、小组件、搜索、应用界面与安全模式。主题扩展如果也改文件夹或 Dock，可单独调整对应选项。不会侦听未经证实的主题通知或抢占钩子顺序。已安装的钩子按运行时开关转发，已有对象、正在进行的绘制和跨进程通知可能短暂滞后。
- 进入共存模式时通知图标代理，清理自有索引和图像，目录关联的 CSI 快照在下次使用时失效。启动、Apply、强制刷新均跳过共享图标缓存清除。退出后显式应用恢复原本的系统缓存协调。安装和卸载脚本均不再清空共享目录或杀死代理，升级或卸载后旧图标可能保留到系统刷新。未修改 SnowBoard 的文件或设置。

## 性能边界与复现

只有 iconservicesagent 在已有本地缓存预算内复用静态 PNG 合成结果。索引令牌、路径、像素宽高、深浅底色共同决定键。每次重新包装请求缩放比例，不缓存失败或单张超过当前预算八分之一的结果。这个预算原先在代理中可能闲置，因此重复请求减少绘制的同时可能增加实际驻留。NSCache 允许随时驱逐。动态日历与任意第三方图层不做最终像素缓存。

在仓库根目录执行以下命令，后两项需要 macOS。完整构建及两份 DEB 解包检查见 .github/workflows/build-tweak.yml。

```sh
python3 tools/test_theme_package.py
cc -std=c11 -O2 -Wall -Wextra -Werror tools/test_layer_key.c -o /tmp/test-layer && /tmp/test-layer
clang -O2 -fobjc-arc -fblocks -framework Foundation -framework CoreGraphics tools/test_classic_tile.m -o /tmp/test-tile && /tmp/test-tile
clang -fobjc-arc -fblocks -framework Foundation tools/test_icon_prefs.m -o /tmp/test-prefs && /tmp/test-prefs
```

测试只覆盖合成像素、键匹配、缓存策略、设置通知和打包结构。真实注入顺序、动态主题、实际图标外观、扩展冲突、设备功耗、内存、帧率与崩溃恢复仍需另行验证。
