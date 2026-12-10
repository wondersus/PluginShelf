# PluginShelf 的 Material 3 Expressive 设计

1.2.0 的界面调整、参考规范与验收记录见 [构建 39](build-39-material.md)。下文记录最初的设计依据与当时的规格。

研究日期为 2026 年 11 月 30 日。此版从 0.2.0 重做插件管理的工作界面。四个主页面、应用内表单、详情、预览和状态提示共用同一套色彩、形状、排版和动效。

## 从 Google 的系统设计取到什么

| 来源 | 观察 | PluginShelf 中的决定 |
| --- | --- | --- |
| [Google Design 的 Expressive 研究](https://design.google/library/expressive-material-design-google-research) | Google 把颜色、形状、尺寸、动效和内容分组放在一起研究。较强的视觉强调适合帮助人找到下一步。 | 只把当前页的主要动作做成高强调实色。目录整理、收藏和次级操作用较低强调。表格中的厂商、版本和日期保持稳定。 |
| [2025 年 Pixel 发布的 Material 3 Expressive](https://blog.google/products-and-platforms/devices/pixel/september-2025-pixel-drop/) | 较大的操作区、可辨认的组件形状和快速设置是 Pixel 系统层的直接使用案例。 | 把格式选项展开为连接式筛选组。选中项改变轮廓并显示勾选，选中状态在灰阶中也能辨认。 |
| [2026 年 Android 17 公告](https://blog.google/products-and-platforms/platforms/android/android-17-features/) · [9 月 Pixel Drop](https://blog.google/products-and-platforms/devices/pixel/september-2026-pixel-drop/) · [11 月 Pixel Drop](https://blog.google/products-and-platforms/devices/pixel/november-2026-pixel-drop/) | 今年 Pixel 延续主题和深色适配。小组件把状态与最常用动作放近，辅助动作保留自己的入口。 | 结果数和选中数靠近列表，预览停用在固定动作区，收据和恢复区沿用同类结构。 |
| [2026 年 Pixel 外接桌面指南](https://developer.android.com/blog/posts/android-devices-extend-seamlessly-to-connected-displays) · [Android 17 自适应设计说明](https://developer.android.com/blog/posts/adaptive-development-for-the-expanding-android-ecosystem) · [列表与详情布局](https://developer.android.com/develop/ui/views/layout/canonical-layouts) | 窗口可变尺寸。桌面操作包括键盘、触控板和鼠标。宽屏可以同时浏览列表和详情。 | 详情停靠在列表右侧，可用按钮显示或隐藏。窄窗口把筛选移到第二行，列表保留多选和双击定位。 |
| [Material 色彩角色](https://m3.material.io/styles/color/the-color-system/) · [字号角色](https://m3.material.io/styles/typography/applying-type) · [2026 年 Compose Material 3 组件更新](https://developer.android.com/jetpack/androidx/releases/compose-material3) | 色阶表达层级。轮廓和尺寸可以按状态改变。字体按职责组织。组件的规则在不同宽度上可以延续。 | 浅色和深色共用组件和语义。操作、提示、标签和背景全部从同一套颜色及尺寸变量取值。 |

## 视觉和交互规格

| 项目 | 本版规格 |
| --- | --- |
| 表面 | 浅色用冰青工作区与暖纸白列表。深色用墨蓝工作区与深青灰面板。输入框和详情有各自的表面层级。 |
| 颜色 | 浅色用青蓝标记主操作，琥珀色用于次级操作。深色让琥珀色承担主操作，青色承载次级动作。左侧导航的选中底色为浅琥珀或暖棕，插件、收据和恢复列表的选中行与格式选择采用薄荷绿或墨绿。青色标记效果器，琥珀标记乐器，莓粉标记已选数量和筛选，苔绿标记恢复等正向状态。直接移至废纸篓和失败提示使用红色。 |
| 排版 | 页面标题 32 pt 和 0 pt 字距，弹窗标题 24 pt 和 0 pt 字距，详情标题 20 pt，分区标题 16 pt 和 0.15 pt 字距。正文 14 pt 和 0.25 pt 字距，主要操作 14 pt 和 0.10 pt 字距，紧凑标签 12 pt 和 0.40 pt 字距。路径和 Bundle ID 也采用同一字族。 |
| 间距 | 页面左右留出 24 pt。主要内容相隔 12 pt。按钮高度分为 34 和 38 pt，搜索框为 42 pt。 |
| 圆角 | 表面容器 22 pt，内嵌容器 14 pt。普通按钮使用胶囊轮廓，连接组内部使用 6 pt 圆角，选中形状外侧为 17 pt。 |
| 描边 | 卡片和工作区控件的普通描边为 1.5 pt，增强边界模式中的控件描边为 1.85 pt，输入框焦点描边为 2 pt。侧栏各项均用 Medium 字重，选中行采用单层圆角填色。 |
| 布局 | 窗口默认 1280 × 760 pt，最小 890 × 560 pt。插件内容区宽度低于 700 pt 时将筛选分行。详情栏停靠在列表右侧，宽度随内容区在 226–270 pt 间调整。窄表格可横向滚动查看全部列。 |
| 动画 | 形状和详情停靠采用 0.28 秒的轻弹簧动画。悬停反馈和页面淡入采用 0.14 秒的无超调过渡。启用「减少动态效果」时，状态直接切换。列表扫描与结果更新保持即时。 |
| 可读性 | 两套外观下，侧栏和内容选中行的固定文字对比度为 8.36–9.49∶1。选中状态、键盘导航和多选由原生列表及表格管理。 |

0.4.5 的颜色取自用户提供的色卡照片。取样包含青色 `#00C2D8`、橙色 `#FDAA00`、莓粉 `#F89FCC` 和苔绿 `#9CCE7A`，再按两套外观的背景、强调与文字对比调整亮度。工具栏「外观」和「显示 → 外观」都可选择浅色、深色或跟随系统。选择保存在本机，并作用于窗口、应用内弹窗和系统控件。

动效区分空间变化和颜色变化。应用在可逆的筛选选择和详情开关上使用轻微弹性，在文件操作确认上使用稳定的状态反馈。交互密度按桌面窗口与指针输入设置。 [Material 动效物理](https://m3.material.io/styles/motion/overview/how-it-works) · [macOS 设计指引](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos/)

构建 41 的应用内下拉菜单从触发按钮一侧以 160 毫秒展开，90 毫秒收起。动画只修改弹层的透明度和变换。快速反转沿用当前画面状态，长菜单复用可见选项行。方向键移动选项和进退子菜单，Return 选择，Esc 收起。系统的「减少动态效果」使菜单即时开合。 [Material 菜单规范](https://m3.material.io/components/menus/guidelines)

字号与字距参考 Material 的 headline、body 和 label 角色，按 macOS 点数和插件列表的密度调整。标题、强调标签和正文分别采用真实字重。 [Google Material 排版](https://m3.material.io/styles/typography/applying-type)

### Smartisan T 黑

应用可读取已安装的 Smartisan T 黑，或从当前用户的 `~/Library/Application Support/PluginShelf/Fonts` 加载授权字体文件。将 Regular、Medium 和 Bold 放入该目录后，重新打开 App 即可使用。文件仅注册到 PluginShelf 进程，资源包依赖用户本机字体。缺少该字族时会使用苹方。系统窗口标题、系统菜单与授权对话框使用 macOS 的字体。 [方正字库的 Smartisan T 黑案例](https://www.foundertype.com/index.php/FontofMade/caseDetail/id/40.html) · [嵌入授权](https://shop.foundertype.com/index.php/BuyAuth/index/bid/62.html)

## macOS 27 适配

窗口边框、窗口工具栏、侧栏导航、菜单、表格多选、上下文菜单、Finder 打开与保存面板，以及管理员确认由 SwiftUI 和 AppKit 提供。较新系统继续使用系统侧栏背景，选中行使用应用的外观配色。Material 色阶、轮廓和按钮强调级别用于工作内容和应用内表单。键盘可用 ⌘F 聚焦搜索，⌘R 刷新，⌘O 安装本地插件。 [Apple 的 Liquid Glass 采用指南](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) · [WWDC26 State of the Union](https://developer.apple.com/videos/play/wwdc2026/102/)

选择「跟随系统」时，App 使用 macOS 当前的外观及其变化。启用「增强对比度」时提升辅助文字和边界的对比。用 macOS 27 SDK 打包时，自定义控件也读取系统的「显示边框」。 [Apple 的显示边框 API](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityshowborders) · [macOS 27 Golden Gate Release Notes](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes)

0.4.5 在 macOS 15.5 上检查了打包启动、浅色和深色、最小窗口、四个页面、停用预览，以及两种架构的只读扫描。截图来自有虚构插件与收据的实际 SwiftUI 窗口。新版界面、显示边框和 Dock 图标的 macOS 27 实机表现待验收。Apple 的 Xcode 27 要求 macOS Tahoe 26.6 或更高版本。 [Xcode 27 Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)

### App 图标

图标主体为带拉丝面板和青色旋钮的音频机架。颜料色、倒角、投影和黄橙色波形呈现器材质感，外框和主要轮廓保持简洁。构建脚本在 sRGB 中分别生成 16、32、128、256、512 pt 的 1× 和 2× 图像并打包成 `.icns`，最大为 1024 × 1024 px。32 px 及以下的尺寸使用更粗、更简洁的波形，保证缩小时依然可辨。 [图标绘制源码](../scripts/icon.swift) · [Apple App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons/) · [Apple 尺寸与倍率](https://developer.apple.com/documentation/xcode/configuring-your-app-icon)

从仓库根目录运行以下命令可重新生成七张界面预览。

```sh
mkdir -p dist/material/previews
PLUGIN_SHELF_PREVIEW_DIRECTORY="$PWD/dist/material/previews" \
  swift test --disable-xctest --filter libraryPreviewStageRestoreThroughModel
```

使用官方 SDK 选择好 Xcode 27 后运行以下命令可打包 arm64 的 SDK 27 版本。最低部署版本仍为 macOS 15.0。

```sh
BUILD_ARCHS=arm64 DIST_DIR=dist/sdk27 ./scripts/build-app.sh
xcrun vtool -show-build dist/sdk27/PluginShelf.app/Contents/MacOS/PluginShelf
```
