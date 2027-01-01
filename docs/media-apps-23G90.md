# Antiglass 照片与相机移植记录

本分支用 iPhone 16（`iPhone17,3`）的 iOS 18.5（22F76）作为参考，目标为同机型 iOS 26.6.2（23G90）。这是一个可以编译的实验性适配版本，尚未在目标设备上验证。主屏点击和转场另见 [iPhone 12 对比](iphone12-launch-14-18.md)。

## 已实现和待验证的范围

| 界面 | 已实现的选择 | 尚未确认或还在用 26 的部分 |
|---|---|---|
| 照片 | 让 23G90 主程序选择保留的单页图库和精选集结构，关闭 Solarium 详情样式 | 仍由 26 的控件渲染。搜索、编辑器、相册详情、工具栏布局和全部导航状态尚无逐屏验证 |
| 相机 | 经典模式切换偏好、闪光灯与实况指示器、视频期间两个辅助按钮的材质选择、使用系统模式数据源的横向模式条、快门白色外环，条件允许时将最近照片和翻转按钮放回快门两侧 | 快门手势、展开面板和顶部控制区仍主要由 26 提供。没有替换实时取景或相机服务。横屏与空间不足时可能只见原生控件 |
| 扩展 | 只匹配主程序进程名与 bundle ID，不安装上述适配到扩展 | 锁屏相机、启动控件、照片小组件、分享扩展未移植 |

### 启用和回退

两个应用开关默认都关闭，独立于项目已有的全局外观设置。测试包为 `1:0.1.1~beta1+lang1.media1`。选择与现有研究环境匹配的一种包，RootHide 对应 `iphoneos-arm64e`，Rootless 对应 `iphoneos-arm64`。不要同时安装两种包。

在项目已有的「设置 → 显示与亮度 → Liquid Glass → AntiGlass」中打开总开关，按需选择「照片（图库与精选集单页，测试版）」或「相机（经典控制栏，测试版）」。保存工作后应用设置，项目的应用操作会重启 SpringBoard。**结束对应 App 后重新打开**，以便在新进程创建界面前生效。恢复时关掉对应开关并同样重新打开。两项设置键分别是 `appPhotos`、`appCamera`。

若系统构建号不匹配或设备类型非手机，两个专项模块都跳过。缺少预期的类或方法时，模块会跳过不兼容的部分。相机模式条有独立的签名检查，不能安装模式条时，其他已经匹配的外观偏好仍可能生效。原有全局设置的作用范围不变。

## 固件里能确认什么

从 Apple [22F76](https://updates.cdn-apple.com/2025SpringFCS/fullrestores/082-46019/A46C805A-4915-4552-BFD4-EFD1C7BE665E/iPhone17,3_18.5_22F76_Restore.ipsw) 和 [23G90](https://updates.cdn-apple.com/2026SummerFCS/29d685ce-f70d-45a0-9823-b1cd115f3927/iPhone17,3_26.6.2_23G90_Restore.ipsw) 按范围提取 `private/var/staged_system_apps` 下两份完整应用目录，另取 arm64e 共享缓存中 CameraUI、PhotosUICore、PhotosUIPrivate 的对应镜像。没有把主屏占位包当作应用。统计包括扩展和资源，只对实际读取的文件做检查，未校验整份 IPSW。

| 主程序 | 22F76 文件数 / 主程序字节数 | 23G90 文件数 / 主程序字节数 | 两版一致的标识 |
|---|---:|---:|---|
| Photos | 35 / 575,792 | 35 / 577,104 | `com.apple.mobileslideshow` |
| Camera | 28 / 98,560 | 31 / 100,704 | `com.apple.camera` |

**照片。** 两版都使用 `PhotosWindowSceneDelegate`。在 22F76 的 `setupAppUI` 中能看到 `_ensureLemonadeRootViewControllerExists`。23G90 的相同入口读取 `PXLemonadeSettings.enableTabs`，按值准备标签式控制器或原来的单页根控制器。可以沿后者继续到使用照片库和目标位置创建界面的工厂。23G90 还在导航、菜单以及图库左右工具项的选择中读取同一设置。为避免界面与导航逻辑脱节，`tweak/MediaApps.m` 统一改变该 getter，并在有对应布尔方法时关闭 `enableSolariumDetailsView`。没有改写用户照片库、图库权限或系统数据库。

**相机。** 两版的 Camera 主程序均导入 CameraUI 的 `CAMApplicationMain`。18 的控制器会配置 `CAMModeDial` 等控件。23G90 的 `CAMViewfinderViewController loadView` 根据取景器能力建立全屏布局及外部 `CAMChromeViewController`。在这条路径上，`_shouldCreateAndEmbedControl:` 已不默认嵌入旧模式条。部分早期头文件中出现的 `isUsingExternalChrome` 在本次 23G90 方法表里未见。单独打开 `classicModeSwitchingEnabled` 也不能保证显示一整排模式。

`tweak/CameraDial.m` 使用 23G90 自带的水平 `CAMModeDial`，由原控制器提供当前可用的模式、选中状态和本地化标题。触摸按下、选项变更分别交回系统处理器。按下和抬起之间若录制开始、弹出面板、模式失效或系统暂停切换，适配层会重新检查状态。它没有自己提交拍照或录像请求。

`tweak/CameraBarLayout.h` 在取景器坐标中检查快门、缩放控件和底部安全区域。能容纳 44 pt 高模式条时优先放在快门上方，并用深色底层盖住原底部中间的选择区。较拥挤时改放在两个角按钮之间。无法保证快门空间时移除附加控件。宽度、底部两侧保留空间和比例属于本项目的估算值，仍需对照实机确认。若打开控制面板、调节滑块、出现系统覆盖层、使用旁白或辅助功能大字号，则让系统继续显示原有控件。

**控制区的边界。** 适配层用变焦控件内部的镜头按钮组计算可用空间，因为整个控件还包含展开后的刻度盘。经典模式条出现后可以限制收起状态的变焦布局基准。快门上的白环不响应触摸，长按和拖动仍由系统处理。原生缩略图有可确认的左下角位置、场景处于前台、受保护数据可用、相机允许显示缩略图和切换镜头时，才会尝试把两个按钮排回快门两侧。点击时再次核对状态，然后分别调用原来的 `handleImageWellReleased` 和 `handleFlipButtonReleased`。

缩略图仅使用相机已经提供的图像，不另行查询图库，也不写入磁盘。系统要求隐藏敏感内容、清除缩略图、场景停用或设备进入数据保护状态时，附加按钮会清除图像并退出。仍需在真机上验证锁屏、应用切换器快照、无照片状态及权限变化。

## 复核提取和检查

使用 blacktop/ipsw v3.1.764。将上文对应的 Apple 链接赋给 `URL`，每个版本选用不同目录。以下示例将原始文件保留在 Git 已忽略的 `local_work` 内。工具检查范围只包括主应用的 Info.plist、Mach-O 加载命令、哈希和选定的方法名字符串。

```sh
out=local_work/22F76
mkdir -p "$out/frameworks"
ipsw extract --remote --files --ranged --ranged-dmg fs \
  --pattern '^/?private/var/staged_system_apps/(Photos|Camera)\.app/.*' \
  "$URL" -o "$out"
for name in CameraUI PhotosUICore PhotosUIPrivate; do
  ipsw dyld extract "$URL" "/System/Library/PrivateFrameworks/$name.framework/$name" \
    --arch arm64e --no-locals --objc -o "$out/frameworks"
done
python3 tools/media_app_audit.py "$out"/*/private/var/staged_system_apps \
  --frameworks "$out/frameworks" > "$out/audit.json"
```

`methodSymbolStrings` 只报告是否找到完整方法名字符串。符号裁剪会影响结果。确认选择分支还需检查调用点和常量，不能把字符串命中当作运行记录。工程分发内容不含 IPSW、应用包、私有框架、Apple 图片或反汇编清单。

## 验收清单

- [x] 四个固件和设备组合的本地应用目录可生成摘要，iPhone 12 的两个样本用于主屏研究。
- [x] 双架构交叉编译，核对两种包的控制字段、路径、库依赖、设置内容及 arm64e 子类型 `0x80000002`。
- [x] 对照 23G90 方法表检查 53 个 CameraUI 方法签名、快门矩形返回类型和两个照片布尔设置。检查结果只代表静态方法声明匹配。
- [x] 合成样本与布局测试覆盖错误的应用包、设置默认值、快门位置、异常坐标、缩放控件和安全区域。
- [ ] 在 23G90 上确认模块加载和两个独立开关均能恢复，检查无扩展误匹配和启动崩溃。
- [ ] 照片测试图库滚动、精选集自定义、搜索、视频播放、详情、编辑、分享、深链和应用恢复，分别对照明暗模式、中文与英文。
- [ ] 相机测试点按和滑动换模式、切镜头、长按快门、变焦、夜景、人像、录像暂停恢复、预览、旋转、辅助功能与后台切换，重点检查新旧模式区是否重叠或遮挡。
- [ ] 同机型逐屏对照 22F76。当前没有真机截图、相机硬件测试或完整视觉一致性结论。
