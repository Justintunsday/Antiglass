# 从主屏打开 App，iOS 14 和 iOS 18 有什么区别？

用 iPhone 12 标准版（`iPhone13,2`）比较 iOS 14.7.1（18G82）与 iOS 18.5（22F76）。只看主屏这一侧，从点到哪里、要不要让 App 进入前台，到窗口从哪里展开。两个固件都是同一机型，不能据此推广到每个小版本或其他设备。

**普通图标的基本展开规律没变。** 两版都能根据图标所在的位置调整弹簧参数。**小组件最明显的变化是一次点击可以留在主屏完成操作。** 如果点击的内容确实要打开 App，两版都有从符合条件的小组件位置展开的路径。

| 你点了什么 | 14.7.1 | 18.5 |
|---|---|---|
| 主屏上的普通 App 图标 | 取该图标和位置，检查能否激活 App，按可用源矩形展开 | 保留这条路径。启动上下文还明确携带来源视图，转场可按场景查询来源 |
| 天气组件里的城市 | 组件提供了对应链接时，可以直接打开那座城市。没有特定链接时可打开所属 App | 仍可直达城市。宿主会进一步区分点击区域、目标应用和交互请求 |
| 提醒事项组件中的一行 | WidgetKit 在当时提供点按打开或深链。要在 App 中完成后续操作 | 点标题可打开对应内容。点支持交互的完成按钮可以就地勾选，整个过程可以没有 App 展开 |
| 同一个 App 同时有图标和中、大号组件 | 合适时能以组件为缩放来源。系统需要能找到相应的视图和矩形 | 同样可以。识别尺寸类别、寻找匹配视图的实现有变化 |
| 叠放组件 | 取当前显示的组件和它的所属 App | 仍取当前项。宿主还判断是否共享触摸、是否要发起打开请求 |

组件的标题、链接、按钮由开发者定义。上面用常见功能说明区别，具体点击效果取决于组件的实现。交互式 WidgetKit 按钮与开关在 iOS 17 引入，18 已具备此能力。

[打开离线交互示意图](iphone12-launch.html)可以切换点击区域、显示或隐藏来源，并比较同一张图标放在不同高度时两版的响应参数。

## 一次点击如何变成打开请求

### 普通图标

1. **识别点击。** 14 中，`SBIconView._handleTap` 将点击交给 `SBHIconManager iconTapped:`。18 中可见 `_handleTapWithModifierFlags:` 与 `iconTapped:modifierFlags:`，旧入口仍存在。这里的 flags 是输入修饰信息，手指轻点无需额外操作。
2. **决定是否打开。** 两版都会检查图标类型、主屏编辑状态、图标是否可用、是否存在其他响应动作，以及能否接受这次点击。应用处于退出过程时还有延后处理的分支。不能把按下时间当成激活时间。
3. **保留来源。** 14 的 `launchFromIconView:withActions:` 经管理器代理到 `SBIconController`。18 的管理器、代理和控制器有带 `modifierFlags:` 的对应方法，在 `SBIconController` 和 `SBHomeScreenController` 中都能看到相应实现。它们是可选接收者，不能按类名拼成一条必经链。
4. **分派激活。** 两版在 `_launchFromIconView:…` 构造上下文，保留动作和激活设置，区分 `isWidgetIcon`。18 在这个位置还调用 `setIconView:`。普通图标路径可见 14 的 `launchFromLocation:context:` 和 18 的 `performLaunchFromLocation:context:`。已经挂起的 App 可以回到前台，新建进程只是可能的结果之一。18 中已锁定的 App 还可能要求认证。

### WidgetKit 小组件

组件有两层选择。先由组件宿主确定点击的是哪一项，再决定这项动作是否需要将 App 带到前台。

- **14** 的 `SBHIconManager avocadoHostViewController:requestsLaunchWithAction:` 会检查可见的宿主、编辑或菜单状态、扩展标识和所属应用。请求可以携带 URL，也可以高亮组件并交由图标启动路径处理。小号组件通常用一个目标，中、大号组件可以用多个 `Link` 分区跳转。14 已经支持深链。
- **18** 的 `iconTapped:modifierFlags:` 能识别组件、叠放项和宿主的触摸处理，出现 `shouldShareTouchesWithHost` 与 `requestLaunch`。在 `widgetHostViewController:requestsLaunch:` 内还能看到与编辑器、组件样式选择、URL 目标应用匹配、联系人交互有关的分支。对于 WidgetKit 的 `Button` 或 `Toggle`，App Intent 可以直接执行操作。是否另行请求前台由具体动作决定，不能把所有按钮都当成启动请求。
- **两版** 的 `_launchWidgetIcon:fromLocation:withContext:` 都取 `activeWidget`、`containerBundleIdentifier`，再把来源图标、位置、激活设置和动作交给 `activateApplication:fromIcon:location:activationSettings:actions:`。这是宿主请求打开的一条路径。URL 也可以由管理器代理处理。组件扩展本身不会作为一个独立全屏 App 从桌面打开。

## 窗口从哪里展开

**打开的目标和动画的来源分别决定。** 组件内两条不同的链接可以打开不同内容，同时共用一个组件外框。手指点击的坐标不能直接当作缩放中心。普通图标和小组件能否提供合适的源矩形，需要看这一刻 SpringBoard 还能找到哪个视图。

| 检查点 | 14.7.1 | 18.5 |
|---|---|---|
| 找到来源 | `SBFluidSwitcherViewController _iconForWorkspaceEntity:` 查询激活设置、`lastActivationIconLeafIdentifier` 和图标模型 | 保留这条查询，也利用场景和图标位置匹配视图 |
| 允许用组件做来源 | 检查 `gridSizeClass`，中号值 2 和大号值 3、4 对应的开关在默认设置中均打开 | 改用中、大号尺寸集合的 `containsGridSizeClass:`。两个开关仍默认打开 |
| 取显示范围 | `homeScreenIconFrameForAppLayout:` 取 `iconImageFrameForAppLayout:`，查图标位置、可见性、Dock，转换坐标 | 经 `_iconZoomContextProvider` 取 `iconFrameForAppLayout:`，默认提供者仍可调用 `iconImageFrameForAppLayout:`。新增匹配来源视图的路径 |
| 决定转场 | 根转场修饰器判断是否禁用图标缩放、是否存在可用矩形等条件 | 在 `_SBHomeScreenFloorSwitcherModifier handleTransitionEvent:` 中还能看到明确的 `prefersCenterZoomTransition` 分支 |
| 打开与返回 | 两个方向共用 `SBFullScreenToHomeIconZoomSwitcherModifier`，由方向参数区分 | 同样可以共用。另有传入 `targetFrame:` 的初始化方式，部分分支可强制默认锚点 |

普通主屏打开路径上，两版都能核对到有效来源对应的图标缩放类及方向参数 0。名字里有 `ToHome` 的类也能参与打开。返回桌面是另外一次转场，来源可能已经不可见。两版都有小、中、大组件各自的 `ZoomDown` 布局、位置、缩放设置。不能用这些返回参数推算打开速度，也不能保证返回时必定缩到同一个组件。

**如果找不到可用的来源。** 排除画中画、搜索等专门入口后，14 的这条 iPhone 分支还检查是否偏好交叉淡化，否则可选择 `SBFullScreenToHomeSlideOverSwitcherModifier` 的打开方向。18 在存在目标布局且没有要求交叉淡化的相应分支，可以转到 `SBHomeToFullScreenCenterZoomSwitcherModifier`。18 也允许请求主动偏好居中缩放。找不到来源并不等于每次都居中打开。

## 为什么同一 App 放在不同行，手感可能不同

这部分只描述无 Home 键 iPhone 的图标缩放打开分支。两版 `layoutSettingsForTargetCenter:` 都区分方向与 `hasHomeButton`。有实体 Home 键的分支可以直接取 `zoomUpSettings` 的临界阻尼预设。iPhone 12 在这里使用中间行和边缘行插值，不能拿那组通用预设代替。

| 默认值 | 14.7.1 | 18.5 |
|---|---:|---:|
| 中间行 response | 0.30 | 0.30 |
| 边缘行 response | 0.34 | 0.34 |
| 两端 dampingRatio | 1.10 | 1.10 |
| 两端 retargetImpulse | 0.016 | 0.016 |
| 此处是否额外设置帧率范围 | 未见 | 有 |

在竖屏分支，用 `y` 表示来源矩形在转场容器中的中心纵坐标，用 `H` 表示容器高度，单位为点。两份实现均使用下式，横向位置没有进入这一项权重的计算。

```text
p = (y - 102) / (H - 102)
w = (2p - 1)²
response = 0.30 × (1 - w) + 0.34 × w
```

例如把容器高度取作 844 pt，来源中心在 102、473、844 pt 时，代入得到的 response 依次为 0.34、0.30、0.34。这是数学取样，最后一个点不代表屏幕底部真有一个图标。**response 是弹簧响应参数，不能读成打开耗时 300 或 340 毫秒。** 同一行换列会改变空间运动路线，未必改变这项参数。换到不同高度、把图标换成更高的组件，即使系统版本没换，中心位置也可能变化。

在 18 的这两组默认值和插值设置中可见 `setFrameRateRange:highFrameRateReason:`。默认值构造处输入 80、120、120，属于请求，iPhone 12 标准版的 60 Hz 屏幕不会因此跑到 120 Hz。两版的 iPhone 默认分支中还可见主屏缩放 0.88、主屏不透明度 0.95、壁纸缩放 1.20。这些数值描述 App 位于前台时的背景层。

18 的**独立居中展开分支**另外读取初始缩放 0.5、不透明度 0、模糊参数 44 和结束去模糊时的缩放阈值 0.8。14 样本中未见这组同名设置。该组参数无法解释所有图标和组件的启动动画。

## 对 Antiglass 的意义

若要复现 14 的主屏手感，优先检查选中了哪个来源视图、源矩形与圆角是否一致、无来源时选了哪种转场，再核对弹簧。直接把 18 的响应数值换成这里的 14 默认值，在这条路径上不会产生差异。现有 `tweak/SpringBoardHome.x` 的 `classicAppZoom` 处理的是 26 的部分视觉效果和壁纸缩放。本次没有改写 SpringBoard 的点击分派、组件交互或启动调度。照片和相机内部界面的改动见[移植记录](media-apps-23G90.md)。

### 真机复测方法

两台相同配置的 iPhone 12 分别在上述版本上，把同一 App 依次放在靠上、中间和 Dock，在同页放该 App 的小、中、大组件。固定显示缩放、辅助功能、低电量和登录状态。每种情况至少重复十次，分开录制进程未运行与已挂起两组。

1. 分别点击普通图标、组件背景和组件里的两条不同链接。确认落到哪个页面，首个可辨识展开矩形是否与图标或整块组件重合。
2. 在 18 单独点可操作的控件，确认内容变化时是否还在主屏。不要把未打开 App 的一次原地交互计入启动时间。
3. 记录点击、开始展开、首个由 App 绘制的画面、动画结束、首次可交互五个时刻。区分启动快照与实时内容。再单测快速返回、换叠放项、来源不可见、减弱动态效果、应用锁。
4. 分别报告动画和首次可用时间的中位数与慢样本。这里没有真机录像或 Instruments 记录，无法判定哪个版本实际更快。

## 静态证据和复核入口

Apple 恢复包 [14.7.1 · 18G82](https://updates.cdn-apple.com/2021SummerFCS/fullrestores/071-73682/4FEC25C8-8745-471E-A8DE-EF7572030F44/iPhone13,2,iPhone13,3_14.7.1_18G82_Restore.ipsw) 和 [18.5 · 22F76](https://updates.cdn-apple.com/2025SpringFCS/fullrestores/082-45387/5C8391AA-7475-4D2C-ADEA-F88F7181BB33/iPhone13,2,iPhone13,3_18.5_22F76_Restore.ipsw) 都是 `iPhone13,2` 与 `iPhone13,3` 共用的恢复包。按需读取文件，未做整包哈希校验。检查 arm64e 共享缓存中的 SpringBoardHome 和 SpringBoard，包括方法表、分支、常量和类引用。下表是对应缓存中的未滑动虚拟地址，不能跨构建复用。

| 复核点 | 18G82 | 22F76 |
|---|---|---|
| SBHIconManager 点击入口 | `0x1954bbaf0` | `0x1d8169d84` |
| SBHIconManager 组件宿主请求 | `0x1954b9b08` | `0x1d837455c` |
| SBIconController 分派图标 | `0x1a6086b38` | `0x1d89531e4` |
| SBIconController 分派组件 | `0x1a6087060` | `0x1d8b98fdc` |
| 查找激活来源 | `0x1a6279cf4` | `0x1d89a4fd0` |
| 中、大组件缩放开关写入位置 | `0x1a5f93240`、`0x1a5f93254` | `0x1d8a793c0`、`0x1d8a793cc` |
| 普通来源展开的方向参数与初始化调用 | `0x1a61bf9d4`、`0x1a61bf9d8` | `0x1d8932858`、`0x1d893285c` |
| 根据目标中心选择布局参数 | `0x1a615f3f8` | `0x1d89a7010` |
| 纵向归一化与平方权重 | `0x1a615fcb4`、`0x1a615fd20` | `0x1d89a710c`、`0x1d89a7168` |
| 无 Home 键手势默认参数 | `0x1a5f932a8` | `0x1d8a79788` |

公开行为可对照 Apple 的 [WWDC20 WidgetKit 介绍](https://developer.apple.com/videos/play/wwdc2020/10103/?time=630)、[组件深链](https://developer.apple.com/documentation/widgetkit/linking-to-specific-app-scenes-from-your-widget-or-live-activity)、[交互式组件](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)、[帧率请求](https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframeraterange)和[应用锁](https://support.apple.com/guide/iphone/iph00f208d05/ios)。公开文档说明开发者可见的行为，私有方法和参数来自上述两个样本的静态检查。

### 用本地镜像复现数字

[home_launch_audit.py](../tools/home_launch_audit.py) 读取从这两份共享缓存导出的 SpringBoard **框架**。先按 Mach-O 的 `LC_UUID` 匹配样本，再映射常量池和两个组件开关的参数设置位置。无法匹配时停止。工具复核数值和上面的插值示例，各个分支的含义仍来自人工静态分析。

用 blacktop/ipsw v3.1.764 将前面两个恢复包链接分别赋给 `URL14` 和 `URL18`。镜像留在 Git 忽略的本地目录。

```sh
framework=/System/Library/PrivateFrameworks/SpringBoard.framework/SpringBoard
mkdir -p local_work/18G82 local_work/22F76
ipsw dyld extract "$URL14" "$framework" --arch arm64e --no-locals --objc -o local_work/18G82
ipsw dyld extract "$URL18" "$framework" --arch arm64e --no-locals --objc -o local_work/22F76
python3 tools/home_launch_audit.py local_work/18G82/SpringBoard local_work/22F76/SpringBoard --height 844 --y 473
```

把路径改成 `/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome` 可以另取图标管理器所在镜像。不能用 `SpringBoard.app` 的启动程序替代以上框架。
