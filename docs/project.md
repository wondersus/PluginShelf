# PluginShelf 项目指南

此仓库独立维护从 lzc 迁移来的 PluginShelf。开发起点为 1.0.0 构建 30，提交 `024f5ce89be8f1f543aaca5a19d50bdbfff84177`。当前开发分支是 `codex/pluginshelf-development`。保留上游提交作者、`v1.0.0` 和历史标签。独立版从 1.0.1（构建 31）开始。 [上游仓库](https://github.com/simonli41/PluginShelf) · [构建 30 验收](build-30-sidebar-and-memory.md) · [构建 31 验收](build-31-independent.md) · [构建 32 验收](build-32-motion.md) · [构建 33 验收](build-33-toolbar.md) · [构建 34 验收](build-34-identity.md) · [构建 35 验收](build-35-shortcuts-and-trash.md) · [构建 36 验收](build-36-installer-shortcuts.md) · [构建 39 设计与验收](build-39-material.md)

## 迁移与回滚

- 本机开发位置是 `~/Desktop/Coding/PluginShelf`。上游工作目录连同 `.git`、未提交改动和未跟踪文件备份于 `~/Library/Application Support/PluginShelf Project Backups/Upstream`。
- 迁移 ZIP 的 562 个清单文件均通过 SHA-256 校验。主仓库由完整 bundle 恢复，已跑 `git fsck --full`。`refs/migration/builds/28` 至 `/30` 保存开发基线。旧草稿可从 `refs/migration/stash/001` 查阅。
- `upstream` 记录迁移包中的原 GitHub 地址，推送地址为 `file:///dev/null`。`origin` 指向独立维护的 `wondersus/PluginShelf`。本项目使用仓库级 PluginShelf Git 身份，本地验收标签为 `pluginshelf-build-<编号>`，公开发行标签采用 `v<版本号>`。 [独立仓库](https://github.com/wondersus/PluginShelf)
- 迁移 ZIP 的 `Archives` 保留历史安装包、性能样本和验收记录。`References` 保留独立 InstallerShelf 和早期识别集成实现，当前 SwiftPM 构建直接使用 `Sources/` 中的代码。
- 需要回滚候选源码时，从 `refs/migration/builds/30` 开独立检出。对已暂存、归档的真实文件，使用拥有相应日志的应用版本恢复。

## 运行数据

| 用途 | 独立版位置 |
| --- | --- |
| App 和安装器 | `/Applications/PluginShelf/PluginShelf.app`，包标识 `org.pluginshelf.independent.desktop`，PKG 组件 `org.pluginshelf.independent.desktop.installer` |
| 偏好设置 | `org.pluginshelf.independent.desktop`，包括主题、保护规则、分类覆盖、收藏、筛选预设 |
| 插件恢复与清单 | `~/Library/Application Support/PluginShelf Independent/` |
| 安装包日志和管理目录记录 | 同一应用数据目录下的 `Installers/` |
| 实际归档文件 | 下载或自选目录下的 `.安装包归档（PluginShelf）/`，上游版扫描会跳过这个隐藏目录 |

两个版本的设置、操作记录和归档各自保存。用当时执行停用或归档的版本恢复文件，恢复后两个版本都可以重新发现它们。两个 App 扫描相同的实际插件、收据和下载文件。

更新到构建 34 时，本机已有的独立版设置迁入新的偏好域。数据和归档目录在同一宗卷上改名即可保留文件身份。再次选择曾经管理的文件夹时，应用可通过整理记录识别唯一匹配的旧归档并恢复其中的项目。

## 结构与维护入口

| 层 | 入口及职责 |
| --- | --- |
| App 与原生窗口 | `PluginShelfApp.swift` 是 SwiftUI 入口，`--check` 走只读扫描。侧栏控制 `ShelfPageViewport` 中的 AppKit 宿主、页面缓存和滚动恢复。主题、排版、表格选中和动效由 `ShelfAppearance`、`ShelfDesign`、`ShelfTypography`、`ShelfNativeTable` 和 `ShelfMotion` 管理。应用内下拉菜单的定位、输入和动效在 `ShelfDropdown.swift`。 |
| 插件库和业务界面 | `Model` 发起扫描、加载收据、维护清单与恢复区。`CatalogModel` 提供筛选、排序、产品族与选区。操作面板包含安装、整理预览、停用、还原和宿主隐藏。 |
| RackCore | `Library` 发现插件，`Catalog` 与厂商表解释元数据。 `Receipts` 查询系统收据，`ReceiptRemoval` 处理卸载流程。 `Organizer`、`Vault` 和批量授权模块核对路径、移动文件及记录恢复意图。`HostVisibility` 和 `HostAudioExtensions` 核对宿主可见性。 |
| InstallerShelfCore | `Disk` 管理目录描述符，`InstallerScanner` 发现安装包，`ShelfStore` 持久化归档和恢复。`ArchiveInstaller`、`ZipInstaller`、`NativeArchiveInstaller` 和 `PackageArchiveMetadata` 读取有界的 ZIP、ZIP64、libarchive、PKG/XAR 等元数据。`AudioPluginInspector` 按载荷、应用类型与名称线索判定。`CArchive` 连接 Apple SDK 的 libarchive 和 zlib。 |
| InstallerShelfWorkflow | `ShelfModel` 管理下载、归档、历史、勾选、筛选与扫描代次。`PluginRecognitionReport` 发布识别进度和证据，App 的 `InstallerManagement/` 展示结果。 |
| 测试与发行 | 三套 Swift Testing 覆盖 RackCore、InstallerShelf 和 App，`Tests/Support/` 提供原生探针。脚本验证 App、ZIP、PKG、架构与最低系统。CI 在 macOS 15 和 27 跑兼容检查。 |

SwiftPM 使用本地目标和系统库。版本由 `Resources/Info.plist` 管理。InstallerShelf 的 MIT 版权声明随 App 打包。迁移源码未包含 PluginShelf 主项目的独立许可文件，公开再分发前应核对从 lzc 获得的授权范围。 [InstallerShelf 许可](../Resources/InstallerShelf-LICENSE.txt)

## 开发、验收和发布

1. 从当前开发分支起任务，说明用户入口和可观察验收。业务逻辑、原生交互、打包变动按实际影响跑回归。涉及文件移动时用合成夹具验证重名、身份变化、取消和恢复。
2. 性能修改在同环境比较前后提交。用结果校验值确认工作量一致，记录中位数、P95、测试规模、SDK 和原生窗口条件。记录在本次版本验收文档，原始日志放 `dist/verification`。
3. 发布从独立远端的 `main` 手动触发。输入与 Info.plist 一致的版本，流水线构建并验证通用 App、ZIP 和 PKG，上传带提交 SHA 的草稿，重新下载核对摘要。正式发布前复核适用系统、签名和公证状态。上游 1.0.0 的发布记录用于追溯。

[命令与复测](../CONTRIBUTING.md) · [更新日志](../CHANGELOG.md)

## 后续优化队列

| 优先级 | 工作 | 可验证的完成条件 |
| --- | --- | --- |
| 高 | SDK 27 与 macOS 15 的发行验收 | 各系统跑图形及功能回归，并验证同一份通用包和各架构自检。 |
| 高 | 延续中断、权限和恢复的测试覆盖 | 用合成文件和专用卷跑多批次重名、外部移动、写入权限变化及重启恢复。 |
| 中 | 插件库大规模查询和索引重建 | 固定夹具记录 3,600 行与更大库的查询、首屏、内存；查询字段、顺序和选择身份与构建 30 结果一致。 |
| 中 | 持续导航和安装包识别 | 测 890 点窄窗、正常窗、减弱动态效果、混合归档目录。记录窗口边缘对齐、显示回调 P95 和长时间物理内存。 |
