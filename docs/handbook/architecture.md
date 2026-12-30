# 02 · 从进程启动到状态落盘

[手册目录](README.md) · [使用流程](workflows.md) · [插件库算法](catalog.md) · [安装包算法](installers.md)

第一次读这个仓库时，建议在两处各停一下。先看 [Package.swift](../../Package.swift) 的依赖方向，再看 [PluginShelfApp.swift](../../Sources/PluginShelf/PluginShelfApp.swift) 的实例创建位置。前者决定编译时谁可以调用谁，后者决定用户切换页面、切换目录或关闭弹窗以后，什么东西还能活着。架构中最值得保留的约束是让不可丢的状态比显示它的页面活得更久。

## 一、编译边界

```mermaid
flowchart TD
    App["PluginShelf · App 入口及窗口"] --> Rack["RackCore · 已安装文件与恢复记录"]
    App --> Flow["InstallerShelfWorkflow · 安装包交互状态"]
    App --> Core["InstallerShelfCore · 扫描、检查和归档"]
    Flow --> Core
    Core --> Lib["CArchive · 系统库接口"]
    RackTests["RackCoreTests"] --> Rack
    InstTests["InstallerShelfTests"] --> Flow
    InstTests --> Core
    UITests["PluginShelfTests"] --> App
```

图中测试目标只画主要关系。`PluginShelfTests` 也直接依赖两个安装包模块和 RackCore。包声明使用 Swift tools 5.9，运行平台从 macOS 15.0 开始。实际运行测试要有 Swift Testing。没有后台服务或网络账户才能工作的前提。系统库通过 [CArchive](../../Sources/CArchive/) 接入，智能识别的核心可以在本地对合成样本运行。

| 提出的问题 | 负责计算的人 | 决定何时展示的人 | 不应承担的工作 |
| --- | --- | --- | --- |
| 这份 VST3 的厂商是谁 | [Library](../../Sources/RackCore/Library.swift) 和 [Catalog](../../Sources/RackCore/Catalog.swift) | [CatalogModel](../../Sources/PluginShelf/CatalogModel.swift) | 单元格渲染时重新遍历磁盘 |
| 列表是否要显示安装时间 | [Receipts](../../Sources/RackCore/Receipts.swift) 找证据 | [Model](../../Sources/PluginShelf/Model.swift) 合并日期 | 等所有收据读完才显示插件 |
| 当前批次可以恢复哪一项 | [Vault](../../Sources/RackCore/Vault.swift) 核对真实文件 | [ManagementViews](../../Sources/PluginShelf/ManagementViews.swift) | 从行颜色推断文件存在 |
| 压缩包里可能有哪些插件 | [AudioPluginInspector](../../Sources/InstallerShelfCore/AudioPluginInspector.swift) | [ShelfModel](../../Sources/InstallerShelfWorkflow/ShelfModel.swift) 和报告 | 运行压缩包内的程序验证猜测 |
| 某个安装包能否撤销归档 | [ShelfStore](../../Sources/InstallerShelfCore/ShelfStore.swift) | 安装包整理记录 | 用插件库的批次 ID 猜归档路径 |

写一个新功能之前，先把输入写成值，把磁盘副作用标出来。能给定一组结构体就算出结果的逻辑，放在对应核心模块更容易测试。何时取消旧结果、何时弹确认框、切换页面后该保留什么，留在负责该流程的模型里。画一个按钮只需读取最终可见状态并发送意图。

## 二、启动和身份

`Launcher.main` 在主线程判断启动参数。含 `--check` 时只走标准位置的插件扫描，打印插件数量、警告与厂商和类型来源概况。它不会验证窗口、收据、安装包归档、管理员移动或 Finder 废纸篓。检查报告里若含文件名或路径，公开前要脱敏。普通启动进入 `PluginShelfApp.main`。

`PluginShelfIdentity` 贯穿三条独立路径。

1. 程序显示名是 PluginShelf。包标识为 `org.pluginshelf.independent.desktop`。正常打包启动时系统给出该域的标准偏好。在仓库里直接运行可执行文件时，代码会尝试显式打开同名域。调试启动不意味着获得一份空白设置。
2. 插件逻辑显式构造 `Layout(store:)`，存储根在 `~/Library/Application Support/PluginShelf Independent/`。直接拿 `Layout()` 的默认值代替这里的注入，可能读到另一个运行目录。项目目录改名和运行数据迁移是两件独立的事。
3. 安装包的 `ShelfLocations` 使用自己的下载位置、上述根目录下的 `Installers/` 和独立的归档命名空间。被归档的文件放在管理目录的归档位置。只备份应用支持目录无法备齐安装包原件。

[项目指南](../project.md) 列出实际路径。写测试时把 Layout、ShelfLocations、偏好域和模拟系统操作一起换成测试资源。把当前目录切到临时目录仍然会得到当前用户的家目录，尤其要注意对真实收据、音频宿主和废纸篓的访问。

## 三、窗口和对象所有权

`PluginShelfApp` 的 `@State` 持有 `@MainActor @Observable Model`，通过环境传给窗口。`@StateObject` 持有安装包的 `ShelfModel`，通过环境对象传入。`@AppStorage` 持有外观偏好。`ShelfWindow` 组织分栏与内容，窗口最小 890 × 560，默认 1280 × 760。首次挂载时，只有 `inventoryReady` 还没准备好才启动库扫描。

安装包的高亮行由 `ShelfModel.selectedItemID` 访问独立的 Observation 状态，勾选集合仍由安装包工作流管理。隐藏详情时，文件列表也必须读取高亮行，才能接收键盘或程序发起的选中变化。只订阅 `objectWillChange` 的视图不会因光标移动重绘。

每次收据扫描持有独立的 `ReceiptScanStatus`。后台工作只写入这次扫描的最新文案。视图停放时保留扫描任务，只有当前收据页的进度文字订阅更新。切回页面时读取最新值。若刷新取消了旧任务，它持有的状态与新一轮分离。

`CatalogResults` 用当前库存与行号表达选区。全选先逐项核对成员，不能用数量相等代替身份相等。稀疏选择只在位置表无重复时使用索引。生成文件操作输入时再取得实际数组，顺序与当前显示一致。

`Page` 代表五个主页面。用户看到的顺序取自 [ShelfSidebarNavigation](../../Sources/PluginShelf/ShelfSidebarNavigation.swift) 的 `order`。枚举声明把安装包放在末尾，界面第三项却是安装包。这解释了为什么新的 ⌘数字快捷键必须从 `order` 派生。安装包内部还有 `ShelfPage` 区分待整理、已归档、整理记录。外层路由和内层子页共同决定可见内容。

| 生命周期 | 数据举例 | 离开页面后的要求 |
| --- | --- | --- |
| 一次输入与绘制 | 指针是否悬停、按压的分段、当前动画呈现值 | 可以随视图销毁，不能因此提交文件操作 |
| 一次页面往返 | 滚动原点、表格选择锚点、搜索焦点请求 | 重建时校验文档类型、当前项目和焦点归属 |
| 一次运行 | 插件库存、已选路径、安装包快照、识别会话、后台任务 | 页面不可见时仍可更新，回来要看到当前快照 |
| 跨运行设置 | 主题、保护与忽略规则、收藏、分类覆盖 | 读写指定偏好域，旧键需要兼容或迁移 |
| 跨运行事实 | 基准 JSON、批次记录、实际暂存文件、归档记录 | 用磁盘身份确认，应用重启、突然退出和重装都要考虑 |

页面回收只解决显示对象占用。`Model.selected`、`ShelfModel` 中的勾选、已写入的文件记录各有自己的寿命。若重建页面就退出识别，先检查是不是把任务错误地绑在某个视图的 `.task` 上。若重建后按钮处理了另一批文件，先检查是不是只存了行号。

## 四、第一次扫描的先后关系

```mermaid
sequenceDiagram
    participant V as 主窗口
    participant M as Model 主线程
    participant W as 后台工作
    participant D as 磁盘和系统收据
    V->>M: start
    M->>W: 读取已保存基准
    W->>D: baseline.json 若存在
    M->>W: reloadInventory 传输入快照
    W->>D: scan 标准根目录
    W-->>M: Inventory、CatalogData、排序索引
    M-->>V: 发布库存并收缩选择
    M->>W: 读取恢复历史
    W-->>M: 批次和警告
    M->>W: loadReceipts 启动独立任务
    W-->>M: 节流进度与路径日期
    M->>W: 补日期并准备必要排序
    W-->>M: 版本匹配才安装新索引
    M-->>V: 收据与日期就绪
```

### 初始基准和主动刷新

`refresh(readSavedBaseline:)` 首先检查 `busy`，取消旧的收据与详情任务，清理上次的选中收据、候选集和就绪标志。启动阶段会尝试读取保存过的基准。基准文件不存在可以继续，解码失败会向用户报告。普通刷新不用把“重载基准”当成副作用。用户可能刚刚保存了新的比较起点。

`reloadInventory` 在主线程复制布局、版本号、收据日期、覆盖、收藏和排序值。后台完成磁盘扫描，生成展示数据与排序下标。回来时，无论排序缓存能否沿用，扫描到的库存都要发布。发布前先比较捕获的版本与当前版本，只有匹配才安装预先计算的索引。现有选中路径与新库存 ID 取交集，避免把已消失的文件继续放入下一次计划。

### 为什么收据单独跑

用户先需要知道“哪些插件存在”，之后才需要知道“哪天安装”。两件事依赖的输入不同。`loadReceipts` 用 `receiptReady` 与 `scanningReceipts` 避免重复开始，给任务分配 `receiptScanID`。发现收据的回调可能十分频繁，`ProgressCadence` 使用受锁保护的单调时间，通常至少隔 80 毫秒才转发一次。最终进度允许直接发送。回到主线程还要比对扫描 ID，防止上个任务的最后一条进度污染新任务。

对每张有日期的收据，把它列出的插件路径映射到日期。同一路径出现多次时取较新值。得到的字典可比所有收据文件列表更直接地驱动展示。它说明系统收据曾记录过这条路径，无法证明当前文件内容仍与当时完全相同。

### 一个必须保留的竞态处理

假设后台在第 20 版数据上填充收据日期，用户同时把某个产品加入收藏，模型版本变为 21。直接用刚算好的第 20 版索引整体替换缓存会丢掉刚更新的展示。`prepareCatalog(receiptDates:)` 在 `while receiptDates != dates` 中捕获当前输入，复用已有数据时只改日期。按日期排序要重建顺序，其余条件满足时可沿用已有顺序。工作返回后先检查取消，再检查版本。版本已变就拿最新输入重算，匹配时一次安装日期和缓存。

这里没有在锁里遍历几千个文件。主线程只管理可观察状态与发布时机。后台任务拿值快照工作。版本号保护结果的新鲜度，文件身份保护执行时的真实对象，这两个校验解决的是不同时间尺度的问题。

## 五、取消、重入与迟到的回调

| 可能交错的操作 | 现有处理 | 新代码最常漏掉的细节 |
| --- | --- | --- |
| 收据 A 的详情未返回，用户选了 B | 取消旧任务，清空旧明细，转发取消给 worker，回到主线程检查取消 | 只取消外层 Task，后台继续计算后照样写入 |
| 新刷新已经开始，旧的发现进度到达 | 扫描 UUID 加当前正在扫描的判断 | 只看全局“正在忙”无法区别两次刷新 |
| 正在移动时用户按停止 | `activeTask?.cancel()`，取消处理器把请求传给后台，核心逐项核实 | 取消请求不会逆转已发生的移动 |
| 移动任务刚结束又启动刷新 | `operationID` 标识每次 `run`，只有原 ID 仍然有效才清空 `busy` | 旧任务尾部无条件清掉新任务进度 |
| 关闭识别窗口又重新打开 | 模型持有识别进度和报告，关闭窗口与停止识别分开 | 把弹窗消失回调绑定成停止命令 |

`Task.detached` 不会因为上一层不想等就自动保证业务回滚。读操作可以丢弃过期结果，写操作必须先弄清文件究竟到了哪里。重试前读记录和实际文件。把失败统统转换为空结果会让使用者误以为所有工作已经完成。

## 六、将一个点击变成一次可追溯的动作

以库中选中一条 VST3 后点击「停用或删除…」为例，先走 `previewLibrary`，再形成 `Plan`。其中 `preview.ready` 决定进入计划的条目。用户在预览看到保留项和可处理项。按下确认时 `stage` 会再次排除目前处于保护状态的路径。预览与执行间可能发生目录变化，核心模块仍然要在真正移动之前重新核对。

1. `Model.run` 取新的操作 ID，设置忙碌状态。工作通过 `Vault.stage` 逐项记录。数百个文件只按需要更新进度文字。
2. 从返回批次选择状态为 `stored` 的条目 UUID。若用户选择删除、未取消且这个集合非空，才调用第二阶段 `Vault.finish(trash: true)`。未完成暂存的条目不会进入这个集合。
3. `scanAfterOperation` 只汇总本次影响范围内的错误。相同提示汇总数量，不同提示列部分文件名及原因。批次写回列表，定位当前批次，并选中仍能操作的失败项。之后重新扫描磁盘。
4. 从恢复区对旧批次重试时，直接走 `finish`。若恢复了之前按规则整理过的路径，还要把相应的分类设置转回原路径。关键行为见 [文件事务](vault.md)。

### 类似界面背后的另一套对象

安装包管理从 `ShelfModel.readSnapshot` 得到 `ShelfSnapshot`，由 `apply` 安装新快照，`indexSnapshot` 整理查询和计数。列表焦点、归档勾选、识别报告中的选择与已确认的识别证据分别维护。`switchStore` 切换受管目录。`requestTrash` 和 `confirmTrash` 明确分开请求与确认。它们不应该借用插件库的 `Plan` 或 `Vault.finish`，因为归档来源、历史和撤销路径都不同。

## 七、接手时可以做的三个小实验

- 在合成布局里移除一条选中记录，刷新库存。观察选择集合是否取交集，再用筛选隐藏另一条仍在磁盘的记录。比较“文件消失”和“暂时看不到”的模型变化。
- 将收据读取替换成可控制返回顺序的测试实现。先发起 A 的详情，再发起 B，最后才让 A 返回。断言选中项、候选集合和详情都属于 B。另测切换收藏时后台补日期，核对收藏和排序。
- 在隔离目录里让三个文件中的一个无法移动。确认完成数、错误数、下次可重试集合和磁盘残留完全一致。随后销毁并重建页面，检查批次 ID 与历史仍能对上。

可从 [WorkflowTests](../../Tests/PluginShelfTests/WorkflowTests.swift)、[NavigationDataTests](../../Tests/PluginShelfTests/NavigationDataTests.swift)、[InstallerWorkflowTests](../../Tests/InstallerShelfTests/InstallerWorkflowTests.swift) 和 [ShelfTests](../../Tests/RackCoreTests/ShelfTests.swift) 找夹具。先写能区分两种结果的断言，再选择最小的修改位置。
