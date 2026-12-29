# 03 · 插件库、检索与安装收据

[手册目录](README.md) · [上一章](architecture.md) · [下一章](vault.md)

本章沿着一个问题读代码。用户搜到同名的 AU 和 VST3，只想删掉 VST3。为什么会有两行，筛选后操作会影响哪一行，预设会不会丢失，为什么最后还有安装收据？

先记住三种标识。**路径**决定表格行和选区，**Bundle ID** 用于元数据与偏好文件关联，**收据 ID** 用于核对安装登记。三者之间都可能是一对多。任何一项同名都不足以说明两份文件可以一起移动。

## 1. 从一个可复现的例子开始

在临时目录中给 `Layout` 指定两套资源库、应用目录和独立状态目录。假设下表两个包都含有能读取的 `Contents/Info.plist`，没有手动分类。路径均相对各自的资源库。

| 范围 | 文件 | 声明 |
| --- | --- | --- |
| 当前用户 | `Audio/Plug-Ins/Components/Copper Delay.component` | AU 名称为 `Desk Audio: Copper Delay`，类型为 `aufx` |
| 全机 | `Audio/Plug-Ins/VST3/Copper Delay.vst3` | `CFBundleVendor` 为 `Desk Audio`，未声明类别 |

1. 扫描产生两个 `Plugin`。两个名称都来自去掉最后一个扩展名的文件名，路径仍各自完整。
2. AU 的元数据已经给出「效果器」。VST3 的直接识别结果为「未识别」。索引发现同厂商、同名且来自其他格式的唯一类型证据，于是在列表中把 VST3 也显示为「效果器」。
3. 输入 `vendor:"Desk Audio" type:fx` 得到两行。选中两行，再切换到 VST3。此时预览只取当前结果中仍可见且未受保护的项。
4. 点「停用或删除…」，核对文件名、目录和右侧格式。默认停用会把该项移入恢复区。选择「移至废纸篓」会先暂存，再处理实际暂存成功的项目。另一个格式仍在原位。
5. 如果安装器还登记了预设，去「安装收据」查看具体文件。插件库直接预览只从选中路径生成候选，收据页才会列举关联项目。移除系统登记另有独立核查。

实用入口为 [LibraryView.swift](../../Sources/PluginShelf/LibraryView.swift) 的 `footer`、`catalogActions`，[Model.swift](../../Sources/PluginShelf/Model.swift) 的 `previewLibrary`、`previewPackage`、`stage`，以及 [ShelfSheets.swift](../../Sources/PluginShelf/ShelfSheets.swift) 的 `DeactivationSheet`。读完本节即可用 [WorkflowTests.swift](../../Tests/PluginShelfTests/WorkflowTests.swift) 中的合成样本修改这个例子。

## 2. 文件在哪里被发现

[Library.swift](../../Sources/RackCore/Library.swift) 把六种格式映射到两套资源库。常规插件库按「当前用户、全机」的顺序扫描，分别遍历 `Format.allCases`。宿主隐藏功能可使用额外目录，常规 `scan` 只枚举下表的标准目录。

| 格式 | 后缀 | 相对资源库的目录 |
| --- | --- | --- |
| AU | `.component` | `Audio/Plug-Ins/Components` |
| VST2 | `.vst` | `Audio/Plug-Ins/VST` |
| VST3 | `.vst3` | `Audio/Plug-Ins/VST3` |
| AAX | `.aaxplugin` | `Application Support/Avid/Audio/Plug-Ins` |
| CLAP | `.clap` | `Audio/Plug-Ins/CLAP` |
| RTAS | `.dpm` | `Application Support/Digidesign/Plug-Ins` |

### 遍历与停止条件

构建 59 为每个格式和目录分派独立的只读扫描，工作线程数最多为 4，结果仍按根目录的原先顺序合并。并发仅发生在相互独立的根目录之间。目录枚举取得的文件身份与路径一起保存在本次清单里，按路径收藏的偏好和可执行文件操作的选区分开处理。替换同名插件后可以保留收藏，但不能沿用上次扫描的移动授权。预览和执行仍要在磁盘上重新核对身份。

`visitPluginEntries` 同时服务于全量扫描和偏好标识核对。目录不存在时继续下一项。祖先是符号链接、根目录类型错误、枚举失败等情况会记入警告。枚举器跳过隐藏项，遇到普通厂商子目录继续下探。与当前格式后缀不符的链接、应用、bundle 和 framework 会停止下探。

匹配当前后缀时立即停止遍历该入口内部。目录、普通文件和符号链接均能成为一行。只对目录读取包内元数据。因此一个指向别处的 `.vst3` 链接可以显示为链接，扫描不会沿它读取目标包内的 plist。看到一行只说明发现了该入口，插件能否在宿主中加载仍需宿主验证。

`lstat` 返回的状态在这一轮同时提供节点类型、修改时间和创建时间。创建时间缺失时再询问 URL 资源属性。每个插件的临时 Foundation 对象限制在自己的 `autoreleasepool` 内。扫描结果按本地化自然名称排序，同名再按路径排列。目录视图随后可以使用自己的排序规则。

### 为什么有些插件缺版本或厂商

`metadataFile` 以禁止跟随整条路径上符号链接的方式打开文件，用同一个描述符核对类型与长度。只接受普通文件，读取上限为 4 MiB。打开、类型、大小或解析失败会让该来源缺失，扫描仍可保留插件行。扫描提示为空也不能推断每份元数据都解析成功。

- 所有目录型插件尝试读取 `Contents/Info.plist`。只有 VST3 还会依次尝试 `Contents/Resources/moduleinfo.json` 与 `Contents/moduleinfo.json`，接受 JSON5 写法。首个解析为字典的模块文件生效，两个位置的字段不会合并。
- 版本先取 plist 中的 `CFBundleShortVersionString`，该键不存在时取 `CFBundleVersion`。所选值无法转换为字符串时尝试模块 `Version`，最后显示「—」。Bundle ID 缺失时使用空字符串。
- 日期列优先采用对应路径最新的有效收据时间，其次采用文件创建时间，两者均无时显示无日期。修改时间单独参与清单对比。拖入旧文件后看到的日期未必等于拖入时刻。

### 单独安装的边界

`installLocal` 只把独立插件包复制到当前用户的对应格式目录。它核对后缀、目录类型、plist、可执行文件名和执行权限，并排除来源目录包含目标的情况。先在目标目录的隐藏临时名称下完成复制，再用排他改名发布成品，遇到同名目标会失败。此路径没有调用系统安装器，也不会为拖入的插件生成安装收据。

## 3. 厂商、类别和系列各自怎样确定

### 厂商的证据顺序

阅读 [Catalog.swift](../../Sources/RackCore/Catalog.swift) 中的 `CatalogMetadata.vendorEvidence`，随后看 [VendorCatalog.swift](../../Sources/RackCore/VendorCatalog.swift) 和 [VendorAliases.swift](../../Sources/RackCore/VendorAliases.swift)。按下列顺序取第一个可用来源。

| 优先级 | 来源 | 可复核的条件 |
| --- | --- | --- |
| 1 | VST3 工厂 | `Factory Info` 的 `Vendor` 通过声明名称检查 |
| 2 | VST3 音频类 | 只看 `Category` 为 `Audio Module Class` 的类，取首个有效 `Vendor` |
| 3 | AU 组件 | `AudioComponents` 中组件名称第一个英文冒号前的文字 |
| 4 | 通用 plist | 依次尝试 `CFBundleVendor`、`Manufacturer` |
| 5 | Bundle ID | 识别反向域名中的归属段，并核对明确列出的命名空间和别名 |
| 6 | 父目录 | 从近到远检查当前格式根目录以内的文件夹 |

声明名称会去除首尾空白，并剔除空值、无字母的值以及 `Unknown`、`N/A` 等占位词。有效的新品牌即使尚未加入词表也可保留原名。目录推断则要求命中已知别名。文件夹层级通过延迟求值传入，前面的证据已足够时无须拆解父目录。

别名表每行第一个名称是规范名，后续别名以竖线分隔。构建字典时统一大小写并处理分隔符、音标和字符宽度。两个不同规范名争用同一个键时会移除该键。公司类型后缀、插件格式后缀及「64 bit」一类目录尾词有单独规则。像 `Output` 这样容易被拿作通用目录的词会被排除。

举例，`Plugin Alliance/bx/Dynamics` 下无声明的插件可以从较近的 `bx` 推断为 Brainworx。把厂商词写在文件名里本身不构成证据。反向域名 `JP.CO.KORG.Echo` 可以识别 KORG，`com.example.arturia.echo` 的归属段是 `example`，后面的 `arturia` 不会被拿来认领它。

### 类别证据与跨格式补全

AU 的 `aumu` 指向乐器，`aufx`、`aumf`、`aupn` 指向效果器，`aumi` 指向 MIDI 效果。VST3 音频类的 `Sub Categories` 字符串数组还要按竖线分拆，识别 `Instrument` 和 `Fx`，其余标签去重排序后保留供检索。一个文件命中多个不同类别时标为多用途。没有命中时保持未识别。

[CatalogModel.swift](../../Sources/PluginShelf/CatalogModel.swift) 的 `CatalogData.init` 只为缺少直接类型且没有手动类型的产品收集补充证据。

1. 用原始元数据中的厂商、U+001F 分隔符和小写插件名构造产品键。参与供证的文件要有厂商和已知类型。
2. 每个产品键下，每个类别只保存首个格式和是否还有别的格式支持它。无须为每个未知项重扫整份清单。
3. 排除只由当前格式提供的类型。如果其他格式支持的类别恰好只剩一种，就采用该类别。来自两个同名 AU 的冲突证据同样会让 VST3 保持未识别。手动指定类型不会变成其他文件的自动证据。

这里有两个容易误判的情况。单个 VST3 同时声明效果器和乐器，会明确得到「多用途」。不同格式分别声明互相冲突的类型，待补全文件则保持「未识别」。这两个结果在 [CatalogEvidenceTests.swift](../../Tests/PluginShelfTests/CatalogEvidenceTests.swift) 和 [ShelfTests.swift](../../Tests/RackCoreTests/ShelfTests.swift) 中有对应样例。

### 系列和手动分类

默认系列取插件名称。只有自动识别为 Acustica Audio 的项目会进入 `acquaFamily`。例如 `SAND4ZL` 与 `SAND 3 Comp` 都归到 `SAND`，变体分别为「版本 4 · ZL」和「版本 3 · COMP」。词干过短、无版本且后缀没有明确分隔时保留原名，避免把普通词尾误读为工作模式。

`CatalogItem` 应用手动厂商、类型、系列覆盖值。系列键由折叠后的显示厂商和系列名组成，和跨格式补全用的原始产品键分开。两个厂商即使手动指定同名系列也不会合并。批量设置系列保留先前的厂商与类型。所有覆盖值清空后删除该路径的覆盖记录。收藏、分类和检索分别落在 `catalogFavorites`、`catalogOverrides`、`catalogSavedSearches`。应用内整理及还原会调用 `transferCatalogSettings` 转移路径关联，外部手动改名没有该步骤。

## 4. 把查询翻译成确定的结果

分词器按引号外的空白切开，双引号用于包住带空格的短语。每个词只按第一个英文冒号分割。负号加有效内容表示排除，所有条件同时成立才返回该行。未知字段名会连同冒号和内容回到全文查找，字段值为空也按普通词处理。

| 示例 | 语义 |
| --- | --- |
| `vendor:"Acustica Audio" format:vst3 -version:ZL` | 已知厂商按规范名匹配，限定格式并排除含 ZL 的版本或变体 |
| `厂家:bx 产品:compressor` | 厂商别名与系列名同时成立。还支持「厂商」和 `family` |
| `格式:ＶＳＴ -type:instrument` | 格式子串可以同时命中 VST2 与 VST3，排除类型匹配乐器的项 |
| `path:components id:echo` | 在路径和 Bundle ID 各自的字段内匹配 |
| `date:2024-02-29` | 日期落在当天起点至次日起点之间，包含前者 |
| `after:2024-02-29 before:2024-03-03` | 从 3 月 1 日起，至 3 月 3 日之前 |

**容易混淆的差别**。未知厂商查询用折叠后的子串，已识别厂商别名使用规范名相等。类型菜单选择「效果器」或「乐器」时包含「多用途」，而 `type:fx` 根据类别名和同义词编译集合，不自动包含多用途。日期词必须通过公历年月日回读校验，再用当前日历确定当天区间。无日期或日期无效时，正向日期词失败，负向日期词取反。菜单的最近 7、30、90 天则从当前时刻按日历向前推算，排除未来时刻。

### 输入时为什么不必逐字段反复转换

`CatalogItem` 预先折叠名称、标识、路径、版本、格式、厂商、系列、变体和标签。每个检索词只需匹配一次类型与同义词表，得到适用类型后逐行查成员关系。系列与名称重复时只放一份。字段以 U+001F 隔开，查询本身包含该字符时改为逐字段核对，避免横跨字段形成假命中。

普通 ASCII 且不含大写 I 的文本可直接转小写。其他文本交给当前地区的大小写、音标和宽度折叠。若行文本仅有 ASCII 和基本汉字，查询也仅含这两类字符、非空且未含分隔符，可以在连续 UTF-8 存储上用 `memmem` 查找。其他情况保留 Swift 字符串查找。调整任一快速路径时，同时核对全角字母、组合音标、大小写转换和跨字段反例。

### 排序、选择与缓存失效

- `CatalogIndex` 为每个比较器缓存行号顺序。名称自然排序保证「Echo 2」排在「Echo 10」前。同值先按自然名称，再按路径打破平局。日期升降序都将无日期项放到最后。
- 已缓存名称顺序时，厂商、格式、类型、版本、系列可先按 UTF-8 字节相同的字符串分组，排序组再展开。组数超过 `max(16, n / 4)`，或不同键被比较器判为相等时回退到稳定排序，保留跨组同值时的次序。Swift 字符串相等时系统排序仍可能区分预组和分解拼写。不要直接用字符串相等代替排序比较器。
- 没有详细筛选时，空查询可以直接返回排序索引或只过滤格式。常规请求只缓存上一次结果，依赖当前时刻的相对日期请求每次重算。收藏变化可保留排序。启用「仅收藏」时必须重算行集合。
- `CatalogResults` 保留生成时的项目数组与行号，按需建立路径到可见位置的表。选区数量小于整数除法得到的 `count / 4` 且位置表没有重复路径时，直接找出可见行号再排序。否则按当前行序遍历。两条路径都应忽略被筛掉的选中项。
- 保存检索会保存词串、格式、范围、筛选、排序列和方向。相同名称忽略大小写后替换。旧数据缺失 `descending` 时使用该列默认方向。载入检索会清除临时聚焦的系列。

## 5. 刷新、异步回填与清单对比

`Model.refresh` 取消旧收据与明细任务，先重建插件库存并读取恢复历史，再启动收据发现。后台任务使用获取时的分类、收藏、收据日期和排序条件准备索引。主线程按 `catalogRevision` 检查能否复用准备好的结果。收据回填期间发生编辑时，`prepareCatalog` 会按新版本重新准备。收据扫描还用 `receiptScanID` 隔离过期进度。

日期回填可沿用非日期排序的索引。日期排序需要重排。因此同一行从「文件创建时间」变为「安装收据」并改变位置，可能是第二阶段正常结束。判断是否有错先查同一路径的收据时间集合，再看筛选和排序。

[清单对比页面](../../Sources/PluginShelf/ManagementViews.swift) 使用应用状态目录中的 `baseline.json`。[应用入口](../../Sources/PluginShelf/PluginShelfApp.swift) 把状态目录交给 `Layout`，测试应注入自己的目录。记录基准按原子方式写入，导出 JSON 时使用 ISO 8601 日期策略。应用内部基准使用默认日期编码，不能假设两者可直接替换。清单保存扫描到的插件记录，无法用它恢复插件二进制。

`Snapshot.changeEntries` 先建立旧路径到索引的字典，再逆序走新清单，用负索引标记已比较路径。重复路径取最后一项，未见过的记新增，仍未比较的旧项记移除，最后按路径排序。比较名称、格式、范围、版本、Bundle ID、修改时间和链接标志。元数据变化不单独计为插件变化，旧清单缺少元数据也能读取。由此可推得仅改变修改时间也可能显示同版本变更，移动到另一路径会出现一条移除和一条新增。设两份清单合计有 n 行，差异有 k 行，字典平均查找为常数时总时间约为 O(n + k log k)。

## 6. 系统收据如何变成插件候选

### 发现与缓存

[Receipts.swift](../../Sources/RackCore/Receipts.swift) 通过可注入的查询函数读取 `pkgutil`。系统登记描述安装器写过什么，文件现在是否还存在，要在查看明细时另行确认。

1. `--pkgs-plist` 获取当前 ID 列表，排除 Apple 前缀和以减号开头的 ID，排序后为每项预留结果位置。
2. `ReceiptListing` 比对资源库路径和每张收据配套的 plist、BOM 文件。两者均须为普通文件，分别比较设备、文件号、大小、修改与状态变更时间，精确到纳秒。缺失、链接、ID 不合规则跳过缓存，继续正常查询。
3. 最多并发四个未命中任务。每完成一个再补一个，完成顺序不影响输出次序。单项查询错误形成警告。仅当读取前后版本一致且可取得时才保存缓存，允许缓存「此收据未发现插件」。
4. `--pkg-info-plist` 提供安装位置、卷、版本和时间。当前只接受根卷。读取 `--files` 后，若安装基址和清单文本都不含任何插件后缀，提前跳过详细路径处理。
5. `payloadPaths` 拒绝载荷中的绝对路径和上跳分量，合并基址与相对路径。遇到仅登记 `Echo.vst3/Contents/Info.plist` 的行，`bundleRoot` 回到最外层插件入口。核对标准位置后去重排序。多个收据登记同一路径时，日期列取最大有效时间。

缓存只用于列表和安装日期。点选收据时重新查询明细，执行操作时再次核对归属。「忽略这张收据」修改应用内隐藏集合，收据仍能参与日期统计与归属核对。

### 允许列入预览的范围

| 角色 | 候选条件和后续保护 |
| --- | --- |
| 插件 | 匹配格式目录与后缀，默认勾选未受保护项 |
| 独立程序 | 应用目录下的 .app，用户逐项勾选 |
| 关联文件 | 允许的预设、脉冲响应、声音、应用支持、偏好或文档子目录中的普通文件，排除其他包内部和应用管理数据 |
| 空目录 | 在允许范围、没有扩展名、可确认为空，移动前复查 |
| 用户偏好 | 根据 Bundle ID 推导当前用户偏好目录下的精确 plist 名称，核查是否与其他在装插件共用 |

推导偏好文件时，标识须通过点分段字符规则并排除 Apple 前缀。收据明细已经覆盖的路径不重复加入。若不存在潜在偏好项目，可以省去一次全库标识扫描。存在候选或初步检查无法确定时，`visitPluginIdentifiers` 只读各插件的标识，分开记录本包与其他插件使用的标识。共用标识或遍历出现警告时保留该偏好文件。这里有个限制，读不到单个 plist 可能只得到空标识，不能把无遍历警告解释为所有元数据完整。

这条优化有实测背景。[构建 26 记录](../build-26-resource-efficiency.md) 在 720 个合成插件、当前收据仅一个插件且没有待核对偏好文件的条件下，详情中位数从 54.429 毫秒降到 0.104 毫秒。样本从注入的收据索引开始，收益来自跳过一次不必要的遍历。存在共享偏好、需要真实系统查询时，工作量不同。

### 从预览到执行

[Preview.swift](../../Sources/RackCore/Preview.swift) 逐项核对祖先、身份和候选根路径的收据归属。普通收据候选要求归属集合恰为当前收据，推导出的偏好文件也允许空集合。系统查询失败不能当作空集合。大小按非目录节点的逻辑尺寸累加，不跟随链接。枚举不完整时标记为部分大小，界面显示「至少」。

[Vault.swift](../../Sources/RackCore/Vault.swift) 在执行收据候选时还会复核目录后代。一项插件的根归属唯一，内部某个资源却被多张收据共同登记，整项仍会被保留，其他独立项可继续。直接从插件库生成的候选没有收据 ID，不会自动执行这套收据树核查。两条路径都要检查原身份和保护规则。不要把预览候选数写成已成功移除数。

### 为什么仍不能移除收据

[ReceiptRemoval.swift](../../Sources/RackCore/ReceiptRemoval.swift) 在显示确认框前调用 `checkForget`，正式执行前再次调用。检查顺序如下。

1. 要求识别到插件、ID 属于允许处理的第三方范围。重新读取明细和恢复历史，历史无法核对时停止。
2. 收据 ID、登记文件路径或插件根路径关联到仍在暂存、待核查或待执行的恢复记录时停止。
3. 任何登记的插件根仍然存在时停止。其余登记路径中，缺失项和仍存在的普通目录可跳过。
4. 对剩余非目录项目实时查归属。只有同时包含本收据及至少一张其他收据，才可按共享项目继续。归属为空、仅本收据或者只登记在其他收据下都不能通过。

所有检查通过且用户确认后，系统授权流程才请求执行 `pkgutil --forget`。该操作永久移除安装登记，不会顺带清理文件。单纯想隐藏列表项时用「忽略」，合成测试只调用核查函数，避免改动真实安装登记。

## 7. 给维护者和 AI 的修改导航

每次从最小的失败样本开始。保留预期路径顺序、候选角色、跳过原因和归属查询次数，便于区分分类错误、列表缓存错误和文件操作拒绝。

| 症状或改动 | 首先检查 | 最小回归样本 |
| --- | --- | --- |
| 新格式或漏扫 | `Format`、`Layout.format`、`visitPluginEntries`、`bundleRoot` | [ShelfTests](../../Tests/RackCoreTests/ShelfTests.swift) 的双范围、嵌套包、链接和元数据边界 |
| 错认厂商 | `vendorEvidence`、`knownNamespaces`、别名冲突 | 在同一测试文件添加强声明覆盖目录、相似但无关目录、全角别名三组样本 |
| 类型互相污染 | `CatalogData.productKey`、`FormatEvidence` | [CatalogEvidenceTests](../../Tests/PluginShelfTests/CatalogEvidenceTests.swift) 中同格式、跨厂商和冲突证据 |
| 搜索漏项或越字段 | `CatalogQuery.Term`、`matchesText` | [LibraryPerformanceTests](../../Tests/RackCoreTests/LibraryPerformanceTests.swift) 的快速路径与参考实现比较 |
| 排序跳动、操作错行 | `indices`、`groupedOrder`、`CatalogResults.selected` | [SortTests](../../Tests/PluginShelfTests/SortTests.swift) 对照完整排序，[NavigationDataTests](../../Tests/PluginShelfTests/NavigationDataTests.swift) 核对选区和异步发布 |
| 重装后日期仍旧 | `ReceiptListing.version`、`prepareCatalog` | [ReceiptListingTests](../../Tests/RackCoreTests/ReceiptListingTests.swift) 替换 BOM 并核对查询计数 |
| 收据可见却无法处理 | `details`、`Candidate.accepts`、`verifyTree`、`checkForget` | [ShelfTests](../../Tests/RackCoreTests/ShelfTests.swift) 的 `inspectInstalledPackageAndGateReceiptRemoval` 依次模拟原位、暂存和剩余独占文件 |

以下命令从包含 `Package.swift` 的目录运行，选择合成数据的核心用例。测量优化时再看 [PerformanceTests.swift](../../Tests/PluginShelfTests/PerformanceTests.swift) 的检索、表头排序、重复产品和快照对比样本。将模型耗时与完整窗口输入耗时分别记录，并先核对结果一致性。

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel \
  --filter 'catalogKindInference|cachedSortAndFavoriteChanges|receiptListingRevalidates|inspectInstalledPackageAndGateReceiptRemoval|snapshotComparisonKeeps'
```
