# 09 · PluginShelf 版本演进与工程复盘

[手册目录](README.md) · [上一章](testing.md) · [下一章](maintenance.md)

要复现旧问题，先拿到「关于」里的完整版本和括号内的构建号，再找提交。**1.0.0 正式版为构建 27，独立维护的起点是上游构建 30。** 两者之间有三轮改变侧栏行为的开发构建。只看 1.0.0 很容易查错源码。

本章按通向构建 50 的提交历史整理。点击短提交号可以查看差异，再从 GitHub 的 Browse files 进入当时的整棵目录。一个构建可能包含多次提交，表中选择适合定位实现或验收的节点。文中数字均来自链接中的历史记录。旧报告提到的临时产物、录屏和本机原始日志可能已清理，仓库保留了方法、统计结果及对应源码。

- 了解当前版本请看[更新日志](../../CHANGELOG.md)、[版本字段](../../Resources/Info.plist)和[项目指南](../project.md)。
- 追查扫描、归档或恢复问题，可先读[插件目录](catalog.md)、[安装包](installers.md)、[插件暂存与恢复](vault.md)，再用这里的历史提交对照当年的行为。
- 评估性能时，先分开计时对象。索引建好后的查询、一次完整扫描、点击到表格就绪、屏幕真正显示一帧，分别回答不同的问题。

## 一、从三个用户问题到同一扇窗口

### 0.1.0 至 0.4.7 · 构建 1 至 13 的可追溯节点

[首版说明](https://github.com/wondersus/PluginShelf/blob/762daf20ab41cb3223ecd5503129dfa092f5038e/README.md)围绕三件事展开。机器上装了什么，安装包曾写入哪些文件，试装后如何撤回。三个问题对应三种事实，至今仍值得分开处理。

| 问题 | 初版实现 | 维护时容易混淆的边界 |
| --- | --- | --- |
| 现在有什么 | `Library.swift` 枚举用户和机器范围的插件，清单留存某个时点的结果 | 扫描只能说明本次读到了什么。重装前后的差异还要结合扫描完整性判断 |
| 谁装了什么 | `Receipts.swift` 和 `ReceiptRemoval.swift` 读取安装收据并预览相关文件 | 收据描述安装时的记录。后来更新、共用或替换的文件仍要核对 |
| 如何撤回 | `Preview.swift` 和 `Vault.swift` 分开预览、暂存、恢复与移入废纸篓 | 路径后来可能被新版本占用。成功暂存也不代表原位永远空闲 |

这些文件都能在[构建 1 的 RackCore](https://github.com/wondersus/PluginShelf/tree/762daf20ab41cb3223ecd5503129dfa092f5038e/Sources/RackCore)中找到。同一提交 [`762daf2`](https://github.com/wondersus/PluginShelf/commit/762daf20ab41cb3223ecd5503129dfa092f5038e) 已经包含应用层、核心与工作流测试、打包和 macOS 验证。定位回归时，可以先看首版怎样表达用户意图，再检查后来的扩展有没有改变它。

- **0.2.0（2）** 在 [`0e64a01`](https://github.com/wondersus/PluginShelf/commit/0e64a01bb133bd6cb0c95e4a976ec5642e45bb89) 加入目录筛选、Acustica 产品系列和可撤销的目录整理。按产品家族浏览很方便，执行移动时仍需落实到具体文件。同一产品的不同格式可能服务于不同宿主。
- **0.3.0（3）至 0.3.1（4）** 从工作台布局 [`1e09e2b`](https://github.com/wondersus/PluginShelf/commit/1e09e2beda5f4d4115ea0c8f60518247846f7306) 发展到模拟设备面板 [`25f5b47`](https://github.com/wondersus/PluginShelf/commit/25f5b47d3a208c21529749ec81c94568c9ed266d) 和金属光照 [`6c6af37`](https://github.com/wondersus/PluginShelf/commit/6c6af379210f65d90b6f37848e10cd0a0ed050f7)。同期工具链提交 [`9e4133e`](https://github.com/wondersus/PluginShelf/commit/9e4133e67d644215776888eceefe1eae7267d1f7)、[`4b4acf6`](https://github.com/wondersus/PluginShelf/commit/4b4acf6d935c81e96f796033cb63954ae6309435) 分开处理链接 SDK 和最低系统。此后追查旧系统问题要同时记录这两个字段和真实运行系统。
- **0.4.6（12）与 0.4.7（13）** 分别见 [`916354e`](https://github.com/wondersus/PluginShelf/commit/916354e353157d01d3c4a37017f8ee3a0a2a979d)、[`94df568`](https://github.com/wondersus/PluginShelf/commit/94df568ffa013de72343b7bd4927c7ac5460fb5a)。到 0.4.7，格式选项、原生表格和详情形成同一套工作区。随后 [`7ec4176`](https://github.com/wondersus/PluginShelf/commit/7ec41768f48d7136b5ed9a4a625e4bd782e7c646) 沿用构建 13 的版本字段接入安装包管理。比对这个阶段的界面或文件时，请从[安装包整合记录](../installer-management.md)区分封存点与后续整合点。

当前这条历史里的版本字段从构建 4 跳到 12，随后从 13 跳到 15。仅凭编号无法还原 5 至 11、14 各自的内容。本章不为缺失的编号补写功能或发行结论。

### 0.5.0 · 构建 15 至 20

[开发记录](../0.5.0.md)把安装包管理、授权和宿主验证放在同一版本系列里。实现顺序解释了为什么「识别」「选择」「执行」需要各自的状态。

| 构建 | 实现入口 | 当时解决的问题和留下的约束 |
| --- | --- | --- |
| 15 | [`87b464b`](https://github.com/wondersus/PluginShelf/commit/87b464be13abcf1b0518e9fb6d7f2e221fcc46d9) | 增加音频插件判断、原生外观与表格排序。排序之后仍要能定位对应文件 |
| 16 | [`e129ad9`](https://github.com/wondersus/PluginShelf/commit/e129ad98d05a4f1d13bfe5de12ea18e843fe42b3) | 一次操作触发离线识别。列表里的名字和实际载荷提供不同强度的证据 |
| 17 | [`7b9e188`](https://github.com/wondersus/PluginShelf/commit/7b9e188bbbe678bccbbc67947ee7d7dd1f17b1eb) | 记住自选管理目录，归档历史与目录关联。切换目录后需防止复用上一目录的结果 |
| 18 | [`6ba1a3f`](https://github.com/wondersus/PluginShelf/commit/6ba1a3fa82d0a955f4d0481ab4ca8d71c4cbafaa) | 列表与识别结果都能选择并归档。结果页选中的文件要能映射回列表，不能仅保存行号 |
| 19 | [`264f7c4`](https://github.com/wondersus/PluginShelf/commit/264f7c47262009bec65ceec76db14ebbb2f32d7f) | 对受保护的插件移动按批次请求授权。减少重复提示的同时保留逐个文件的核对与结果 |
| 20 | [`7e5312c`](https://github.com/wondersus/PluginShelf/commit/7e5312c87d9f3a390cc5091685e44a3349eec699) | 引入可恢复的宿主隐藏。随后 [`a8e7f7f`](https://github.com/wondersus/PluginShelf/commit/a8e7f7ff4ce68900811bff22f351d8fe50bf4684)、[`0da81a2`](https://github.com/wondersus/PluginShelf/commit/0da81a2e8254f678d08e91b4f55cd378c05587ea)、[`50a8aee`](https://github.com/wondersus/PluginShelf/commit/50a8aeea20d4b055f9f528269410fbb5c64ae6c3) 将 AU 发现、注册与真实实例验证放到独立宿主中 |

这里有一处 Git 拓扑细节。保有历史标签的仓库里，`v0.5.0` 与构建 50 的共同祖先为 [`50a8aee`](https://github.com/wondersus/PluginShelf/commit/50a8aeea20d4b055f9f528269410fbb5c64ae6c3)。标签一侧另有整合和 Intel 注册检查，通向构建 50 的一侧接着做了性能迭代。找某个测试何时进入当前代码时，应检查提交祖先关系和文件差异。相同的短版本号不能说明两条分支包含同一组修改。

## 二、上游把性能问题拆成可验证的小问题

### 构建 21 的十五轮优化

从基线 [`5068c9b`](https://github.com/wondersus/PluginShelf/commit/5068c9b88c8fe9dcd9c7c65c07aa0cae82812370) 到候选 [`22bfd62`](https://github.com/wondersus/PluginShelf/commit/22bfd6205de7dafe325b8531d84d63f61910648b)，再到逐文件事件 [`7cd9fe9`](https://github.com/wondersus/PluginShelf/commit/7cd9fe944863e6cf729fa641f799479a8b0c93ba)、原生生命周期 [`dbe28e3`](https://github.com/wondersus/PluginShelf/commit/dbe28e3bb0cd181d9f088d3eb697e9e776cd1ea5) 和验收 [`9f4fe85`](https://github.com/wondersus/PluginShelf/commit/9f4fe859767a589a95af392d63ec875afdcfd16c)，完整方法见[十五轮视觉与性能记录](../visual-performance.md)。以下按问题归类，括号中保留原轮次，方便沿 Git 历史追踪。

| 问题 | 改动顺序 | 应保留的对照 |
| --- | --- | --- |
| 每按一次键要重复做多少工作 | 编译查询词（1，[`cc87cf8`](https://github.com/wondersus/PluginShelf/commit/cc87cf808f0ca7b51519a2bf7df29e61ffc8d07d)），复用目录索引（2，[`03a2cd8`](https://github.com/wondersus/PluginShelf/commit/03a2cd8bf81f700fcd06e933d54083b11fb61d4b)），复用稳定排序与筛选结果（3，[`2dcfa64`](https://github.com/wondersus/PluginShelf/commit/2dcfa64992616f33f203f3655d5d5dfbed59aa73)），把日期边界提到循环外（12，[`db65bd9`](https://github.com/wondersus/PluginShelf/commit/db65bd9bd2971ba9175156fa046d3df0faee9f25)），复用规范化文本（14，[`f200f40`](https://github.com/wondersus/PluginShelf/commit/f200f40b4a064de2e8caf48fec8e6adb077f6420)） | 比较结果集合、同键排序、日期边界以及连续输入时最后一次查询的结果 |
| 首次载入为什么还会卡顿 | 限制一次元数据读取并复用文件描述符（4，[`883e001`](https://github.com/wondersus/PluginShelf/commit/883e001fa01536d5917b497799247a0f8262a056)），将扫描后的目录准备和初始排序移出主执行器（15，[`d028488`](https://github.com/wondersus/PluginShelf/commit/d0284889936beec6a090c01830d6f64b1df757be)） | 单独测首次建立索引，再测热查询。切换数据源后检查过期结果 |
| 勾选一个文件为何重排整张表 | 复用安装包列表投影和批量选择（5，[`1aef940`](https://github.com/wondersus/PluginShelf/commit/1aef940bd75dcce4c74ffa1362bda40249fd5941)），只变勾选时保留行序（13，[`5bf5a62`](https://github.com/wondersus/PluginShelf/commit/5bf5a62d73be2fed376531a85c5a8ae8ef1e4ebf)） | 在不同排序和筛选下核对显示顺序、勾选数量、实际执行清单 |
| 识别时间花在证据、等待还是绘制 | 索引产品名线索并保留优先级（6，[`ad54a59`](https://github.com/wondersus/PluginShelf/commit/ad54a597935b3b012fdb14760b79ea1f0db87d35)），合并进度刷新并在子进程退出时唤醒等待者（7，[`5a9ffda`](https://github.com/wondersus/PluginShelf/commit/5a9ffdac0d16b083353e48a569d2207f60417be9)） | 检查每个文件的进度事件和最终分组，分别验证正常完成、中途停止 |
| 批量操作如何减少写盘 | 将可恢复移动的检查点调整到批次边界（8，[`0e933ec`](https://github.com/wondersus/PluginShelf/commit/0e933ec1a616f32fe1a83ce11ca0a59b6df55282)） | 用中断后的真实文件位置核对记录，覆盖部分成功和原位冲突 |
| 页面哪些部分真的需要更新 | 调整表面层级与紧凑筛选（9，[`463fe11`](https://github.com/wondersus/PluginShelf/commit/463fe11345aeaf507e58d91a0efe319fefacafa2)），固定控件几何并只绘制可见行高亮（10，[`4493c0f`](https://github.com/wondersus/PluginShelf/commit/4493c0f8ceb77de253fbbb20330fecf794197ec9)），拆细属性观察（11，[`a8ee741`](https://github.com/wondersus/PluginShelf/commit/a8ee7413d41f1f43ad184c0643ad3c76d05eedc5)） | 小窗口、长列表、选择变化与焦点切换各自检查，避免只测静态截图 |

这批记录有三组很容易被误读的数据。

1. 36 个含实际 PKG 或 ZIP 载荷的样本从 **12.15 秒降至 0.29 秒**。这组对照的起点是第 6 轮源码。两端都确认了 24 个含 VST3 的安装包，另外 12 个普通安装包的判定保持一致。样本里没有覆盖的厂商和格式，仍需单独构造用例。
2. 原生搜索 P95 从 745.56 降至 444.94 毫秒，同份报告里的 3,600 条大跨度跳滚从 32.26 增至 34.38 毫秒。搜索改善与滚动变慢可以同时发生。回调统计也无法单独推导出 GPU 的实际呈现帧率。
3. 600 秒原生事件循环完成 6,337 步，89 批各 18 个隔离插件逐文件验证隐藏与恢复。物理内存从第 30 秒的 78.5 MiB 到结束时的 124.2 MiB，期间恢复记录持续增长。要判断有无泄漏，还需固定历史数量、区分峰值与空闲回落，并追踪对象生命周期。

### 构建 22 至 27 的收敛过程

- [构建 22](../build-22-optimization.md) [`87ec657`](https://github.com/wondersus/PluginShelf/commit/87ec6574ef94574ca633da0bea1021440a1ad7f7) 修复侧栏选中状态，并继续缩减资源消耗。[构建 23](../build-23-row-selection.md) [`bed7a5c`](https://github.com/wondersus/PluginShelf/commit/bed7a5c0c73f21cd707781a71a3fce116470d0a9) 将文件行的选中显示与焦点对象对齐。页面选择和列表选择有各自的生命周期。
- [构建 24](../build-24-motion.md) [`c2a7342`](https://github.com/wondersus/PluginShelf/commit/c2a73426ca8da9c5fba1ef28aea74b4ff8299bde) 协调导航、详情和行选择的过渡。[构建 25](../build-25-navigation.md) [`3416f7f`](https://github.com/wondersus/PluginShelf/commit/3416f7fd0ab2bb059d58fddbc1925f487b350961) 复用原生页面并隔离导航动画。复用可以减少切页时的重建，随之要解决隐藏表格占用内存的问题。
- [构建 26](../build-26-resource-efficiency.md) [`b08c121`](https://github.com/wondersus/PluginShelf/commit/b08c12154a9ac49aed199dc151d6accc146d495d) 减少扫描、列表更新等环节的重复工作。[构建 27](../1.0.0-release.md) [`a530dbb`](https://github.com/wondersus/PluginShelf/commit/a530dbb8219f98f67ab5beb44a0afbec8105f67c) 对应正式版 1.0.0，提供面向 Apple 芯片和 Intel 的 ZIP、PKG，最低系统为 macOS 15。[用户发行说明](../release-1.0.0.md)和开发验收记录回答的是不同问题，追查签名或兼容性时应保留原构建号。

### 构建 28 至 30 的一次修正

这是本项目很有参考价值的 UI 回归。初始症状是开合侧栏时主内容反复排版。原生分隔视图在约 215 毫秒内连续报告十几种宽度。每次都给 SwiftUI 写入新宽度，工具栏、表格和详情都会参与布局。

1. [构建 28](../build-28-sidebar-reveal.md) [`1fa10f3`](https://github.com/wondersus/PluginShelf/commit/1fa10f3dc5f9c36e878e96ccee164dc07f45f809) 让活动页过渡期间维持较宽布局，由视口临时裁剪。M4 Pro、macOS 15.5 上加载 3,600 条合成插件，每版各 8 次展开与收起。主内容的不同布局宽度中位数从 14 降到 2，展开首次位移中位数从 50.35 降至 21.68 毫秒。录屏却显示右侧按钮在侧栏到位之后还被裁掉。
2. [构建 29](../build-29-sidebar-and-memory.md) [`579aa85`](https://github.com/wondersus/PluginShelf/commit/579aa85beb6d6c93e7a4173e75c03251c447e5a6) 改为跟随实际视口连续布局，原生侧栏采用 180 毫秒过渡。新一轮配对中，展开完整到位中位数从 249.16 降到 196.25 毫秒，首次位移却从 25.11 增至 53.22 毫秒。两轮对照中构建 28 的数值也有变化，应在同一轮内比较。此版还把选择、搜索与滚动位置移往可重建的状态，导航暂停 700 毫秒后释放隐藏页面。
3. [构建 30](../build-30-sidebar-and-memory.md) [`024f5ce`](https://github.com/wondersus/PluginShelf/commit/024f5ce89be8f1f543aaca5a19d50bdbfff84177) 发现活动页和它的视口可能同时偏离窗口。换成以窗口内容区为参照后，构建 29 一次窄窗展开出现 9 个错误采样，最大偏差 99.5 点。修正方案在 AppKit 刚插入分隔线时只调整位置，等侧栏真正改变宽度再重排。构建 30 的 1,019 次窗口边缘采样对齐，另用 130 帧画面检查详情卡片右边距。

这里的经验可以直接用于新动画。确定用户盯着的边缘，选一个不会跟着错误一起移动的参照，再分别测启动、运动、到位和反向切换。仅减少布局次数，可能把原本可度量的等待变成肉眼可见的裁切。

## 三、独立维护后的逐构建索引

分叉点为上游构建 30 的 `024f5ce89be8f1f543aaca5a19d50bdbfff84177`。独立版从构建 31 开始维护自己的应用标识、偏好、恢复记录、归档和发布流程。两套记录可以分开保存，但用户选择的实际插件和安装包仍可能是同一份。遇到迁移问题，请先核对运行的是哪一份应用、哪一套记录以及磁盘上文件的现状。

### 构建 31 至 38 · 身份、交互与文件操作

| 版本（构建） | 历史入口 | 变更与回归重点 |
| --- | --- | --- |
| 1.0.1（31） | [`71acd23`](https://github.com/wondersus/PluginShelf/commit/71acd23e3621810bbf56d981f5a30c54edcd6e5c) · [独立维护验收](../build-31-independent.md) | 目录整理按源目录建立配套文件索引，安装包快照索引可恢复身份，原生列表复用行位置。执行时重新核对现场和收据 |
| 1.0.2（32） | [`fa1410f`](https://github.com/wondersus/PluginShelf/commit/fa1410fbb722a9d89559ca1adde417802788630d) · [原生动效](../build-32-motion.md) | 显示名称统一为 PluginShelf。侧栏连续反向开合以最后目标为准，选中层从当前显示位置续动，保持 890 点窄窗宽度 |
| 1.0.3（33） | [`81edabf`](https://github.com/wondersus/PluginShelf/commit/81edabf2d2da223565d3f5b37a8033133143ce26) · [工具栏](../build-33-toolbar.md) | 消除系统和应用重复提供的侧栏按钮，点击与 `⌃⌘S` 走同一套过渡 |
| 1.0.4（34） | [`4992f52`](https://github.com/wondersus/PluginShelf/commit/4992f52c1f392a05ffdc5814890eac6ac7d3b229) · [项目标识](../build-34-identity.md) | 统一应用、安装器和开发标识。迁移独立版偏好，保留上游隔离。11 个当时尚未发布的分叉后提交更新身份与提交号，上游构建 30 的提交号保留 |
| 1.1.0（35） | [`82785de`](https://github.com/wondersus/PluginShelf/commit/82785dedab0c4bf879438d76be2e312812f673e8) · [快捷键和废纸篓](../build-35-shortcuts-and-trash.md) | 主窗口增加跨页快捷键。安装包可把勾选的待整理项或已归档单项移入废纸篓，操作前确认 |
| 1.1.1（36） | [`ab8e550`](https://github.com/wondersus/PluginShelf/commit/ab8e550a0fa0bc8ac718c503a8cca1bbd19c8f5b) · [安装包快捷键](../build-36-installer-shortcuts.md) | `⌥⌘1` 至 `⌥⌘3` 切换分区，列表支持浏览、勾选、复制和定位。测试时把焦点移到搜索文本再试一次 |
| 1.1.2（37） | [`dddb85c`](https://github.com/wondersus/PluginShelf/commit/dddb85c914927a1ba3801ff05a1a9ca064ca31fa) | 收窄安装包勾选列，为文件名留空间。检查窄窗和深浅外观下鼠标与键盘能否命中同一项 |
| 1.1.3（38） | [`3aa511a`](https://github.com/wondersus/PluginShelf/commit/3aa511a90efbcb2b32a7a390491aaa5b9677ddd1) | 从 36 点收窄到 32 点，同时保留「勾选」二字。890 点窗口下要连排序指示一起看 |

**构建 31 的两种测量口径。** M2 Pro、macOS 27.2.1 同机对照中，6,000 条历史的恢复资格查询从 1459.91 降至 0.285 毫秒，计时从快照建好后开始。1,200 个合成 VST3 的整理预览从 6871.73 降至 393.99 毫秒，夹具使用收据工具替身。完整应用链接 SDK 26.5，独立 RackCore 基准使用 SDK 27.2。

同一份报告还按 30、31、30、31 交替运行原生窗口，每轮采样 16 次。3,600 行列表的单选 P50 从 10.51 变为 10.95 毫秒，滚动 P95 从 18.19 变为 21.57 毫秒。1,500 行安装包滚动 P95 从 45.12 降至 27.15 毫秒。把查询的加速倍数放到整个应用上，会掩盖应当继续调查的回归。查具体实现可从配套文件 [`f1f4d77`](https://github.com/wondersus/PluginShelf/commit/f1f4d77cc0515e93c965d7cf5588d44ea780214f)、安装包恢复 [`30d6483`](https://github.com/wondersus/PluginShelf/commit/30d64838ece370c3fa054d410b8ba770ca708f46)、原生表格 [`9cf1260`](https://github.com/wondersus/PluginShelf/commit/9cf1260fe42ff551d12d050d4beb9a8fd7f1057c) 开始。

### 构建 39 至 45 · 操作层级、动效和内存

| 版本（构建） | 历史入口 | 变更与回归重点 |
| --- | --- | --- |
| 1.2.0（39） | [`08b8ac6`](https://github.com/wondersus/PluginShelf/commit/08b8ac6bee141051036e5fb4ae58b049fb4b2b89) · [Material 设计与验收](../build-39-material.md) | 用不同表面色阶区分工作区与弹层。归档保持主强调，识别使用次强调。长路径与详情长值分别处理 |
| 1.2.1（40） | [`31f91d0`](https://github.com/wondersus/PluginShelf/commit/31f91d0c9ce65d5147294e91286dce4baaf27350) | 两个相邻行都未选中才绘制中间的分割线，避免高亮上下不对称。关闭进度窗口后识别继续 |
| 1.2.2（41） | [`cc04634`](https://github.com/wondersus/PluginShelf/commit/cc04634c285d68db4b225d3c1c533a734d92e321) | 下拉菜单从按钮边缘展开，支持连点反转、方向键和 Esc。长列表复用可见行，关闭后释放弹层，减弱动态效果时直接开合 |
| 1.2.3（42） | [`3646b77`](https://github.com/wondersus/PluginShelf/commit/3646b77ff91ba5f11813140d45255cf95e15cf60) · [切页验收](../build-42-sidebar-navigation.md) | 短暂停留时留住最近一张隐藏表格，较早的页面先回收，隐藏上限 5 秒。内存压力下立即清理 |
| 1.2.4（43） | [`da0f8d2`](https://github.com/wondersus/PluginShelf/commit/da0f8d2ec16100602c07926e16751ba1cc93b758) · [顶栏主题](../release-1.2.4.md) | 原生标题栏跟随应用深浅主题，检查外观切换时标题与工具按钮是否仍可辨认 |
| 1.2.5（44） | [`8f84b11`](https://github.com/wondersus/PluginShelf/commit/8f84b1144b37e3056468c66bb3863d6a4b2f7385) | 侧栏使用实色表面，覆盖导航、滚动区域和底部操作，减少背景透色造成的差异 |
| 1.2.6（45） | [`23a3366`](https://github.com/wondersus/PluginShelf/commit/23a3366f1687811f3de5d63886de0101f130d7f5) | 拉开顶栏与侧栏的明度。两者可以共用色系，同时保留区域边界 |

**为什么构建 42 再次改变回收时机。** 在构建 29 至 30 的策略下，连续快速切换和阅读片刻再返回会走不同路径。停顿超过 700 毫秒，常用表格也可能已经释放。构建 42 用相隔 1.15 秒的 8 次原生点击对照构建 41，合成数据同时覆盖五页。M2 Pro、macOS 27.2.1、SDK 26.5 上，从点击分发到显示回调能读到目标可见行的中位数由 116.68 降到 27.80 毫秒，回调间隔 P95 由 124.99 降到 39.38 毫秒。

代价也写在同一报告里。重建已回收的安装包页仍花了 136.78 毫秒。另一次程序化切页测试里，两版空闲 8 秒时都没有隐藏表格，进程物理内存却从 86.75 变为 93.61 MiB。复用收益集中在最近访问的页面。排查内存时，需要同时看隐藏表格数量、数据模型持有的结果和进程的实际占用。

### 构建 46 至 50 · 识别证据、发布验证与恢复

| 版本（构建） | 历史入口 | 变更与回归重点 |
| --- | --- | --- |
| 1.3.0（46） | [`91cbee6`](https://github.com/wondersus/PluginShelf/commit/91cbee6e86fad0f15a135403691bdb35bb145216) | 「排除音频插件」隐藏已确认项目。疑似和待判断项继续可见，筛选不改变磁盘内容 |
| 1.4.0（47） | [`cf3b70c`](https://github.com/wondersus/PluginShelf/commit/cf3b70c1c6a99390b4f71645bfb09d9246303739)、[`ab1c27b`](https://github.com/wondersus/PluginShelf/commit/ab1c27bd0d40d64adedd0247546882fa24db0b99) · [识别验收](../release-1.4.0.md) | 在读取上限内核对实际入口、描述资料、嵌套归档和 ZIP64。完整读取且身份与修订一致的普通文件允许复用。目录、磁盘映像和不完整结果在手动识别时重查 |
| 1.5.0（48） | [`48b4f84`](https://github.com/wondersus/PluginShelf/commit/48b4f84d749b76bc33b428a10e338f57548c4db0)、[`e3b6007`](https://github.com/wondersus/PluginShelf/commit/e3b6007e6a156ea515fdecf68293ba8bc96ebced) · [侧栏与兼容性](../release-1.5.0.md) | 鼠标点击只保留页面高亮，方向键导航保留焦点标记。区分当前页与键盘焦点，避免一次点击看起来像切换了两次 |
| 1.6.0（49） | [`cc1d66b`](https://github.com/wondersus/PluginShelf/commit/cc1d66bc4adfa1ca754ef53f55ba626afe5acfaf) · [主题与动效](../release-1.6.0.md) | 明暗主题回到蓝色，统一底部操作。下拉高亮与外框同心，分段悬停沿用自身轮廓。连续反向操作要从显示中的位置接续 |
| 1.6.1（50） | [`df960db`](https://github.com/wondersus/PluginShelf/commit/df960dbad45df67ad41838b3475a27024ad25925) · [废纸篓与首次使用](../release-1.6.1.md) | 「停用或删除…」统一入口，默认停用并保留。执行后定位批次。旧记录可直接重试移至废纸篓，满足条件时连同独立暂存目录一起移动 |

**识别提速如何解释。** 构建 46 与 47 在 macOS 27.2.1、SDK 26.5 上每版每项取 10 个样本。36 个 PKG 和 ZIP 首次识别中位数由 172.02 降至 128.51 毫秒，原样重复识别由 166.73 降至 1.95 毫秒。另有 72 个缺少有效载荷的小型 PKG，首次判断从 438.21 降至 12.48 毫秒。三组数据分别反映实际内容检查、合格结果复用和无效输入处理。两版校验值一致说明这批输入的结果可比。估算真实误报率和漏报率还需要独立标注、按格式和厂商分层的样本。

**兼容性验证看哪一条历史。** 构建 47 之后，[`b2a5f71`](https://github.com/wondersus/PluginShelf/commit/b2a5f71022c7a9b8060332263737af4b17c19fa9) 将已发布构建在两种运行系统上的验证分开，[`02d4453`](https://github.com/wondersus/PluginShelf/commit/02d44536ff5ac78512d559a8039b98f853c5341a) 为托管 macOS 上的 AU 注册对照增加机器范围重试。查旧失败通知时，先对应提交、分支或标签、尝试次数，再区分失败、取消、跳过。若对照 AU 本身无法注册，就无法依据后续不可见推断隐藏生效。构建 48 的报告记录同一份通用包在 macOS 15 和 27 上通过，结论限于那份产物。构建 49 的记录列出原生窗口 127 项通过、16 项按配置跳过。

**构建 50 为什么调整移动对象。** 已停用插件进入恢复区以后，原始位置、暂存文件和用户专属外层目录各有不同的移动条件。用户可能可以移动外层目录，却没有权限从里面单独移出插件。应用优先尝试移动插件。遇到特定权限错误后，重新核对目录所有者、权限、身份、锁定状态和目录内容。只有目录内恰好是目标插件且检查通过，才尝试把这一层目录交给系统废纸篓。多一个隐藏文件也要停止这条回退路径。完整条件和中断边界见[暂存与恢复手册](vault.md)。

构建 50 保留原有恢复记录格式。用户可以从旧批次直接重试，废纸篓里可能看到一个编号目录。「批量授权移动」覆盖暂存和恢复原位，这次重试没有修改权限，也没有引入完全磁盘访问要求。[本地验收](../release-1.6.1.md)在 macOS 27.3、SDK 26.5、Apple 芯片上通过 130 项，按配置跳过 16 项。拒绝移动通过合成插件、模拟废纸篓与只读目录实验验证。仍有一次 AppKit 表格代理重入警告，报告问题的旧版 Mac 和真实插件组合尚待现场验证。

## 四、如何用这些历史定位下一次回归

下面的 Git 命令只读取已有对象。浅克隆或不带旧标签的副本可能缺少部分节点。优先使用正文中的提交链接查看历史，避免为了浏览旧代码改变当前工作树。

```sh
git log --reverse --format='%h %s' df960db -- Resources/Info.plist
git show 024f5ce:Resources/Info.plist
git diff --stat 024f5ce 71acd23 -- Sources Tests
git log --oneline --ancestry-path 024f5ce..df960db
git diff cc1d66b df960db -- Sources Tests
```

- **用户说升级后列表乱了。** 先区分筛选结果、排序、勾选、焦点和当前可见行。取一组有同名、不同格式、重名路径末段的合成文件，比较前后两版最终要操作的身份集合。需要分辨原生表格复用时，再增加滚动、页面回收和重建。
- **用户说新版本更慢。** 把用户动作转换成可观测的起止点。在同机、同 SDK、同一组输入下交替运行两个构建，分别记录冷启动和复用结果、样本量、P50、P95、结果校验值。首次看到反馈和最终完成都要计时。耗时改善却改变结果时，优先调查语义变化。
- **用户说文件无法恢复或删除。** 先区分安装包归档、插件暂存、恢复原位和移入废纸篓。记录状态、失败阶段和去除个人信息的错误类别。用隔离目录复现单项成功、混合失败和中断重启，保留原始恢复记录。不要为复现旧行为在用户真实插件上来回移动文件。
- **交给下一位维护者或 AI。** 一条可复核的结论应给出起止提交、数据规模与组成、实际系统和 SDK、复现动作、预期与实测、支持它的测试或报告、仍缺的环境。没有覆盖的分支直接写明。这样即使临时产物已经回收，后续仍能沿源码与方法重建证据。
