# PluginShelf 源码

[开发手册](../docs/handbook/README.md) · [维护任务导航](../docs/handbook/maintenance.md) · [文件与符号索引 JSON](../docs/handbook/index.json)

| 模块 | 职责 | 入口 |
| --- | --- | --- |
| **PluginShelf** | 主窗口、主题、插件库、安装包界面与快捷键 | [PluginShelfApp.swift](PluginShelf/PluginShelfApp.swift) · [InstallerManagement](PluginShelf/InstallerManagement/) |
| **RackCore** | 已安装插件扫描、厂商归类、收据、停用与恢复 | [Library.swift](RackCore/Library.swift) · [Catalog.swift](RackCore/Catalog.swift) · [Vault.swift](RackCore/Vault.swift) |
| **InstallerShelfWorkflow** | 文件列表、筛选、勾选状态、识别进度和归档流程 | [ShelfModel.swift](InstallerShelfWorkflow/ShelfModel.swift) · [PluginRecognitionReport.swift](InstallerShelfWorkflow/PluginRecognitionReport.swift) |
| **InstallerShelfCore** | 安装包检查、文件身份、归档和恢复记录 | [AudioPluginInspector.swift](InstallerShelfCore/AudioPluginInspector.swift) · [ShelfStore.swift](InstallerShelfCore/ShelfStore.swift) |
| **CArchive** | 调用 macOS 提供的 libarchive 和 zlib | [module.modulemap](CArchive/module.modulemap) |

主窗口通过工作流模块读取识别状态，通过 RackCore 管理已安装插件。工作流模块调用 InstallerShelfCore 检查安装包和维护整理记录。 [SwiftPM 模块依赖](../Package.swift)

## 按行为追踪

- **插件库**。从[发现、分类与收据](../docs/handbook/catalog.md)看一行数据的来源，再看[文件事务与恢复](../docs/handbook/vault.md)。要追踪「停用或删除…」，从 [LibraryView](PluginShelf/LibraryView.swift) 的入口到 [ShelfSheets](PluginShelf/ShelfSheets.swift) 的选择，再读 [Model](PluginShelf/Model.swift) 与 [Vault](RackCore/Vault.swift) 如何处理批次。
- **安装包**。按[识别与归档](../docs/handbook/installers.md)追踪证据、勾选和整理记录。下载的安装器和已经装好的插件各用各的恢复记录。
- **窗口与资源开销**。从[架构与状态](../docs/handbook/architecture.md)和[原生界面工程](../docs/handbook/interface.md)查找状态归属，用[性能实验](../docs/handbook/performance.md)和[测试与发行](../docs/handbook/testing.md)复核改动。

[安装包测试](../Tests/InstallerShelfTests/) · [插件库测试](../Tests/RackCoreTests/) · [界面测试](../Tests/PluginShelfTests/) · [开发与包体验证](../CONTRIBUTING.md)
