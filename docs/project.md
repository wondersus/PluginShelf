# PluginShelf 项目指南

[开发手册](handbook/README.md) · [维护任务导航](handbook/maintenance.md) · [项目索引 JSON](handbook/index.json)

PluginShelf 的后续开发、问题追踪和发行统一在 `wondersus/PluginShelf`。开发起点为 lzc 的 1.0.0 构建 30，提交 `024f5ce89be8f1f543aaca5a19d50bdbfff84177`。2.0 开发分支是 `codex/pluginshelf-2.0.0`，独立版本从 1.0.1（构建 31）开始，当前正式版为 [2.0.0（构建 62）](https://github.com/wondersus/PluginShelf/releases/tag/v2.0.0)。Git 历史保留上游作者、`v1.0.0` 和历史标签。 [当前仓库](https://github.com/wondersus/PluginShelf) · [上游历史](https://github.com/simonli41/PluginShelf) · [构建 30 验收](build-30-sidebar-and-memory.md) · [构建 31 验收](build-31-independent.md)

2.0 的首个公开预发行包为 [构建 61](https://github.com/wondersus/PluginShelf/releases/tag/v2.0.0-beta.61)。构建 62 经确认转为正式版，原有预发行标签保留。正式版 ZIP、PKG 和校验文件沿用已验收的同一批文件。复查安装包全选时，先看[勾选范围与可见结果](handbook/installers.md)和[构建验收](release-2.0.0.md)。

## 历史迁移与回滚

以下记录描述最初迁移时的本地备份、Git 引用和远端配置。公开仓库的普通克隆只需在包含 `Package.swift` 的目录工作，无需迁移压缩包或旧工作目录。历史构建文档按当时的版本阅读，见[版本演进](handbook/history.md)。

- 主工作目录沿用 `PluginShelf`。原上游目录连同 Git 数据、未提交改动和未跟踪文件单独备份，备份不随公开仓库分发。
- 迁移 ZIP 的 562 个清单文件均通过 SHA-256 校验。主仓库由完整 bundle 恢复，已跑 `git fsck --full`。`refs/migration/builds/28` 至 `/30` 保存开发基线。旧草稿可从 `refs/migration/stash/001` 查阅。
- `upstream` 记录迁移包中的原 GitHub 地址，推送地址为 `file:///dev/null`。`origin` 指向独立维护的 `wondersus/PluginShelf`。后续提交使用对应的 GitHub 身份，本地验收标签为 `pluginshelf-build-<编号>`，公开发行标签采用 `v<版本号>`。 [独立仓库](https://github.com/wondersus/PluginShelf)
- 迁移 ZIP 的 `Archives` 保留历史安装包、性能样本和验收记录。`References` 保留独立 InstallerShelf 和早期识别集成实现，当前 SwiftPM 构建直接使用 `Sources/` 中的代码。
- 需要复核迁移基线时，在保留迁移引用的仓库中从 `refs/migration/builds/30` 开独立检出，普通克隆可使用上面的构建 30 提交。回退代码不会撤销已执行的文件操作。

## 运行数据

| 用途 | 独立版位置 |
| --- | --- |
| App 和安装器 | `/Applications/PluginShelf/PluginShelf.app`，包标识 `org.pluginshelf.independent.desktop`，PKG 组件 `org.pluginshelf.independent.desktop.installer` |
| 偏好设置 | `org.pluginshelf.independent.desktop`，包括主题、保护规则、分类覆盖、收藏、筛选预设 |
| 插件恢复与清单 | `~/Library/Application Support/PluginShelf Independent/` |
| 安装包日志和管理目录记录 | 同一应用数据目录下的 `Installers/` |
| 实际归档文件 | 下载或自选目录下的 `.安装包归档（PluginShelf）/`，上游版扫描会跳过这个隐藏目录 |

上游和独立版各自保存设置、操作记录和归档，但扫描同一批实际插件、收据和下载文件。请从持有相应记录的版本恢复文件，避免同时操作同一目录。

「插件库 → 停用或删除…」默认选择「停用并保留」，文件仍占用磁盘空间。恢复原位遇到同名文件时先处理冲突。安装包归档使用另一套整理记录。两类文件一旦成功移至废纸篓，都由 Finder 管理，无法通过应用内的恢复或撤销取回。详见[操作与排障](handbook/workflows.md)和[文件事务](handbook/vault.md)。

更新到构建 34 时，本机已有的独立版设置迁入新的偏好域。数据和归档目录在同一宗卷上改名即可保留文件身份。再次选择曾经管理的文件夹时，应用可通过整理记录识别唯一匹配的旧归档并恢复其中的项目。

## 结构与维护入口

| 层 | 入口及职责 |
| --- | --- |
| App 与原生窗口 | `PluginShelfApp.swift` 是 SwiftUI 入口，`--check` 走只读扫描。侧栏控制 `ShelfPageViewport` 中的 AppKit 宿主、页面缓存和滚动恢复。主题、排版、表格选中和动效由 `ShelfAppearance`、`ShelfDesign`、`ShelfTypography`、`ShelfNativeTable` 和 `ShelfMotion` 管理。应用内下拉菜单的定位、输入和动效在 `ShelfDropdown.swift`。 |
| 插件库和业务界面 | `Model` 发起扫描、加载收据、维护清单与恢复区。`CatalogModel` 提供筛选、排序、产品族与选区。操作面板包含安装、整理预览、停用、还原和宿主隐藏。 |
| RackCore | `Library` 发现插件，`Catalog` 与厂商表解释元数据。 `Receipts` 查询系统收据，`ReceiptRemoval` 处理卸载流程。 `Organizer`、`Vault` 和批量授权模块核对路径、移动文件及记录恢复意图。`HostVisibility` 和 `HostAudioExtensions` 核对宿主可见性。 |
| InstallerShelfCore | `Disk` 管理目录描述符，`InstallerScanner` 发现安装包，`ShelfStore` 持久化归档和恢复。`ArchiveInstaller`、`ZipInstaller`、`NativeArchiveInstaller` 和 `PackageArchiveMetadata` 读取有界的 ZIP、ZIP64、libarchive、PKG/XAR 等元数据。`AudioPluginInspector` 按载荷、应用类型与名称线索判定。`CArchive` 连接 Apple SDK 的 libarchive 和 zlib。 |
| InstallerShelfWorkflow | `ShelfModel` 管理下载、归档、历史、勾选、筛选与扫描代次。`PluginRecognitionReport` 发布识别进度和证据，App 的 `InstallerManagement/` 展示结果。 |
| 测试与发行 | 三套 Swift Testing 覆盖 RackCore、InstallerShelf 和 App，`Tests/Support/` 提供原生探针。脚本验证 App、ZIP、PKG、架构与最低系统。CI 在 macOS 15、26 和 27 跑兼容检查，另可手动选择 macOS 15 Intel。 |

SwiftPM 使用本地目标和系统库。版本由 `Resources/Info.plist` 管理。InstallerShelf 的 MIT 版权声明随 App 打包。迁移源码未包含 PluginShelf 主项目的独立许可文件，公开再分发前应核对从 lzc 获得的授权范围。 [InstallerShelf 许可](../Resources/InstallerShelf-LICENSE.txt)

## 开发、验收和发布

1. 从当前开发分支起任务，说明用户入口和可观察验收。业务逻辑、原生交互、打包变动按实际影响跑回归。涉及文件移动时用合成夹具验证重名、身份变化、取消和恢复。
2. 性能修改在同环境比较前后提交。用结果校验值确认工作量一致，记录中位数、P95、测试规模、SDK 和原生窗口条件。记录在本次版本验收文档，原始日志放 `dist/verification`。样本设计见[性能实验](handbook/performance.md)。
3. 确认候选提交、`Resources/Info.plist`、更新日志和发行说明对应。根据产物来源选择下面一条路径。

| 构建位置 | 如何交付 |
| --- | --- |
| 本机，适用于 [1.6.1 构建 50](release-1.6.1.md) | 从候选源码构建并验证通用 App、ZIP 和 PKG，保存 `SHA256SUMS.txt`。候选提交推到独立仓库 `main` 后，使用 [publish-release.sh](../scripts/publish-release.sh) 将本机产物上传到草稿，并重新下载核验。 |
| GitHub 运行器 | 从 `main` 手动触发 [release.yml](../.github/workflows/release.yml)，输入与 Info.plist 一致的版本。运行器从所选提交构建新包、执行校验，再通过同一脚本准备草稿。 |

公开草稿前核对目标仓库、提交、标签、下载文件、最低系统和签名、公证状态。[macos.yml](../.github/workflows/macos.yml) 在分支推送时会另外构建兼容性样本。要验证公开下载的那份包，手动指定发行标签和本地保留的摘要清单自身的 SHA-256。详见[测试、发布与回滚](handbook/testing.md)。

[命令与复测](../CONTRIBUTING.md) · [更新日志](../CHANGELOG.md)

## 后续优化队列

| 优先级 | 工作 | 可验证的完成条件 |
| --- | --- | --- |
| 高 | SDK 27 与 macOS 15 的发行验收 | 各系统跑图形及功能回归，并验证同一份通用包和各架构自检。 |
| 高 | 延续中断、权限和恢复的测试覆盖 | 用合成文件和专用卷跑多批次重名、外部移动、写入权限变化及重启恢复。 |
| 中 | 插件库大规模查询和索引重建 | 固定夹具记录 3,600 行与更大库的查询、首屏和内存，核对查询字段、顺序和选择身份与构建 30 结果一致。 |
| 中 | 持续导航和安装包识别 | 测 890 点窄窗、正常窗、减弱动态效果、混合归档目录。记录窗口边缘对齐、显示回调 P95 和长时间物理内存。 |
