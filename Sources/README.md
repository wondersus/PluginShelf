# PluginShelf 源码

| 模块 | 职责 | 入口 |
| --- | --- | --- |
| **PluginShelf** | 主窗口、主题、插件库、安装包界面与快捷键 | [PluginShelfApp.swift](PluginShelf/PluginShelfApp.swift) · [InstallerManagement](PluginShelf/InstallerManagement/) |
| **RackCore** | 已安装插件扫描、厂商归类、收据、停用与恢复 | [Library.swift](RackCore/Library.swift) · [Catalog.swift](RackCore/Catalog.swift) · [Vault.swift](RackCore/Vault.swift) |
| **InstallerShelfWorkflow** | 文件列表、筛选、勾选状态、识别进度和归档流程 | [ShelfModel.swift](InstallerShelfWorkflow/ShelfModel.swift) · [PluginRecognitionReport.swift](InstallerShelfWorkflow/PluginRecognitionReport.swift) |
| **InstallerShelfCore** | 安装包检查、文件身份、归档和恢复记录 | [AudioPluginInspector.swift](InstallerShelfCore/AudioPluginInspector.swift) · [ShelfStore.swift](InstallerShelfCore/ShelfStore.swift) |
| **CArchive** | 调用 macOS 提供的 libarchive 和 zlib | [module.modulemap](CArchive/module.modulemap) |

主窗口通过工作流模块读取识别状态，通过 RackCore 管理已安装插件。工作流模块调用 InstallerShelfCore 检查安装包和维护整理记录。 [SwiftPM 模块依赖](../Package.swift)

[安装包测试](../Tests/InstallerShelfTests/) · [插件库测试](../Tests/RackCoreTests/) · [界面测试](../Tests/PluginShelfTests/) · [开发与包体验证](../CONTRIBUTING.md)
