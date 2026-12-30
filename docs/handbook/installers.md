# 05 · 安装包识别、归档与恢复

[手册目录](README.md) · [上一章](vault.md) · [下一章](interface.md)

“下载目录”指用户当前管理的根目录，“归档”指同一根目录内的整理操作。已安装插件的停用、恢复和移至废纸篓走另一套代码。

## 先用三个样本理解界面

| 样本 | 普通整理看到什么 | 音频识别看到什么 | 用户可以做什么 |
|---|---|---|---|
| `Demo.zip` 内只有非空的 `Reverb.vst3/Contents/MacOS/Reverb` 普通文件 | 缺少常规安装器证据，待确认 | 路径和文件类型支持 VST3，确认包含音频插件 | 在音频结果中手选，归档时移动整个 ZIP |
| 扩展名为 `.pkg` 的非空普通文件 `Opaque.pkg`，内容无法解析 | 后缀和文件种类足以列为安装包 | 无名称线索且无法读安装清单时待判断 | 可以整理，不能据此认定里面没有插件 |
| `Player.dmg` 旁有 `Player.dmg.aria2` | 判断下载尚未结束，暂缓处理 | 这轮没有对应的可识别行 | 等待下载工具结束写入，再刷新 |

**是否像安装器、是否含插件、是否保留、用户是否勾选**分别回答四个问题。打开“排除音频插件”会隐藏已确认项，原文件仍在原地。疑似、待判断、未发现三类结果仍可能需要人工核查。即使内容已确认，程序也无法据此断定插件能在特定宿主中加载、用户已购买授权，或安装脚本运行后会生成哪些文件。

### 先找对代码入口

| 维护任务 | 建议依次阅读 | 应保留的约束 |
|---|---|---|
| 找到实际目录和状态文件 | [应用入口](../../Sources/PluginShelf/PluginShelfApp.swift) 的 `PluginShelfIdentity.installerLocations`、[目录绑定](../../Sources/InstallerShelfCore/ManagedInstallerFolder.swift)、[类型定义](../../Sources/InstallerShelfCore/ShelfTypes.swift) | 独立应用使用专属归档名，每个管理目录单独记账 |
| 改普通列表或默认勾选 | [扫描器](../../Sources/InstallerShelfCore/InstallerScanner.swift)、[界面模型](../../Sources/InstallerShelfWorkflow/ShelfModel.swift)、[文件列表](../../Sources/PluginShelf/InstallerManagement/InstallerFilesView.swift) | 下载中的文件、保留项和待确认项有不同处理规则 |
| 修改证据或识别器 | [证据汇总](../../Sources/InstallerShelfCore/AudioPluginInspection.swift)、[名称目录](../../Sources/InstallerShelfCore/PluginNameCatalog.swift)、[内容遍历](../../Sources/InstallerShelfCore/AudioPluginInspector.swift) | 分开维护格式、判定结果、检查完整性和理由 |
| 修改报告、进度、取消 | [报告类型](../../Sources/InstallerShelfWorkflow/PluginRecognitionReport.swift)、[识别弹窗](../../Sources/PluginShelf/InstallerManagement/PluginRecognitionSheet.swift)、[界面模型](../../Sources/InstallerShelfWorkflow/ShelfModel.swift) | 关闭窗口、停止识别、结束报告有不同语义 |
| 修改归档、恢复、废纸篓 | [管理页面](../../Sources/PluginShelf/InstallerManagement/InstallerManagementView.swift)、[历史页面](../../Sources/PluginShelf/InstallerManagement/InstallerHistoryView.swift)、[存储操作](../../Sources/InstallerShelfCore/ShelfStore.swift)、[磁盘操作](../../Sources/InstallerShelfCore/Disk.swift) | 用户确认绑定具体目标，移动前复核，移动后落盘，失败允许检查与恢复 |
| 调整悬浮提示 | [操作提示](../../Sources/PluginShelf/InstallerManagement/InstallerFeedback.swift)、[列表](../../Sources/PluginShelf/InstallerManagement/InstallerFilesView.swift)、[历史](../../Sources/PluginShelf/InstallerManagement/InstallerHistoryView.swift)、[实窗回归](../../Tests/PluginShelfTests/InstallerNavigationTests.swift) | 构建 57 起将提示叠在列表和详情组成的内容区底部。提示显隐时保持列表高度，底栏、识别进度和记录警告各自独立 |

## 一、管理目录与身份

集成应用从 `ShelfLocations.standard.downloads` 取得默认下载目录，在应用存储的 `Installers` 下保存整理状态，归档命名空间采用 `.independent`。当前归档目录名是 `.安装包归档（PluginShelf）`，开头的点会让 Finder 默认隐藏它。找归档时可直接用页面的“打开归档”。阅读独立库的默认配置时能看到另一个名称 `安装包归档`，直接照搬会让集成应用找错目录。

用户选定其他文件夹时，`ManagedInstallerFolder` 优先创建带安全范围的书签，必要时尝试普通书签。解析书签时禁用交互和自动挂载，解析失败可回到记录路径。书签负责定位，打开目录时还要核对 `expectedFolderID`。同名目录可能已经指向另一块盘。

- 有卷 UUID 和有效根目录 inode 时，目录标识由卷 UUID、inode、创建秒及纳秒计算 SHA-256，并加 `volume-` 前缀。卷重新挂载后设备号可能变化，读取稳定卷记录时会把历史和保留项身份中的设备号调整到当前设备。
- 缺少稳定信息时采用 `path-` 前缀和规范路径摘要。同一路径换成另一个目录时，这种标识的区分能力有限。目录摘要也不能证明目录里的各个文件内容不变。
- 默认记录位于 `Installers/State.json`，自选目录记录按 `Installers/ManagedFolders/<标识>` 分开，写入时使用同目录的 `State.lock`。偏好键 `installerManagedFolder.v1` 保存管理目录选择，恢复默认目录会清除此偏好。

切换目录先用新存储读取快照。读取成功才替换正在使用的存储，重置原目录的选择、筛选和识别状态，同时收起报告。外接盘离线时先检查挂载和绑定，避免删除日志或跨目录移植历史。

### 同一个文件在各层用什么标识

| 所在层 | 核对内容 | 不能据此推断的事 |
|---|---|---|
| 行和任务索引 | `InstallerItem.id` 对应位置与名称，`AudioKey` 区分归档区及名称 | 同名覆盖后仍是原文件 |
| 保留与历史 | `FileIdentity` 包括设备、inode、创建秒和纳秒。`ArchiveOrigin` 由归档名与身份定位来源，批次和条目各有 UUID | 文件内容从未修改 |
| 勾选 | 普通选择核对名称、身份，使用 `FileRevision` 的选择还可核对字节数及修改时间 | 有勾选就能跳过执行前检查 |
| 磁盘操作 | `DiskInfo` 相等检查身份、种类、长度、修改秒和纳秒 | 整棵子目录的文件都没有变化 |
| 识别复用 | `matchesAudioRevision` 还检查状态变更时间 ctime | 对每个字节都重新计算了摘要 |

原地修改归档文件后，历史仍可能找到来源批次，旧音频结果却需要失效。

## 二、从目录枚举到候选列表

### 枚举与下载保护

`Disk.swift` 以目录描述符为基准操作。打开子目录使用 `openat`、`O_DIRECTORY` 和 `O_NOFOLLOW`，检查设备是否与父目录一致。读取元数据用 `fstatat` 和 `AT_SYMLINK_NOFOLLOW`。拒绝空名称、单点、双点、斜杠和 NUL。打开普通文件时带 `O_NOFOLLOW` 和 `O_NONBLOCK`，随后用 `fstat` 复核已打开对象。默认枚举跳过隐藏项及无效 UTF-8 名称，每 256 项检查取消。

`InstallerScanner.downloads` 先收集可见名称并构造 `PendingDownloads`，再按需要缩小分析集合。临时后缀包括 `.crdownload`、`.download`、`.part`、`.partial`、`.opdownload`、`.filepart` 和 `.aria2`。临时项自身与不区分大小写匹配的目标名一起暂缓。Firefox 形式的 `产品.pkg.随机.part` 还需要识别中间随机段。零字节的常规安装文件和压缩包也会按未完成处理。

只归档一个勾选文件仍要检查它的邻居。如果先把目录过滤为 `selectedNames`，就会漏掉未选中的临时文件，下载工具还在写入时正式文件就可能被搬走。优化单项操作时可减少内容检查，必须保留形成下载保护集合所需的名称。

### 初筛如何决定用途

| 根目录对象 | 初筛策略 |
|---|---|
| `.dmg` 普通文件、`.pkg` 或 `.mpkg` 文件及目录、`.app` 目录 | 根据扩展名与对象类型直接识别安装候选 |
| 散装插件目录 | `AudioEvidence.isLoosePlugin` 判断清单，部分格式也会查看 `Contents/MacOS` 下最多 64 个名称。命中后为 `reviewPluginBundle`，保留手选步骤 |
| 非空 ZIP、RAR、7z | [压缩包初筛](../../Sources/InstallerShelfCore/ArchiveInstaller.swift) 寻找合法相对路径下的 DMG、PKG、MPKG 文件，或 APP、PKG、MPKG 中的 `Contents/Info.plist`。证据不足进入 `reviewArchive` |
| 非空 XIP | 归入压缩包，初筛保留为待确认 |
| 非空 ISO 普通文件 | 2.0 构建 56 起，待整理和已归档共用 `diskImage` 类型与独立 ISO 分类。初筛保持 `reviewArchive`，不根据扩展名自动勾选。1.6.1 中在「其他」查找 |
| 普通文件夹 | 查找内部安装证据。直接子项命中可成为归档候选，深层命中、裸插件或遍历未完成时需要确认。未找到安装证据的普通文件夹不会全部列出 |

从 2.0 构建 58 起，[ShelfModel](../../Sources/InstallerShelfWorkflow/ShelfModel.swift) 默认显示「全部待整理」，合并可归档项和待确认项。「已保留」单独查看。格式和显示范围分别筛选，切换其中之一会保留另一个。范围菜单按当前搜索、格式和音频排除条件计数。若选择了「可归档」却只有待确认的映像，点「显示全部待整理项目」即可保留搜索与格式，解除范围限制。

筛选使用文件类型和标准化的扩展名，因此 `Library.ISO` 与 `Library.iso` 都命中，带有 `.iso` 后缀的目录仍按目录处理。单击分类不会挂载映像。只在普通文件夹内发现 ISO 也不足以把整个文件夹列为安装包。

普通文件夹内的寻找有三重边界。每个顶层文件夹最多向内检查 3 层、合计 1,500 个可见名称、最多 12 次压缩包初查。跳过 `__MACOSX`、`node_modules`、指定的不透明包以及归档目录。发现有关联的未完成下载时会推迟处理。用户选中根文件夹后，归档移动整个文件夹，里面的说明书、预置和其他附带文件都会随它一起走。

归档列表从历史倒序建立“归档名称与身份”索引，避免每次打开都重复做深层发现。在标准归档目录中可见但缺乏可核对来源的项目没有原位恢复入口。单凭去掉名称中的 ` (2)` 无法还原真实来源。

## 三、音频识别如何得出结论

### 证据优先级

`AudioEvidence` 按格式保存第一条有效证据，输出时对格式排序。报告读取时要同时检查 `verdict`、`isComplete` 和理由。下表按判断先后排列。

| 条件 | 结果 | 阅读方式 |
|---|---|---|
| 至少一个格式有可信结构证据 | `confirmed`，包含音频插件 | 已确认列出的格式。若其余成员未读完，格式列表仍有可能不全 |
| 暂无确证，检查未完成或发现应用，名称线索通过排除规则 | `possible`，疑似 | 最多展示四条理由，需要人工判断 |
| 暂无确证，仍有未完成原因 | `unknown`，待判断 | 加密、读取超限、工具失败或尚未检查的内容仍有未知部分 |
| 其余情况 | `notFound`，未发现 | 本次检查范围内没有匹配证据。单靠可疑外名无法推翻完成的阴性检查 |

例如一个压缩包同时含有效 VST3 结构和加密的另一个包。前者足以让它进入确认列表，后者让检查保持不完整。此时不能把它加入“完整检查可复用”的集合。反过来，完全无法检查的普通名称安装包也不能按“未发现”处理。

### 从路径到格式

清单路径可以带可去除的 `./` 前缀，后续拒绝反斜杠、控制符、空组件、点开头的组件和 `__MACOSX`。判断包类型时看与 `Contents` 紧邻的目录。路径里某处偶然出现 `.vst3` 不足以确认插件。常见分支如下。

- VST、VST3、AAX、CLAP 和 DPM 对应 `.vst`、`.vst3`、`.aaxplugin`、`.clap`、`.dpm`。可依据 `Contents/MacOS` 内像可执行文件的普通文件名，排除资源和文档类名称。也可从 `Info.plist` 读取单个路径组件的 `CFBundleExecutable`，检查名称和包类型，过滤 `APPL`。这里用的是结构信号，未执行目标文件。
- AU 的 `.component` 还可能是其他组件。检查 `AudioComponents` 中的类型是否在支持集合内，或结合标准 `Audio/Plug-Ins/Components` 上下文和可执行文件清单判断。测试时应同时放入普通同名组件作对照。
- AUv3 从 `.appex` 清单中的 `NSExtensionPointIdentifier` 查找 `com.apple.AudioUnit` 或 `com.apple.AudioUnit-UI`。其他应用扩展不能靠后缀直接入选。
- 只有文本路径、无法确认成员文件类型时，`fileTypeKnown` 为假，路径仅提供提示。否则一个碰巧同名的目录就可能触发确证。

### 名称线索如何限制误报

`PluginNameCatalog` 会去掉已知容器扩展名，折叠字符宽度和音标，并按驼峰、字母数字及汉字边界拆词。从每个起点最多拼接七个词，在预先建立的 `productsByKey` 中查询，保留目录定义的匹配优先级。这样既能识别连写和分写，又能减少遍历。

`Diva`、`Trash` 等容易重名的词需要厂商上下文。预置、适用于 Kontakt 的素材、手册、教程和驱动等线索会限制名称推断，但不能覆盖已经取得的插件结构证据。外层名称单独处理，内部名称采样最多 64 个。新增词条时至少准备真实产品名、同名单词、同产品配件、含插件结构的配件包四组样本，观察哪些只改变疑似结果。

## 四、容器检查与资源预算

[内容遍历器](../../Sources/InstallerShelfCore/AudioPluginInspector.swift) 为每个待检查项目建立 `AudioContentScan`。父容器和嵌套容器共享剩余额度。给每层重新发一份完整额度会让嵌套输入的总工作量失去控制。

| 限制项 | 当前预算 | 维护含义 |
|---|---|---|
| 单项检查时间 | 普通 10 秒，包含映像检查时 35 秒 | 内部工具还有更短限制。清理已挂载映像可能额外耗时 |
| 目录和载荷清单 | 12,000 项，深度至多 16 | 与单个压缩包的枚举计数分开 |
| 容器和取出的成员 | `containersLeft`、`membersLeft` 各 12 | 扫描一个容器和读取其中某个成员是两种开销 |
| 嵌套内容临时字节 | 普通 192 MiB，包含映像检查时 512 MiB | 多个成员共享，不能按每个成员重复使用上限 |
| 映像挂载次数 | 最多 2 次 | 递归发现的映像也消耗同一预算 |
| 单个压缩包目录 | 最多 20,000 项 | 目录枚举失败要撤回本次不可靠证据 |

压缩包检查会记住进入前的证据和嵌套映像状态。目录解析中途失败时回到之前的状态并记录未完成原因，避免保留来自不完整目录的假阳性。某个成员加密但其他清单有效时，可以继续处理可读部分。需要额外读取成员时优先给不同格式各取一份缺失的描述文件，再处理容器，再补余下清单。已经确认的同类格式可以省去重复读取。

### ZIP

[ZIP 读取器](../../Sources/InstallerShelfCore/ZipInstaller.swift) 先读尾部 4 KiB，必要时扩大到 22 加 65,535 字节。结束记录连同注释必须刚好落在文件尾，防止把注释里的同形字节当成真实记录。拒绝多卷，遇到 ZIP64 则核对定位记录和范围。中央目录限制 4 MiB，逐条校验最短 46 字节条目头与后续可变字段长度。尺寸字段达到饱和值时，从 `0x0001` 扩展字段取得相应的 64 位值。

普通初筛读完可信目录后选较浅的安装项。音频检查有时只需要少量清单。按路径读取小成员时一次最多 12 个，每个最多 512 KiB，使用可定位的 libarchive 读取方式并设 300 毫秒限制。硬链接、重复名称、加密和实际长度不符需要拒绝。测试带方括号、星号的真实文件名，确保按字面取出指定成员。

### RAR 和 7z

[原生归档读取器](../../Sources/InstallerShelfCore/NativeArchiveInstaller.swift) 检查 RAR 与 RAR5 签名及分卷标志，通过 libarchive 枚举内容。用于安装器匹配的成员应为非空、普通、非硬链接文件。初筛发现有效证据后可以提前返回，完整音频遍历需要读到正常结束。

`ArchiveInput` 按 32 KiB 分块，读取额度 16 MiB，默认检查时限 500 毫秒，循环还有 20,000 次限制。16 MiB 指读取预算。一个很大的包可能只需要少数目录读取，一个较小但结构复杂的包也可能先触发预算。排障时分别记录文件长度、容器类型、枚举是否完成及实际触发的限制。

### PKG 与 MPKG

[安装包元数据读取器](../../Sources/InstallerShelfCore/PackageArchiveMetadata.swift) 优先尝试直接读取普通扁平 XAR。核对 28 字节基础头和版本 1，压缩目录最多 1 MiB，解压目录最多 4 MiB，通过 zlib 的 `uncompress2` 复核输入与输出长度。这条快速路径有 200 毫秒限制。原生读取无法适用时可退到 `bsdtar`。

1. 在受限的目录清单中寻找组件元数据。列表上限 256 KiB，`PackageInfo` 上限 512 KiB，`Bom` 上限 2 MiB，读取还受 16 MiB 总预算限制。
2. 最多处理 12 个组件。用**同一组件**的 `install-location` 和 `lsbom -f -s` 列出的普通文件拼接安装路径。清单输出最多 3 MiB。混用两个组件的前缀会凭空造出标准插件路径。
3. macOS 15 上遇到重复嵌套路径时，归一化用于关联的路径，同时保留用于从归档提取的原名称。两者用途不同，提前统一改写会导致“列表里看得到，取文件时找不到”。
4. 备用路径使用 `pkgutil --payload-files`，输出最多 3 MiB。此处文件类型不明，保留线索即可。程序不会运行安装脚本，脚本动态生成的插件可能无法提前确认。

### 内嵌内容与磁盘映像

取出内嵌文件时，在权限为 `0700` 的随机临时目录内生成固定形式的 `payload.扩展名`，通过 `bsdtar -xOf` 取出所选成员，使用 `--` 和字面量转义，并核对写入长度。不会把清单中的原始路径直接拼成待创建的多层目录。[外部命令封装](../../Sources/InstallerShelfCore/InspectionCommand.swift) 负责非阻塞输出读取、输出长度和时间限制。

列表展示不会自行挂载 DMG 或 ISO。单项显式检查或完整识别可以使用 `hdiutil` 的 `-readonly -nobrowse -noautoopen -mountrandom` 选项。清理时只处理检查器自己目录下且设备已切换的挂载点。正常卸载失败再尝试强制卸载，每次限时 8 秒。取消识别后仍然要执行清理，残留问题需要记录。不要把“点停止后仍有短暂活动”直接诊断为任务没有收到取消。

## 五、刷新、并发与选择

`ShelfModel` 在主执行器维护界面状态。`ShelfStore` 和 `AudioPluginInspector` 各自用 actor 隔离。行检查由 `audioWork` 去重，任务取消或目录变更后，通过 `audioGeneration` 拒绝迟到结果写回新界面。检查前后复核文件与父目录，常规文件考虑 ctime，映像因只读挂载可能改变 ctime，前后核对使用 `DiskInfo` 相等规则。

批量任务先刷新快照，再处理下载区和归档区，各自按名称检查。累计 128 条或约 100 毫秒时发布中间结果，结束和取消时冲刷已完成但尚未发布的内容。右上角关闭按钮收起窗口，可以重新查看同一报告。“停止识别”取消剩余工作并留下已完成结果。完成并结束报告后，下一轮按新的任务状态开始。

### 哪些数据可复用

| 场景 | 策略 | 检查要点 |
|---|---|---|
| 普通刷新 | `.none` | 不沿用此前的内容结果 |
| 显式重新识别、排除模式刷新 | `.completeRegularFiles` | 同一版本、检查完整、普通文件、非映像、没有内嵌映像。目录即便自身时间没变也要考虑子项变化 |
| 筛选相关后台工作或写入后的快照更新 | `.matchingSnapshot` | 可以沿用与快照一致的结果，进入完整批次时仍核对是否包括映像检查 |
| 归档位置发生变化 | 单独失效 | 不能仅按同名把上一归档位置的结果套到新位置 |

名称线索缓存达到 2,048 项的边界会清空。列表缓存分开保存排序结果和查询结果，音频状态变化只需让依赖它的页面失效。维护时先问每次变化会影响顺序、可见性、行内文案中的哪一项。把全部列表在每个识别回调中重新排序，会抵消分批发布带来的收益。

普通模式默认勾选可归档项。构建 61 起，`VisibleFiles` 在筛选、搜索和排序后，用实际可见结果确定底栏的动作。`ShelfModel.checkVisible` 根据当前结果处理按钮和快捷键，保留项与筛选外的勾选不受影响。高亮行是查看详情的位置，不是批量勾选的范围。

| 当前可见内容 | ⌘A 或表格的「编辑 → 全选」 | 底栏 |
| --- | --- | --- |
| 仅可归档项，或音频插件列表 | 补选当前可勾选的结果 | 全选结果、取消全选 |
| 仅待确认项，包括筛选 ISO 或搜索后只剩待确认项 | 核对内容后可一次勾选，不因切换筛选而自动勾选 | 全选待确认项、取消全选 |
| 可归档与待确认项混合 | 构建 62 起一次勾选全部可选项，包括待确认项 | 「全选（含待确认）」与 ⌘A 相同。「全选可归档项」仅补选可归档项，保留手动勾选的待确认项 |
| 已保留、已归档、整理记录或无可选结果 | 不勾选文件 | 无可用的批量勾选操作 |

重复按 ⌘A 不取消勾选。「取消全选」清空当前可见的勾选。搜索有文字或输入法正在组字时，按键交由文本编辑器处理。切到其他页面、打开菜单或确认窗口时，后台列表不接收全选。详见[筛选组合测试](../../Tests/InstallerShelfTests/VisibleCheckTests.swift)和[原生窗口测试](../../Tests/PluginShelfTests/InstallerSelectAllTests.swift)。

刷新时，待确认项的人工勾选要核对文件身份、大小、类型、修改时间、判定依据和保留状态。构建 59 对普通文件还核对状态变更时间。只读挂载可能更新映像元数据，映像仍走原有检查。目录自身的时间不能证明内部未变，目录的识别结论不得跨扫描沿用。

排序索引的作用域是当前快照、页面、格式与比较器。已有全量顺序时按该顺序筛选。第一次只查少量 ISO 时先筛后排，过半时才建立全量名称顺序。按勾选排序的结果随勾选失效，音频插件集合随识别结论失效。文件快照变动时废弃全部旧行号。只有可见行参与当前批量操作，不能把排序缓存当成执行清单。

同一批次中的多个硬链接共享状态变更时间。移动第一个名称时以文件描述符固定对象，仅当系统只报告改名且其余身份字段未变时，后续名称才采用这次改名产生的新时间。监听失败时沿用原检查。相关回归见 [InstallerPropertyTests](../../Tests/InstallerShelfTests/InstallerPropertyTests.swift)。

只看音频与排除音频互斥，前者跨范围展示已确认项，后者隐藏已确认项。报告通过独立的 `pluginSelection` 和 `selectedPlugins` 管理用户手选的、未保留的待整理对象，包括疑似项。行高亮属于浏览状态，执行前应以实际所用的选择集合和确认数量为准。

## 六、归档、恢复与移至废纸篓

### 提交顺序

[存储层](../../Sources/InstallerShelfCore/ShelfStore.swift) 的 `Journal.edit` 通过 `State.lock` 上的排他 `flock` 串行化写入，取得锁后重新加载状态，使用原子写入保存记录。只读快照不持写锁，协调结果可以只存在内存里。日志损坏时界面可能仍可展示文件，同时警告并禁止写入。此时保留原始状态供诊断，清空日志会丢失来源信息。

归档在锁内重新扫描用户选中的名称，去重并核对磁盘信息、候选理由和保留状态。`prepareArchive` 核对标准位置。若标准目录缺失，可按记录寻找匹配的隐藏目录。存在多个匹配时拒绝猜测。非标准目录只展示与历史匹配的内容。只有执行明确的归档操作且没有额外文件时才可改回标准名称，普通 `.DS_Store` 属于允许的例外。

重名从 ` (2)` 开始，保留扩展名，按 UTF-8 字节数满足 `NAME_MAX`，同时以小写名称预留本批次目标。真正移动使用 `renameatx_np` 和 `RENAME_EXCL`，即使其他进程抢先创建目标，也不会覆盖已有文件。先写 `filing` 意图，再逐项移动并记录成功与问题。批次允许部分完成，界面应让用户看到每一项的去向。

恢复按批次，可进一步指定条目 UUID。移动前记录 `restoring`，核对归档对象身份。若原位已有同名文件，保留两份，让用户先处理冲突，再用同一个历史条目重试。恢复成功标为 `restored`。避免自动删除占位文件，也不要靠新增后缀偷偷改变用户要求的原位恢复。

### 为什么废纸篓需要单独的记录

确认请求关联请求 ID 和发起时的存储。来源可为下载区、已跟踪归档或无历史归档。已跟踪归档沿用原条目，其余对象另建批次。每个对象先写 `trashing`，再重新打开相关目录并核对身份与磁盘版本，调用 `FileManager.trashItem`，成功后记录 `trashed`。检查点写入失败时停止继续处理后续对象，防止真实变更越过可核对的日志范围。

移入系统废纸篓后，应通过 Finder 的废纸篓检查文件。归档“恢复原位”依赖仍位于归档区的对象。两条路径的恢复能力不同，提示文案不能承诺所有删除都可从应用历史一键撤销。

### 进程中断后怎样解读日志

| 未完成状态 | 重新打开时能证明的事实 | 处理 |
|---|---|---|
| `filing` | 在可用归档目录找到预期名称与身份 | 转入 `archived`。目录可用但无匹配则移除未完成意图，归档目录不可用时暂留 |
| `restoring` | 归档仍匹配，或原位已匹配 | 前者回到 `archived`，后者进入 `restored`。两边都无法证实时保留未决状态 |
| `trashing` | 原来源仍是同一对象 | 已跟踪归档回到 `archived`，临时意图移除 |
| `trashing` | 原来源消失或被替换 | 缺失无法证明系统废纸篓已接收，不能补写一次未经证实的成功 |

事务锁只能协调遵守同一锁协议的写入者。其他程序仍可能在检查与系统移动调用之间修改目录。目录描述符、身份复核、排他改名和日志各自缩小一种风险，无法保证整批操作在所有外部干预下同时成功。

## 七、合成测试与性能复核

### 从问题定位到测试

| 症状或修改 | 最小构造与预期 | 相关测试 |
|---|---|---|
| 文件没有出现在安装包页 | 临时根目录放入非空 `Demo.pkg` 与 `Demo.pkg.随机.part`，随后移走临时项再扫。比较未完成数量和候选变化 | [普通归档识别](../../Tests/InstallerShelfTests/InstallerArchiveRecognitionTests.swift)、[存储层](../../Tests/InstallerShelfTests/ShelfStoreTests.swift) |
| 压缩包误报 | 构造只有文档的 `Demo.vst3/Contents/MacOS/Readme.txt` 和带普通文件 `Demo` 的正例，比较格式与证据路径 | [音频检查](../../Tests/InstallerShelfTests/AudioPluginTests.swift)、[ZIP](../../Tests/InstallerShelfTests/ZipInstallerTests.swift)、[原生归档](../../Tests/InstallerShelfTests/NativeArchiveInstallerTests.swift) |
| 识别结果陈旧 | 先识别，再同名替换文件，另设一个只改子项的目录。比较检查次数和结果，保留未变普通文件作复用对照 | [缓存](../../Tests/InstallerShelfTests/RecognitionCacheTests.swift) |
| 停止后选择错乱 | 首批完成后停止，检查已完成集合，再识别补齐。切换筛选后核对普通勾选与报告选择 | [选择](../../Tests/InstallerShelfTests/PluginSelectionTests.swift)、[停止与重扫](../../Tests/InstallerShelfTests/AudioPluginTests.swift) |
| 更换管理目录后混入旧记录 | 两个临时根目录放同名文件，分别建立记录并来回切换。再模拟目录被替换 | [管理目录](../../Tests/InstallerShelfTests/ManagedFolderTests.swift) |
| 恢复冲突或中断 | 归档后在原位新建同名文件，恢复应保留两份。处理冲突后重试。另构造来源缺失的 `trashing` 记录，确认不会自动判为成功 | [存储层](../../Tests/InstallerShelfTests/ShelfStoreTests.swift) |

以下命令供维护者在仓库根目录选跑。修改某个分支时可以只保留相关测试名。新增文件操作测试请使用测试专属临时目录、合成内容和可控的废纸篓替身，避免使用个人下载目录。

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel \
  --filter 'recognitionReusesOnlyCompleteUnchangedRegularFiles|interruptedTrashNeverConfirmsAnItemJustBecauseItIsMissing|undoConflictLeavesBothItemsAndCanBeRetried|zipReadsSmallMembersByTheirLiteralNames|stoppingMidBatchPreservesOnlyCompletedItemsAndRescanFindsTheRest'
```

### 读懂优化记录

[1.4.0 验收记录](../release-1.4.0.md) 比较构建 46 和 47。同一台 macOS 27.2.1、SDK 26.5 环境，36 个合成 PKG 与 ZIP，采样 10 次，结果校验一致。首次检查中位数从 172.02 降到 128.51 毫秒，P95 从 246.02 降到 180.57 毫秒。重复识别中位数从 166.73 降到 1.95 毫秒，P95 从 198.30 降到 1.98 毫秒。[1.5.0 验收记录](../release-1.5.0.md) 中构建 47 和 48 的重复识别中位数分别为 1.941 和 1.947 毫秒，校验值为 180。

上述历史数据不代表当前提交、含映像目录、外接卷或全量变更时的性能。复查性能时先固定样本和系统版本，记录首次、原样重复、部分替换三种分布。检查结果数量、格式、完整性和校验值后，再解释中位数和尾部耗时。若速度突然提升，先排除漏扫、错误复用和提前超限。

## 八、给接手维护的开发者和 AI

记录故障时用合成样本，省略私人路径和授权信息。

```text
系统与构建 = macOS 版本、处理器架构、应用构建号、链接 SDK
入口 = 普通列表 / 单项检查 / 完整识别 / 归档历史
根目录 = 默认或自选、是否外接、是否重新挂载
合成目录树 = 各级相对路径、普通文件或目录、字节数、临时文件
初筛 = 候选理由、是否保留、是否勾选、活动筛选
识别 = verdict、formats、isComplete、未完成原因、是否检查映像
操作 = 归档 / 恢复 / 移至废纸篓、确认数量、是否取消
前后状态 = 来源身份是否一致、目标是否已存在、历史状态、逐项问题
预期与实际 = 哪一层首次出现差异、最小复现测试名
```

列表缺项先看下载保护和目录绑定，确认项不足再看证据路径、工具退出与预算，结果忽新忽旧再看版本复核和任务代次。移动失败时核对意图记录、实际位置和历史。提交改动时附最小输入、修复规则和相邻反例。
