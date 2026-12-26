# PluginShelf 文档

[使用与开发手册](handbook/README.md) · [维护任务导航](handbook/maintenance.md) · [项目文件与符号索引 JSON](handbook/index.json)

第一次清理插件，先看[操作流程与数据位置](handbook/workflows.md)。在「插件库」点「停用或删除…」，默认会保留文件以便从「恢复区」还原。已移至废纸篓的文件由 Finder 管理。

## 使用与维护

| 文档 | 内容 |
| --- | --- |
| [项目指南](project.md) | 仓库、运行数据、与上游版本共存、发布及回滚 |
| [源码导航](../Sources/README.md) | 按功能查找 SwiftPM 模块、入口和测试 |
| [贡献指南](../CONTRIBUTING.md) · [测试与发行](handbook/testing.md) | 合成样本、原生窗口回归、CI 排障及通用包校验 |
| [原生界面工程](handbook/interface.md) · [性能实验](handbook/performance.md) | 主题、布局、交互、动画与资源开销的复现方法 |
| [2.0.0 开发验收](release-2.0.0.md) | 构建 51 的原生窗口、低版本回退与验证范围 |
| [1.6.1 发行说明](release-1.6.1.md) | 旧批次移入废纸篓失败时的处理方法、已验证范围和已知限制 |

## 历史资料

[版本演进](handbook/history.md) 串联历次设计和验证。以下资料保留当时的按钮名称、目录、实验条件和结果。复现某一版时请匹配相应提交，使用当前版时请查手册和对应发行说明。

- [安装包初次集成](installer-management.md) · [界面设计记录](material-design.md) · [早期界面性能测试](visual-performance.md) · [构建 42 侧栏验证](build-42-sidebar-navigation.md)
- [上游 1.0.0 验收](1.0.0-release.md) · [更新日志](../CHANGELOG.md) · [全部发行版本和下载](https://github.com/wondersus/PluginShelf/releases)
