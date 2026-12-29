# 06 · 原生界面、交互与动画

[手册目录](README.md) · [架构](architecture.md) · [性能实验](performance.md) · [界面规范](../material-design.md)

从一个真实交互入手。用户在插件库搜到产品，点击 VST3，只选中一个版本，在右侧核对路径，再决定能否删除。这里有四种独立含义的蓝色高亮，分别表示当前页面、筛选条件、表格选中项和正在接收键盘输入的控件。让用户能看清每一次变化，需要把状态语义、命中区域和图形几何分别理顺。

![合成插件库中的格式筛选、行选择与文件检查器](../media/plugin-library.png)

截图使用合成插件。图中 Copper Delay 有两种格式，右侧反映当前选中的 VST3。若产品相同而格式不同，详情、菜单和底部操作都应服从实际选中的那一行。

## 一、窗口如何分工

- [PluginShelfApp](../../Sources/PluginShelf/PluginShelfApp.swift) 创建窗口、环境和菜单命令。先查它能判断命令由工具栏、当前页面还是系统菜单发起。窗口本身保留系统的缩放、分栏和快捷键语义。
- [ShelfDesign](../../Sources/PluginShelf/ShelfDesign.swift) 定义颜色角色、形状、按钮和分段控件等共用元素。[ShelfAppearance](../../Sources/PluginShelf/ShelfAppearance.swift) 处理外观选择和存储。[ShelfTypography](../../Sources/PluginShelf/ShelfTypography.swift) 管理字体回退。
- [ShelfGlass](../../Sources/PluginShelf/ShelfGlass.swift) 统一控件材质。相邻的独立按钮用 `shelfGlassGroup()` 分组。侧栏和底栏通过 `shelfSharesSurface` 共用外层材质。分段控件独立管理材质，外侧不叠加玻璃。弹窗用 `shelfDialogButton` 保留按钮角色与键盘操作。低版本系统或需要实色边界时使用原有底色与标准按钮。
- 插件库和安装包列表共用 [ShelfNativeTable](../../Sources/PluginShelf/ShelfNativeTable.swift)。表头直接使用各列的排序规则。顺序变化时重新匹配选区，勾选和识别结果更新时只重绘可见单元格。[ShelfRowSelection](../../Sources/PluginShelf/ShelfRowSelection.swift) 管理选择的显示。
- [ShelfChoiceTrack](../../Sources/PluginShelf/ShelfChoiceTrack.swift) 封装系统标签式分段控件与低版本拖选。[ShelfDropdown](../../Sources/PluginShelf/ShelfDropdown.swift) 管理屏幕上的临时面板与键盘导航。
- [ShelfPageViewport](../../Sources/PluginShelf/ShelfPageViewport.swift) 管理页面的原生宿主和几何变化。[ShelfMotion](../../Sources/PluginShelf/ShelfMotion.swift) 集中常用时间参数和到达效果。

在这套分工中，决定用户选了什么的对象要比动画长寿。即使系统关闭动画，选择、键盘焦点、状态文字、确认弹窗和文件目标仍要完整。需要频繁变动的几何尽量交给合成层，状态更新保留在能解释行为的组件内。

## 二、把颜色当成有职责的值

下表取构建 53 常规对比度的基础色，实际控件还会混入悬停、按压、描边与禁用状态。截图取色会受颜色空间、屏幕和抗锯齿影响。更新主题以代码定义为准。

| 角色 | 浅色 | 深色 | 使用时的判断 |
| --- | --- | --- | --- |
| surface | `#F0F6FA` | `#101A21` | 工作区、设置和弹窗 |
| toolbarSurface | `#D1E3EE` | `#2B4555` | 原生工具栏背景 |
| sidebarSurface | `#E2EEF5` | `#1C303B` | 侧栏背景，和工具栏保持明度差 |
| panel | `#FCFEFF` | `#192730` | 表格、内容列表和分段选中项 |
| container | `#E4EFF5` | `#20333E` | 详情面板等内容容器 |
| containerHigh | `#D9E9F1` | `#2B414D` | 可交互控件的实色底板 |
| primary | `#005F92` | `#8AD1FF` | 主操作、图标、带色菜单文字和焦点 |
| controlAccent | `#00699E` | `#0873A5` | 带白色文字或滑块的系统控件 |
| primaryContainer | `#C5E7FA` | `#164F70` | 当前选择的大面积底色，文字使用 onPrimaryContainer |

系统管理标题栏、工具栏和分栏侧边栏。[ShelfActionBar](../../Sources/PluginShelf/ShelfActionBar.swift) 给底部命令留出独立布局空间，宽度和位置由各页决定。厂商等长菜单由 `ShelfDropdown` 的非激活面板管理。在 SwiftUI 7 SDK 和 macOS 26 以上，命令栏通过 `glassEffect` 渲染，菜单滚动内容交给 `NSGlassEffectView`。旧版 SDK 或系统回退到实色。降低透明度、增强对比度或启用支持的显示边框设置时，`ShelfColors.solidChrome` 也会启用实色。菜单层切换复用原滚动视图，搜索框保留当前文本编辑器。

在主色上统一套白字可能让深色主题的浅蓝按钮失去对比。检查一个颜色变化时，应同时观察底色、文字、图标、边框、关掉颜色后还存在的标记。分段选项用独立轮廓显示选区，表格有选中区域，菜单区分焦点和勾选，错误也保留文字。主题变化后传给 CALayer 的 CGColor 需要刷新。动态 NSColor 一旦解析为具体 CGColor 就不能只依赖环境自动切换。

[ShelfSettings](../../Sources/PluginShelf/ShelfSettings.swift) 由原生 Settings 场景打开，与主窗口共用外观和两个详情面板的偏好。启动页按固定标识保存，仅在创建 Model 时读取，未知值回退到插件库。关闭应用内的减少动态效果时，继续遵循系统设置。

`shelfAppearanceMode` 保存外观偏好。检查系统跟随、显式浅色和显式深色时，既看主窗口，也看已打开的面板、列表复用行和刚从后台切回的页面。原生控件与 SwiftUI 各有自己的外观生效时机，主题错一帧时先检查取色时使用的窗口环境与旧 layer。

字体优先使用本地可用的 Smartisan Compact CNS 或 Compact 字体，并有苹方与系统字体回退。用户自备的字体目录为 `~/Library/Application Support/PluginShelf/Fonts`。加载限定扩展名和字形描述，按当前进程注册。发布物不附送商业字体。紧凑布局必须能在没有这些字体的干净系统上运行。用长厂商、混合数字版本、中文格式名和带重音字母验证，避免仅对自己的显示器做固定宽度微调。

## 三、窗口缩窄时优先保留什么

[LibraryView](../../Sources/PluginShelf/LibraryView.swift) 按内容区计算布局。窗口最小尺寸 890 × 560 并不能保证主表还有 890 点。侧栏、外边距、检查器和间隔都要占用宽度。复现折行问题时记录看到的侧栏和检查器状态。

| 条件 | 调整 | 需要继续成立的行为 |
| --- | --- | --- |
| 可用内容宽度小于 700 点 | 筛选区上下排布 | 清除条件的操作仍可发现，搜索框保留可编辑宽度 |
| 显示详情检查器 | 宽度按可用宽度 30% 计算，限制在 202 至 272 点 | 真实路径和格式仍能核对，操作按钮能点击 |
| 安装包表格宽度小于 470 点 | 隐藏大小和修改日期 | 详情面板仍可查看，两列恢复时沿用原先顺序 |
| 插件库表格宽度小于 716 点 | 使用紧凑列布局 | 当前排序和选中项仍然有效 |
| 显示检查器且表宽小于 510 点 | 进一步收缩表格 | 不得用列位置代替列身份 |
| 分段组无法放下所有文本 | `ShelfAdaptiveChoices` 通过 `ViewThatFits` 使用菜单 | 选择值、标题和键盘语义保持一致 |

选项布局变化时先决定本次布局的最终几何，再把它提供给图层。窗口实时调整期间不追逐每一个中间坐标。排查某个宽度时画面闪动，应在临界值上下各移动一两个点，观察是否存在“先改变内容宽度又反过来改变自身布局”的循环。

`ShelfSearchField` 在编辑器、图标和清除按钮的共同容器上应用一层玻璃。只给背景加材质时，玻璃组可能把输入文字也合成到模糊层中。更换外观和对比度时保留同一个编辑器，⌘F 不打断输入法组字。

## 四、由谁处理分段拖动

插件格式、安装包页面与分类、识别结果、停用处理方式和设置外观都通过 `ShelfChoices` 传入标题、稳定的值和原绑定。选中文字保持居中。窄窗在放不下整组时由 `ShelfAdaptiveChoices` 换成菜单，保留原选中状态和菜单内的勾。

### 系统控件

macOS 27 默认使用 [NSSegmentedControl.Role.tabs](https://developer.apple.com/documentation/appkit/nssegmentedcontrol/role-swift.enum/tabs) 与 `.selectOne`。AppKit 管理按下、拖动、反向、放手和辅助功能，外层不再添加玻璃或拦截手势。SwiftUI 宿主显式给出 `.controlSize(.large)` 和固定理想尺寸。在本机只设置 AppKit 大小会被宿主重设为 24 点，切换页面的短条还会被多余空间拉长。

SDK 27 使用有类型的 `.tabs`。项目脚本以 SDK 26 构建时，代码在 macOS 27 确认存在公开的 `setRole:` 后设置公开枚举值 1。运行系统和构建 SDK 要分别判断。只有终点对应的值变化才写回，协调器随视图更新绑定与选项，标题计数改变时不替换控件。

### 兼容控件

较早系统或开启「减少动态效果」时，`ShelfLegacyChoices` 保留 SwiftUI 按钮的键盘和辅助功能语义。`ShelfChoiceSlider` 按实际边界处理拖动，AppKit 的 `Track` 负责绘制。macOS 26 在可用时只在滑块移动处显示一个可复用的 `NSGlassEffectView`。低版本、降低透明度和增强对比度使用实色。

1. 每个矩形内缩描边宽度的一半，圆角半径取内缩后高度的一半。选中层与悬停层复用同一轮廓，悬停只更新填充。
2. 拖动时保留初始抓取位置，随着离开起点逐渐将滑块中心对准指针。根据相邻两项中心的距离比例插值宽度，中间略微伸展。持续拖动时直接更新路径，交给合成器处理放手后的吸附。减少动态效果时只显示目标项。
3. 松手时通过原绑定提交一次。拖出轨道松手则保留原值。预览不执行分类扫描、页面切换、外观保存或文件操作。

原生路径由 `nativeFormatTabsCommitOneDragAndCancelOutsideTheTrack` 检查控件、标题和动作次数。兼容路径由 `formatChoiceDragTracksInBetweenSlotsAndCommitsOnlyOnRelease` 发送窗口鼠标事件，检查段与段之间的位置、途中反向、松手提交次数、越界取消和减少动态效果。

### 兼容控件的快速连续点击

`update` 关闭 Core Animation 隐式动作，只给需要变化的属性安装显式动画。按压形变的时长为 0.09 秒。同一布局内选择变化的时长为 `min(0.22, 0.14 + abs(两格中心横向距离) / 4000)` 秒。跨 80 点约 160 毫秒，跨 320 点及以上最多 220 毫秒。颜色过渡约 120 毫秒。标准贝塞尔控制点是 `(0.2, 0, 0, 1)`。

动画中途改选时读取 presentation layer 的当前值作为新起点，最终值仍写在 model layer。持续使用同一动画键替换上一次插值。若每次都拿上一个逻辑目标当起点，手指快速从 AU 划过 VST2 再点 CLAP 时会看到停顿后突然跳动。若只添加动画而忘记写最终值，动画移除后会弹回老位置。

配色或布局发生变化、窗口隐藏、实时缩放或系统减弱动态效果生效时，不继续依赖旧坐标插值。屏幕缩放倍率变化同步更新文字与图层的比例。检查 [MotionTests](../../Tests/PluginShelfTests/MotionTests.swift) 中的 `formatChoicesRetargetOneHighlightAndRespectReducedMotion` 和 `formatChoiceHoverChangesOnlyTheFillOfTheExistingOutline`，一个覆盖运动中改变目标，另一个约束悬停只改填充。

## 五、下拉面板的几何、生命周期与键盘

打开新菜单时重新绑定当前操作及勾选状态。调整面板尺寸前先同步行数，防止 AppKit 在改尺寸时回调上个子菜单的行号。只在所属面板内接管方向键，输入法组字期间由输入法处理。

厂商和类型可以快速来回切换，候选数量可能从两行变为数百行。`ShelfDropdown` 使用原生面板和表格控制滚动与复用。计算屏幕空间时要考虑可见区域，留出边缘，容纳不下时选择可用方向和高度，长列表滚动。菜单当前勾选项代表已提交的筛选条件，键盘焦点只是下一次准备提交的位置。移动焦点不应提前清除勾。

**圆角必须以同一个圆心推导。** 外框半径 16 点，内容边距 6 点，行高亮再内缩 1 点，高亮半径等于 9 点。以 2 点线宽绘制边线时，中心线还要内移 1 点，半径变为 8 点。这样同角度的法向间距才接近一致。只把两个圆角都设为 16，内层会在角上明显向里缩。先对齐圆角曲线类型，再算内缩值，最后核对描边落点。

展开时约 180 毫秒完成几何变化，透明度在约 105 毫秒到达。收起约 100 毫秒。关闭动作记录一次 generation，结束回调只有当前代次仍匹配且已经关闭才执行清理。若刚关 A 就重新打开，这个检查防止旧 completion 把新面板一并移除。用户按 Esc、点击面板外部和切换其他菜单都应走同一套收尾逻辑。

在 [DropdownMotionTests](../../Tests/PluginShelfTests/DropdownMotionTests.swift) 中按顺序检查面板归属、键盘焦点移动时的勾选、减少动态效果下长列表的位置。新增菜单若只实现鼠标点击，很容易漏掉键盘移动后再按 Esc 的恢复路径。

## 六、侧栏、页面切换与占用

[侧栏导航](../../Sources/PluginShelf/ShelfSidebarNavigation.swift) 从当前选中项取得锚点，绘制一个统一高亮。鼠标操作遵从基本点击，按下时不会为每个选项另画一条键盘指示。键盘焦点满足条件时才显示相应提示。侧栏行高 42 点。跨行高亮的时长按 `min(0.18, 0.09 + abs(纵向距离) / 2000)` 秒计算。程序化切页、菜单命令和侧栏点击共享最终选择。

[侧栏开合](../../Sources/PluginShelf/ShelfSidebarToggle.swift) 与切换页面不同。开合会使分栏改变可见边界，需要协调原生分栏和内容位置。快速连按时避免同时运行两次互相冲突的开合。检查时沿原生分隔线逐帧看内容边缘，避免把整页淡出掩盖几何错误。

`ShelfPageViewport` 给各页面保留独立的 NSHostingView。当前页面参与展示，短期返回时能直接复用前一页，长时间离开的页面则回收。过期时间由 `inactiveDeadlines` 决定。

- 最近离开的页面最多保留约 5 秒。更早离开的页面取“各自离开后 5 秒”和“最近离开后 700 毫秒”中的较早值。
- 例如在第 0 秒离开插件库，第 0.2 秒离开安装收据。没有新的切换时，插件库约第 0.9 秒可回收，安装收据约第 5.2 秒可回收。计时任务由调度器执行，实际触发允许延后。
- 收到内存压力时尽快丢弃非活动页面。恢复时按滚动文档类型和原点匹配，安装包子页也要区分。若停放时安装包已切换到另一子页，不能把旧页错误地展示出来。
- 数据刷新、行数缩减、表格列宽变化可能改变可滚动范围。先准备当前页面，再把目标位置限制在当前可用范围，避免恢复到空白处。

从“切页慢”定位到改动前，分开测首次进入、短时返回、快速循环、闲置后重建和开合分栏。只测返回上一页会把缓存命中误当成所有页面都快。测试用例 `libraryKeepsSelectionAndScrollPositionAfterIdlePageEviction` 已覆盖一个重建场景。构建 50 本机这个用例通过，AppKit 仍报告表格代理重入警告。后续排查时关注表格正在向数据源取行时是否再次触发布局或选择更新。

## 七、表格为什么会出现上面有线、下面没线

在原生表格中，视觉上位于一行上方的线往往由前一行绘制。若只让选中行隐藏自己的底边，前一行仍会把分隔线画在选中背景上方。正确的判断对象是**相邻两行之间的边界**。当前行或相邻目标行已选中时，边界都应让位给高亮。检查第一行、最后一行、相邻多选和隔行多选。选择变化后相关相邻行也必须得到更新。

数据源一侧，`NSViewRepresentable` 把新的行、列、配色和选中集合交给协调器。内容或列结构变化才做相应更新，只有保护路径或内容修订变化时优先刷新受影响的可见内容。路径集合与行号映射随当前排序和筛选变化。程序设置选择时使用防回写标志，避免委托把同一次设置当成一次新的用户输入。复用前清除上一个对象残留的动画，不能让滚动回来的一行带着另一行的选中颜色。

原生行高亮使用可见图层短淡入淡出。检查复用时可先连续多选，再快速滚动数屏，重新排序并回到顶部。观察选中的路径、勾选的对象、详情显示和右键菜单目标是否一致。安装包列表的勾选与行选择有各自目的，不能因为两者有时指向同一个文件就合并。

## 八、一次删除确认应该给用户什么信息

![合成样本中可处理的 VST3 与受保护的 AU](../media/removal-preview.png)

[确认界面](../../Sources/PluginShelf/ShelfSheets.swift) 从上到下需要回答四个问题。选择会影响哪些文件，哪些因保护而保留，点下主按钮之后文件归谁管理，是否需要额外授权。按钮数量应来自最终可执行集合。即使只选一个插件，也要能从可见文字读出格式和处理方式。确认前取消不会发起移动。执行中停止只阻止后续可取消的操作。

处理失败后保留可继续操作的批次和条目，比只有一个无法定位的弹窗更有帮助。文件权限、锁、身份变化和冲突的下一步不同，具体决策见 [文件事务与恢复](vault.md)。对于安装包识别，关闭报告窗口只应影响展示，用户必须能从 [识别报告](../../Sources/PluginShelf/InstallerManagement/PluginRecognitionSheet.swift) 再次进入原任务。

## 九、按现象选择最少的检查

| 现象 | 先观察 | 对应用例 |
| --- | --- | --- |
| 快捷键把输入框文字当成文件操作 | firstResponder 和菜单启用条件 | [KeyboardTests](../../Tests/PluginShelfTests/KeyboardTests.swift)、[InstallerKeyboardTests](../../Tests/PluginShelfTests/InstallerKeyboardTests.swift) |
| 鼠标和菜单切页后亮着不同的行 | 唯一选择源、锚点和键盘焦点 | [SidebarSelectionTests](../../Tests/PluginShelfTests/SidebarSelectionTests.swift) |
| 快速切换出现两份菜单 | panel 数量、关闭回调的代次 | [DropdownMotionTests](../../Tests/PluginShelfTests/DropdownMotionTests.swift) |
| 复用行残留勾选或背景 | 行身份、重新配置和旧动画 | [FileRowRenderingTests](../../Tests/PluginShelfTests/FileRowRenderingTests.swift)、[MotionTests](../../Tests/PluginShelfTests/MotionTests.swift) |
| 重建后回到第一页或丢选择 | 文档类型、滚动原点和模型持有期 | [NavigationDataTests](../../Tests/PluginShelfTests/NavigationDataTests.swift)、[InstallerNavigationTests](../../Tests/PluginShelfTests/InstallerNavigationTests.swift) |
| 主题切换时某个角落不换色 | NSAppearance、palette 与已解析 CGColor | [AppearanceIntegrationTests](../../Tests/PluginShelfTests/AppearanceIntegrationTests.swift) |

界面验收时先完成一次不依赖鼠标的流程。接着用鼠标触发、快速改选、在动画中关闭侧栏，并在减弱动态效果下重复对应变化。若用例需要登录桌面，先确认测试确实在执行。渲染截图可以对齐布局，无法说明动画中途重定向是否自然。
