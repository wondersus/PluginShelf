# PluginShelf · macOS 音频插件管理器

PluginShelf 帮你回答三个问题：这台 Mac 装了哪些插件？这个安装包装了哪些文件？今天试装的东西，明天怎样撤回？它提供简体中文原生界面，可以按格式批量停用插件、查看 Installer 收据，也可以把暂存的旧版本恢复到原路径。

**当前版本为 0.5.0（构建 20），最低系统为 macOS 15.0。** 在「资源库 → 安装包」点击「一键识别插件安装包」，即可同时检查当前管理目录和已归档的安装包。首次默认使用系统下载目录。点「选择文件夹…」可以改为其他文件夹，「恢复默认」切回下载。每个目录有自己的归档、保留项目与整理记录。点「音频插件」可筛出并勾选已确认的安装包。在识别结果中也可逐项勾选、全选已确认项，并直接归档所选项目。结果按实际插件载荷、仅有名称线索、无法判断和未发现分组，点击文件旁的 Finder 按钮可定位原件。插件库和安装包列表支持点击列头排序。「跟随系统」会随 macOS 实时切换窗口及面板外观。[0.5.0 使用说明与维护记录](docs/0.5.0.md)

![PluginShelf 的 Material 3 Expressive 插件库，显示连接式格式筛选、表格和停靠详情](docs/plugin-library.png)

图中是用虚构插件生成的实际应用界面。

## 0.4.7 Material 3 Expressive 本机预览

插件库、安装收据、恢复区、清单对比和应用内弹窗使用统一的字级和组件。浅色用冰青与琥珀，深色用墨蓝与暖橙。插件详情默认停靠在列表右侧，通过详情按钮显示或隐藏。按 **⌘F** 从任一页面回到插件搜索。 [设计研究和规格](docs/material-design.md)

0.4.1 修正了侧栏高亮叠层。选中背景和焦点由 macOS 绘制，图标随选中状态调整对比。

0.4.2 为插件库和恢复区的全选按钮增加了「取消全选」。

0.4.3 统一标题、正文、标签、表格与表单的字号和字距，并加深一档描边。应用优先使用本机的 Smartisan T 黑，苹方作为默认回退。 [字体与界面规格](docs/material-design.md)

0.4.4 内置效果器和软件乐器的厂商别名库，支持通过插件的父文件夹识别厂商，并在插件详情显示识别来源。

0.4.5 从色卡照片取色，设计浅色和深色两套配色。工具栏「外观」支持浅色、深色和跟随系统，并记住上次选择。侧栏各项统一字重，控件与卡片使用 1.5 pt 普通描边。App 图标采用原创的拉丝银色机架、琥珀波形和青色旋钮，按 macOS 标准尺寸分别绘制。 [外观与图标规格](docs/material-design.md)

0.4.6 在最窄窗口也将插件详情停靠在列表右侧。详情栏随可用宽度收窄，列表可横向滚动到版本和日期列。

0.4.7 为左侧导航、可选列表和格式筛选应用主题选中底色。浅色用琥珀和薄荷绿，深色用暖棕和墨绿。

## 快速开始

1. 从本项目的本地构建目录或发布者提供的 Release 取得 `PluginShelf-universal.zip`，解压后打开 `PluginShelf.app`。也可以按下文从源码构建。
2. 首次打开会扫描当前用户和全机的标准插件目录。选择一行可看到路径与 Bundle ID，双击可在 Finder 中定位。第一次扫描只有读取操作。
3. **只想试用新插件**时，先在「清单对比」点「记录当前清单」，再安装。完成后按 **⌘R**，回到「清单对比」查看增加、移除和变更的路径。
4. **只想停用某个格式**时，在「插件库」选择格式并选中目标，点「预览停用…」。核对路径、数量与估算大小，然后点「移入恢复区」。
5. **想卸载安装包的关联文件**时，去「安装收据」按包标识或插件名称查找。选中收据，检查预设、偏好、独立程序和文件明细，勾选确实要处理的项目。实际移动前会再次核对归属。
6. 想直接卸载时，预览底部可切换「卸载到废纸篓」，再点「确认卸载到废纸篓」。程序只把本批成功暂存的项目交给 Finder。
7. 恢复区按操作批次排列。选中项目后可「恢复原位」。确认项目和旧工程都不再需要它时，才用「移至废纸篓」。清空由 Finder 管理。

### 一个常见的实际操作

假设某个合成器同时装了 AU、VST3 和 AAX，你用 Logic 编曲，又把 VST3 用在另一个宿主。搜合成器名称，先核对三条结果的位置，再把格式筛为 AAX，选中并预览。此操作只移动选中的 AAX 文件。以后要用 Pro Tools，直接从相应批次恢复。如果原位置已经安装了新版 AAX，恢复会保留两份文件的位置，并在旧版的记录上显示冲突。

## 参考应用调查

参考样本来自用户提供的 **Audio Plugin Uninstaller 1.1.1（build 230）**。下面区分样本元数据、厂商公开的工作流和本项目的实现，便于审阅代码的人复核依据。

| 调查项目 | 核对结果 |
| --- | --- |
| 样本身份 | Bundle ID 为 `com.widebluesound.AudioPluginUninstaller`，主程序有 arm64 和 x86_64 两个切片。 |
| 构建信息 | 样本 Info.plist 标注最低系统 10.14、SDK 13.1、Xcode 14.2。签名显示 Developer ID Application、hardened runtime 和已装订的公证票据。 |
| 制作与资源 | 样本版权信息标明 Wide Blue Sound 与 CoreCode Limited，包内有编译后的界面、本地化资源、字体和特权辅助程序。PluginShelf 的源码、界面与图标独立制作。 |
| 功能证据 | 厂商描述了收据卸载和全部插件两种模式，也列出了六种格式。样本界面资源中还出现安装日期、内容大小、保护目录、忽略包、生成文件与空目录等选项。 |
| 证据边界 | 样本资源混有通用 UninstallPKG 文案，静态字符串只能证明相应文本存在。包内 FAQ、历史与说明 HTML 只有占位内容。没有在真实插件上执行参考程序的卸载。 |
| 版本和价格 | 调查时厂商页面列出 1.1.2，标价 9 美元。本文针对用户提供的旧版本与厂商公开工作流，仓库无需附带原版应用。 |

厂商页面提供两种模式的说明、格式列表、当前售价和版本。[Wide Blue Sound 产品页](https://www.widebluesound.com/audio-plugin-uninstaller/)

### 功能对应

| 工作流 | PluginShelf 实现 |
| --- | --- |
| 全部插件 | 按实际文件扫描，支持手动拖入目录且没有收据的插件。按格式和安装范围筛选，按名称、路径或标识搜索，支持 Finder 定位和多选。 |
| 安装包卸载 | 从 Installer 收据反查音频插件、同包独立程序及关联文件。预览后先暂存，最后由用户决定是否移至废纸篓。 |
| 共享文件 | 收据模式检查系统记录的拥有者。移动整个插件包或独立程序前，还会检查其现存子项。多个拥有者、未登记子项或归属查询失败都会保留该项目。 |
| 偏好与空目录 | 识别与插件 Bundle ID 精确匹配的用户偏好，以及规定范围内已为空的收据目录。两者都需要手动勾选。 |
| 保护与忽略 | 可保护路径、整棵目录或单个插件；也可隐藏某张收据，再从规则面板恢复显示。 |
| 操作记录、收据清理 | 保留每批的原路径、状态和错误。完成清理后可单独核查并移除符合条件的第三方系统收据。 |
| 频繁试装 | 增加可恢复停用、同名保护、安装前后清单对比、完整 JSON 清单导出、独立插件包复制安装和命令行只读扫描。 |

界面布局、管理员授权方式、允许移动的文件范围和升级机制均有差异。原版的常驻提权辅助程序和自动更新服务没有纳入本实现。桌面端通过本地文件系统和系统工具工作。

## 插件库与扫描范围

下表的 `Library` 分别代表 `~/Library` 和启动卷的 `/Library`。会进入格式目录内的厂商子目录，遇到插件包后将其作为一个项目。相同产品在两个目录中各有一份时，列表也保留两条。

| 格式 | 后缀 | 相对 Library 的目录 |
| --- | --- | --- |
| Audio Units（AUv2） | `.component` | `Audio/Plug-Ins/Components` |
| VST2 | `.vst` | `Audio/Plug-Ins/VST` |
| VST3 | `.vst3` | `Audio/Plug-Ins/VST3` |
| AAX | `.aaxplugin` | `Application Support/Avid/Audio/Plug-Ins` |
| CLAP | `.clap` | `Audio/Plug-Ins/CLAP` |
| RTAS | `.dpm` | `Application Support/Digidesign/Plug-Ins` |

- 名称取插件文件名。版本取 Info.plist 的短版本，缺少时回退到构建号。没有可读版本时显示「—」。扫描不会载入插件的可执行代码。
- 外层符号链接以链接项目出现。原生移动只移动链接本身；目录别名或符号链接指向的整棵外部库不作递归扫描。符号链接项目仅使用普通权限移动。
- 隐藏项目会跳过。权限或目录访问错误可在扫描提示中查看。自定义 VST 路径、外置卷、宿主内置插件、AUv3 容器应用和厂商自建索引不在这六个固定扫描根中。
- Waves 等产品可能让多个效果共享一个外层插件壳。在插件库中停用该文件会一起影响壳内提供的效果。右键保护该路径可以避免把整组效果移走。
- 「全部位置」可区分用户与全机副本。多选使用 ⌘ 点选或 Shift 连选。筛选改变后，批量停用只纳入仍可见、已选择且未受保护的项目。

## 分类、系列与检索

- 插件库的厂商、类型、格式、安装范围与日期条件可以叠加。按名称、厂商、类型、系列、版本和日期排序。信息不足的条目可右键「编辑分类」。有可靠元数据的同厂商同名兄弟格式可以为未识别条目补充类型。
- AU 读取 `AudioComponents`，VST3 读取包内可选的 `moduleinfo.json`，支持 JSON5、旧版目录和一个文件里多个音频类的情况。厂商依次采用手动分类、插件声明、已知 Bundle ID，以及格式根目录内距离插件最近的可匹配父文件夹。没有匹配依据时显示「未识别」。详情中的「厂商来源」会显示对应来源，父目录匹配会带上实际的文件夹名。扫描只读，无需加载插件或联网。 [Apple Audio Components](https://developer.apple.com/documentation/audiotoolbox/audio-components) · [Steinberg VST3 moduleinfo](https://steinbergmedia.github.io/vst3_dev_portal/pages/Technical%2BDocumentation/VST%2BModule%2BArchitecture/ModuleInfo-JSON.html)
- 厂商库收录 450 多个品牌，包括混音效果、母带、吉他处理、合成器和采样音源。支持 `SSL`、`TDR`、`UADx`、`NI`、`AAS`、`bx` 等别名，也兼容 `Mäag Audio`、`Maag_Audio` 和 `ＡＡＳ Plug-Ins` 这类目录拼写。 [厂商数据](Sources/RackCore/VendorAliases.swift) · [Plugin Boutique 厂商目录](https://www.pluginboutique.com/manufacturers) · [Plugin Alliance 合作品牌](https://www.plugin-alliance.com/collections/all) · [Native Instruments NKS 合作厂商](https://www.native-instruments.com/pages/nks-partners)
- 安装时间优先用匹配路径的安装收据日期。无有效收据时显示文件创建时间，界面会标明来源。复制、迁移和恢复备份可能保留创建时间，因此用「只显示有安装收据日期的插件」可以只看有收据依据的条目。
- 在插件库搜索框可组合多个词，用引号保留短语，用减号排除条件。例如 `vendor:"Acustica Audio" format:vst3 -version:ZL`。`vendor:SSL`、`厂商:TDR` 也能按别名查到对应厂商。字段还包括 `type`、`family`、`path`、`id` 及对应中文名称。可用 `date:2026-11-30` 查某天，或用 `after:` 与 `before:` 限定日期。可保存当前检索，并收藏或复制插件路径。
- 右键选「查看产品系列」即可查看同一组的完整路径、格式、真实版本号和命名变体。明确识别为 Acustica 的名称支持常见的数字发行版、ZL、EQ、COMP、PRE 和 STRIP，例如 `SAND4ZL` 与 `SAND 3 Comp`。不同条目始终各自保留，猜不准的名称可手动设置系列，多选后可一次归入同一系列。[Acustica ZL 说明](https://acusticaudio.freshdesk.com/support/solutions/articles/35000097959-what-is-a-zl-instance-for) · [Aquarius 用户指南](https://acusticaudio.freshdesk.com/support/solutions/articles/35000185197-aquarius-desktop-application-online-user-guide)

## 一次对宿主隐藏全部插件

先保存工程并退出宿主。在「插件库」右上角点「对宿主隐藏全部插件…」，检查数量并点「隐藏」。范围包括当前用户与全机的六种标准插件目录，以及已注册的 AUv3。如果宿主另设 VST 或 CLAP 等扫描路径，点「添加宿主的自定义扫描目录…」。这次操作会处理整个扫描范围，列表筛选和勾选不影响结果。全机目录改动会影响其他用户。

重开宿主并重新扫描插件。「恢复宿主可见」可一键还原这个批次，退出 PluginShelf 后仍然有效。隐藏期间新装的插件可以通过旁边的菜单追加。应用会列出保护规则、冲突、未连接的磁盘及仍在注册的 AUv3，宿主内置效果与私有格式由宿主管理。[操作与维护记录](docs/0.5.0.md#构建-20-的需求与计划)

## 整理宿主的插件文件夹

选中插件后打开「整理目录」，选择按厂商、类型或两者整理。预览显示源路径、目标路径和跳过理由。确认后，符合条件的包移入同一个格式目录下的 `PluginShelf/` 分类子目录，例如 `~/Library/Audio/Plug-Ins/VST3/PluginShelf/Desk Audio/效果器/`。

首版物理移动覆盖当前用户标准目录顶层、无安装收据且具备独立入口的 VST2、VST3、CLAP 插件包。全机目录、AU/AAX/RTAS、符号链接、受保护、疑似有同目录配套文件、已知 Acustica 或 Waves 共享壳保留原位。宿主对嵌套路径的发现能力受宿主和版本影响，先关闭宿主，整理后重扫并在工程副本核对加载与自动化。如果不再识别，从「恢复区」选中「已整理」记录恢复原位。遇到同名文件会报冲突，保留两份内容。[Ableton 官方扫描目录说明](https://help.ableton.com/hc/en-us/articles/115000349184-VST-AU-plug-in-doesn-t-appear-in-Live-s-Browser)

## 插件损坏后的排查研究

[插件故障诊断与工程恢复计划](docs/plugin-recovery-plan.md) 记录了架构、代码签名、宿主扫描、授权、供应商资源和项目迁移的诊断顺序。计划中的诊断与恢复助手尚未实施。

## 收据模式怎样决定哪些文件可以移动

1. 在「安装收据」中通过系统的 `pkgutil --pkgs-plist` 列举收据，跳过 Apple 命名空间，读取启动卷第三方收据的包标识、版本、安装时间、安装基准目录和相对路径。厂商偏好设置、文件名和安装包标识是不同的信息。
2. 把相对路径与收据安装基准组合。至少一个路径落入已知音频插件目录，这张收据才进入列表。收据仍存在时，已经消失的插件也可被识别。只有资源、没有插件路径的附属包不会借厂商名字自动并入。
3. 选中收据后，在「收据操作 → 文件明细」中可筛选原始路径和保留说明。插件内成员折叠成外层插件包，`/Applications` 中的独立程序也按完整应用处理。
4. 普通关联文件仅纳入两层 Library 下的 `Audio/Presets`、`Audio/Impulse Responses`、`Audio/Sounds`、`Application Support`、`Preferences` 与 `Documentation`。其他程序包、framework 和扩展的内部文件会被保护。安装记录中范围外的文件仍能在明细中查看。
5. 收据视图默认仅勾选该收据的插件。预设、样本、配置、独立程序和空目录都需主动选择。一个厂商套装收据可能包含多款产品，请展开明细核对勾选数量。
6. 预览用 `pkgutil --file-info-plist` 检查每个候选根的拥有者，同时估算文件逻辑大小。执行时重新查询；对于整包，还逐个检查当前存在的内部成员。只要发现共享文件或用户后来添加的未登记文件，就保留整个包，并把首个阻止移动的路径写入记录。包内文件多时，这一步可能较慢，可以停止后续项目。
7. 对后来才生成的偏好，候选路径限于 `~/Library/Preferences/<Bundle ID>.plist`。普通文件、非 Apple 标识、精确命名、已扫描且归属于该收据的插件是必要条件。另一个在装插件使用同一标识时予以保留。属于其他收据的偏好也会保留。
8. 可选空目录必须在允许的关联目录范围内、有单一收据归属，并且移动时仍为空。如果先移走文件才产生空目录，可刷新后再次检查。通用根目录会保留。

**两种模式适用的对象不同。** 插件库按你选中的外层文件操作，适用于无收据的安装，也允许你明确停用一个插件壳。收据模式用安装登记限制操作，适用于检查同一安装器带来的文件。若包内后来加入了个人预设，收据模式可能保留整包；你仍可以在 Finder 检查其内容。

## 暂存、恢复与真正释放空间

| 动作 | 对磁盘和宿主的影响 |
| --- | --- |
| 预览 | 读取名称、大小、路径和适用的收据归属，显示会保留的根项目。包内深层归属在实际移动前核对。 |
| 移入恢复区 | 把文件从扫描目录移动到当前用户的 PluginShelf 数据目录。通常要重开宿主或重新扫描才会反映变化。文件仍占空间。 |
| 恢复原位 | 仅当原父目录存在且目标位置空闲时移动。原路径已有新版时会记录错误，旧版继续保留在恢复区。 |
| 移至废纸篓 | 从暂存位置交给系统废纸篓。批次留有记录；之后需要从 Finder 管理这些文件。 |
| 清空废纸篓 | 由用户在 Finder 中执行。预览数字是逻辑字节估计；APFS 克隆、硬链接与压缩会影响最终释放量。 |

每个文件保存独立状态。一次批量操作中，有权限的项目可能成功，另一些可能因共享、权限或路径变化被保留。请按批次查看结果。中止操作只影响后续尚未完成的项目。恢复区不是磁盘备份，同一磁盘失效也会影响暂存内容。

**“恢复原位”提示文件已存在**时，先查看原路径与批次日期。想留下新版，可以继续保留旧版；确实想回退，则先把在用的新版停用到另一个批次，再恢复旧批次。两个版本各有记录。

**需要移除 Installer 收据**时，在该收据的「收据操作」中选择「核查并移除收据…」。仅当相关插件已离开原路径、恢复区没有待处理的相关项目，且没有独占或归属不明的残留文件时才可继续。确认后会再次核查，并通过系统管理员授权执行针对该包 ID 的 `pkgutil --forget`。这是单独的不可撤销操作。安装同一产品时可以让原安装器写入新收据。一般试用或换版本只需要停用、恢复。

## 针对经常安装和卸载的功能

### 安装本地独立插件包

用「安装本地插件…」或 **⌘O** 选择单个插件包。应用检查格式、`Contents/Info.plist` 和声明的可执行文件，把它复制到当前用户对应的标准目录。先复制到同目录的临时名称，成功后才切换到正式文件名。同名目标会保留，来源也会保留。

`.pkg`、`.dmg`、压缩包、AUv3 应用以及需要独立内容库或驱动的产品，请按厂商的安装流程处理，然后刷新插件库。插件能否加载取决于宿主使用的格式、插件自身架构、签名、依赖与授权。应用的通用二进制不会转换插件架构。

### 保护常用插件和工程依赖

在插件行上右键「保护所选路径」，或从侧栏「保护与忽略规则」添加整个文件夹。选择一个插件内部的文件也会阻止停用它的外层整包。在规则面板可逐条取消。右键收据可将其隐藏；隐藏后该插件仍可在插件库中找到。

### 清单基准与导出

「清单对比」保存一个基准。刷新时按绝对路径比较名称、版本、Bundle ID、安装范围、链接标志和外层修改时间。路径变化显示为旧项移除与新项增加。修改包内某个文件却没有改变这些外层元数据时，可能没有差异。它适合追踪安装变化，安全取证另需内容哈希。

用 **⇧⌘E** 导出当前完整清单。JSON 包含时间和各插件路径，可在更换电脑前留档。一个基准会被下一次确认的「更新基准」替换。导出文件包含本机用户名路径与插件名单，分享问题报告前可自行删减。

## 权限、数据与故障恢复

- 使用普通用户权限扫描与移动。同一卷上的原生移动使用排他式 rename，遇到同名目标会失败。跨卷暂存会报告错误。没有对系统音频目录批量改权限的步骤。
- 在侧栏勾选「批量授权移动」（原「Finder 协助移动」），一次选择多个插件并确认停用或恢复。应用先移动可直接处理的文件，再为确实需要管理员权限的项目统一请求一次系统授权。系统面板显示本批项数。取消会保留尚未处理的文件，已完成的项目可在恢复区核对。开关仅在此次打开应用期间生效。安装收据的移除仍单独确认。
- 退出会占用插件的宿主再移动文件。应用不会自动结束 Logic、Live 或 Pro Tools，亦不会清理它们的缓存。宿主仍显示旧条目时，重启宿主并使用其内置插件重新扫描功能。
- 数据根目录为 `~/Library/Application Support/PluginShelf/`。其中 `baseline.json` 保存基准，`Batches/<批次 UUID>/manifest.json` 保存记录，每个条目有独立子目录保留原文件名。`.lock` 用于协调进程。保护路径与忽略收据写入应用的 UserDefaults。
- 写入操作先保存计划，再移动文件，随后逐项原子更新 JSON。下次加载时会核对设备号、inode 和文件位置。可确认在暂存位置的项目可恢复；两边都无法核对时标记「需核查」。同一恢复区已有操作持锁时，另一请求会返回提示。
- 清理应用自身前，请先处理恢复区。手动删除整个 PluginShelf 数据目录会连同停用的插件一起删除。需要备份时，应同时复制批次记录和对应的内容子目录。
- 应用运行时不依赖账号、云服务、远程规则或第三方 Swift 包，支持离线使用。安装收据信息由 macOS 的本地 Installer 数据库提供。

## 从源码构建

需要 macOS、支持 Swift Testing 的 Swift 工具链（本地使用 Swift 6.1.2），以及 macOS 15 或更新的 SDK。可以使用 Xcode，也可以使用含相应 SDK 的 Command Line Tools。工程使用 Swift Package Manager，构建脚本还使用系统的 `lipo`、`codesign` 和 `ditto`。请在仓库根目录运行命令。

```sh
swift --version
xcrun --show-sdk-version
swift test --disable-xctest
./scripts/build-app.sh
open dist/PluginShelf.app
```

脚本分别以 `arm64-apple-macosx15.0`、`x86_64-apple-macosx15.0` 为目标构建 Release，将切片合并，生成图标和标准 App bundle，签名后验证，再压缩为可分享的 ZIP。默认使用本地 ad-hoc 签名，产物在以下位置。

```text
dist/PluginShelf.app
dist/PluginShelf-universal.zip
```

调试界面可运行 `swift run PluginShelf`。测试 Finder 自动化、签名或系统启动行为时，应当打开打包后的 App。

### 核验拿到的发布包

```sh
app="dist/PluginShelf.app"
lipo -archs "$app/Contents/MacOS/PluginShelf"
xcrun vtool -show-build "$app/Contents/MacOS/PluginShelf"
codesign --verify --strict --all-architectures "$app"
shasum -a 256 dist/PluginShelf-universal.zip
"$app/Contents/MacOS/PluginShelf" --check
```

最后一条命令只扫描，输出系统版本、插件数、警告数和实际警告，不打开窗口。两个切片的最低部署版本应为 15.0。签名校验检查包完整性，面向互联网分发时还要区分签名身份与 Apple 公证状态。

## macOS 15 / 27 验证记录

| 环境 | 已核验内容 | 验证边界 |
| --- | --- | --- |
| macOS 15.5，build 24F74，Apple Silicon | Swift 6.1.2、SDK 15.5，Debug 和 Release 构建，Launch Services 启动并确认可见主窗口，隔离目录工作流测试，本机只读清单和收据抽查 | 写入测试使用自建临时插件。没有用参考 App 卸载生产插件。 |
| Intel 架构 | 从最终 ZIP 解出后，x86_64 切片经 Rosetta 在 macOS 15.5 上成功完成只读扫描，arm64 原生运行返回相同计数；两切片最低部署版本均为 15.0 | Intel 硬件验收应记录对应机型与系统版本。 |
| macOS 27.0.1，build 26A434，Apple Silicon | 此前版本通过 GitHub Actions 的系统版本断言、源码构建、测试和通用二进制的扫描检查 | Material 版的图形外观、显示边框与管理员弹窗待交互验收。 [历史运行记录](https://github.com/simonli41/PluginShelf/actions/runs/46352454508) |
| 管理员交互 | 停用、恢复可分别按批向 macOS 请求一次授权。收据移除另有确认。 | 临时目录测试覆盖多个受限目标、取消、同名冲突与逐项恢复。详见 [0.5.0 构建 19 维护记录](docs/0.5.0.md#构建-19-的需求与计划)。 |

Apple 已发布 macOS 27 Golden Gate SDK 及系统变更说明。兼容性记录应同时注明构建 SDK、最低部署目标和实际运行的系统版本。[Apple macOS 27 Release Notes](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes)

构建任务在 macOS 15 打包并上传 ZIP，两个验证任务各自解出同一份 ZIP，核验签名并运行只读扫描。27 作业使用 `xcode-27` 标签，会断言实际系统版本，再使用 Apple SDK 生成 arm64 App，检查 Mach-O 记录的 SDK 版本。应用的侧栏、窗口工具栏和系统菜单使用原生组件。 [macOS 兼容性工作流](.github/workflows/macos.yml) · [Apple Liquid Glass 指南](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)

### 测试复现

日常测试使用临时的用户 Library、系统 Library、应用目录、偏好域与恢复区。下列两个可选测试分别读取真实安装数据库、把一个随机命名的临时测试插件送入系统废纸篓。后者核对文件身份后清理自己的测试件。

```sh
# 隔离环境测试
swift test --disable-xctest

# 完整本地核验，包含可选的真实系统集成
PLUGIN_SHELF_LIVE_READ=1 PLUGIN_SHELF_TEST_TRASH=1 swift test --disable-xctest --no-parallel

# 用虚构的插件清单重新渲染 README 配图
PLUGIN_SHELF_SCREENSHOT="$PWD/docs/plugin-library.png" \
  swift test --disable-xctest --filter libraryPreviewStageRestoreThroughModel
```

本地完整串行运行通过 20 项测试。覆盖六种格式、双安装范围、厂商子目录、避免重复扫描包内插件、含空格路径、拒绝越界、源文件变化、符号链接、共享子文件、精确偏好与空目录、真实废纸篓、恢复冲突、中断记录重建、损坏批次隔离、安装复制、快照差异、收据清理前置检查，以及界面模型的检索、预览、停用、恢复整条路径。测试也覆盖 AU/VST3 分类、Acustica 命名变体和 JSON5 元数据、旧版清单兼容、目录整理、冲突处理、撤销和字体回退。真实安装数据库的检查只记录汇总，并抽查候选插件与系统收据拥有者的一致性。

手工验收可以从一个临时用户账户开始。先记录基准，在用户 VST3 目录放入测试插件，刷新并核对新增；停用后重新打开宿主，恢复后再次扫描。再让旧版停用、安装同名新版，核对恢复冲突是否保留两份文件。对于需要管理员身份的目录，应同时试一次取消授权和一次在测试目录内授权。发布验收记录可附上系统构建号、芯片、SDK、签名类型、测试输出及宿主名称。

## 常见问题

**为什么插件库里有，收据页却没有？** 拖放复制、脚本自行生成文件、厂商下载器或旧收据已被清理，都可能让系统没有可用的路径记录。按文件管理即可。刷新后收据列表会重新生成。

**为什么显示同名两条甚至多条？** 先看格式、用户范围和完整路径。同一产品的 AU 和 VST3 是两份独立文件；同一格式也可能同时安装在用户目录与全机目录。选择前可用 Finder 定位。

**为什么提示文件归属不唯一？** 多张收据都登记了该路径，或者包内存在不属于所选收据的文件。错误记录会显示阻止移动的路径。需要处理整套产品时，可以结合厂商的卸载说明判断其影响。

**为什么估算有几 GB，操作后可用空间几乎没变？** 暂存保留所有内容；移到废纸篓以后内容仍存在。最终释放量还取决于文件系统的共享数据块以及其他文件对同一内容的引用。

**为什么恢复遇到权限错误或路径不存在？** 先核对原安装目录是否仍在、目录有无变为符号链接，以及是否已有新版占位。可右键查看暂存文件。目标父目录缺失时，先确认并恢复正确目录结构，再重试恢复操作。

**为什么音色库还在？** 外置硬盘上的采样、厂商共享内容、收据之外的用户文件可能被多个产品使用。PluginShelf 不按厂商名猜测文件归属。预设或音色库位于受支持目录、且收据提供明确归属时可勾选处理。

**可以用来装需要许可的插件吗？** 本工具负责文件安装、停用与恢复。插件激活、签名校验和厂商授权管理继续按产品自身流程执行。

## 仓库结构与发布

| 路径 | 职责 |
| --- | --- |
| [Package.swift](Package.swift) | 平台版本、应用、核心库和测试目标 |
| [Sources/PluginShelf](Sources/PluginShelf) | SwiftUI 原生窗口、中文界面、筛选、多选、任务状态和异步交互 |
| [Sources/RackCore/Library.swift](Sources/RackCore/Library.swift) | 格式、路径边界、目录扫描、基本元数据、快照比较和本地安装 |
| [Sources/RackCore/Receipts.swift](Sources/RackCore/Receipts.swift) | 收据发现、路径组合、可选项和默认保留规则 |
| [Sources/RackCore/ReceiptRemoval.swift](Sources/RackCore/ReceiptRemoval.swift) | 移除收据前的剩余文件及恢复区核查、独立管理员请求 |
| [Sources/RackCore/Preview.swift](Sources/RackCore/Preview.swift) | 预览根项归属、逻辑大小和跳过原因 |
| [Sources/RackCore/Vault.swift](Sources/RackCore/Vault.swift) | 批次锁、逐项日志、暂存、恢复、废纸篓和中断恢复 |
| [Tests](Tests) | 隔离文件系统测试、界面模型工作流和可选系统集成 |
| [Resources](Resources) · [scripts](scripts) | App 元数据、Apple Events 权限说明、图标源和打包脚本 |

上传源码时包含上述文件、`.github`、`.gitignore`、`docs` 和本 README。构建缓存、私人清单、真实插件、恢复区以及原版 App 都不属于发布内容。仓库所有者可在公开发布时选择本项目源码的许可证。

**对外提供可直接下载的成品**时，发布者可用自己的 Developer ID Application 身份构建，完成 Apple 公证、装订票据，重新压缩签名后的 App，并把最终 ZIP 与其 SHA-256 一起放进 GitHub Release。当前本地压缩包采用 ad-hoc 签名；从互联网下载时系统可能拦截。源码构建可用于没有发布者公证包的情况。[Apple 软件公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

如果已配置发行证书和 notarytool 的 Keychain profile，可以使用下列发布流程。占位符需要替换为发行者自己的身份和配置名；这些命令没有在本仓库的本地验证中执行。

```sh
SIGN_IDENTITY='Developer ID Application: YOUR NAME (TEAMID)' ./scripts/build-app.sh
xcrun notarytool submit dist/PluginShelf-universal.zip --keychain-profile YOUR_PROFILE --wait
# 确认上一条结果为 Accepted 后继续
xcrun stapler staple dist/PluginShelf.app
xcrun stapler validate dist/PluginShelf.app
ditto -c -k --keepParent dist/PluginShelf.app dist/PluginShelf-notarized.zip
shasum -a 256 dist/PluginShelf-notarized.zip
```

问题报告建议包含系统版本与构建号、插件格式、用户或全机安装、对应操作模式、可复现步骤和错误原文。必要时附去除私人路径的收据标识或合成测试清单。
