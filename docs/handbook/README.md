# PluginShelf 开发手册

本手册以 **1.6.1，构建 50** 为基线。原生界面章节和源码索引已随 [2.0.0 开发版](../release-2.0.0.md) 更新。[发布时的源码](https://github.com/wondersus/PluginShelf/tree/df960dbad45df67ad41838b3475a27024ad25925) 固定了应用与测试。手册、补充探针、示例数据和机器可读索引在后续资料提交中一起维护。下载开发资料请取含本手册的完整仓库。只下载发行页上的 App、PKG 或版本标签的源代码，会缺少部分配套材料。

**第一次接手时，先确定对象。** 用户说“删掉这个插件”可能在说已安装的插件、安装用的压缩包、收据、宿主中的可用性，或仅仅不想在筛选结果里看见它。它们有不同的身份、操作入口、日志和撤销办法。最容易造成损失的错误，是把一个系统里的“看不见”当成另一个系统里的“已删除”。

## 阅读路线

| 如果你想…… | 从这里开始 | 读完应能回答 |
| --- | --- | --- |
| 第一次装、停用、恢复或排查问题 | [01 · 操作流程与数据位置](workflows.md) | 文件现在在哪，如何知道能否还原 |
| 理解启动、数据所有者和异步任务 | [02 · 架构与状态](architecture.md) | 哪个结果可以发布，何时必须丢弃 |
| 改厂商、类型、格式、检索、收据或清单 | [03 · 插件库算法](catalog.md) | 每个字段的证据来自哪里，何时重建索引 |
| 改移动、删除、授权、整理或宿主隐藏 | [04 · 文件事务与恢复](vault.md) | 哪些条件能移动，崩溃后如何核对 |
| 改安装包识别或归档 | [05 · 安装包算法](installers.md) | 哪些证据足够确定，哪些情况必须保留疑问 |
| 改主题、菜单、键盘、动画、侧栏或表格 | [06 · 原生界面工程](interface.md) | 如何让点击、键盘、合成动画和选择状态一致 |
| 复现速度、内存与体积优化 | [07 · 性能实验室](performance.md) | 样本是否一致，中位数与长尾分别说明什么 |
| 接手测试、打包、升级与回退 | [08 · 测试与发行](testing.md) | 为什么本地通过仍可能在其他机器失败 |
| 理解旧方案为何被换掉 | [09 · 版本演进](history.md) | 旧文档对应什么版本，哪些约束仍成立 |
| 交给另一个人或 AI 开发 | [10 · 维护任务与检索路线](maintenance.md) | 如何缩小阅读范围，选正确的测试并复核结果 |

## 一页看清五个入口

| 用户看到的对象 | 主键或定位依据 | 核心入口 | 可逆性 |
| --- | --- | --- | --- |
| 插件库的一行 | 当前标准目录中的具体路径 | [Library](../../Sources/RackCore/Library.swift)、[CatalogModel](../../Sources/PluginShelf/CatalogModel.swift) | 过滤和分类不移动文件。停用进入恢复区 |
| 一张安装收据 | Installer 包标识以及记录的路径 | [Receipts](../../Sources/RackCore/Receipts.swift)、[ReceiptRemoval](../../Sources/RackCore/ReceiptRemoval.swift) | 核对清单与移除系统收据是两个动作。移除收据不能据此撤销 |
| 一个候选安装包 | 当前管理目录、文件位置与扫描身份 | [ShelfModel](../../Sources/InstallerShelfWorkflow/ShelfModel.swift)、[ShelfStore](../../Sources/InstallerShelfCore/ShelfStore.swift) | 归档有独立的恢复记录，废纸篓由系统管理 |
| 一次插件移动 | 批次 UUID、条目 UUID、原路径与文件身份 | [Vault](../../Sources/RackCore/Vault.swift) | 已停用项能尝试恢复原位，目标冲突时保留两份 |
| 一份基准清单 | 记录时的元数据和路径 | [Model](../../Sources/PluginShelf/Model.swift)、[Library](../../Sources/RackCore/Library.swift) | 用于比较，里面没有插件二进制或用户工程 |

## 从源码开始的最短路线

在装有 Apple 开发工具的 Mac 上，进入含 [Package.swift](../../Package.swift) 的目录。先看 [贡献指南](../../CONTRIBUTING.md) 确定 SDK。以下三条命令依次确认实际 SDK、验证恢复区的三个关键场景、生成发布配置的可执行程序。

```sh
scripts/swift-project.sh sdk-version
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel \
  --filter 'reversibleBatchAndReinstallCollision|deniedPluginTrash|trashCancellationStops'
scripts/swift-project.sh build -c release -Xswiftc -Osize --product PluginShelf
```

这组测试在临时目录放置合成插件，模拟系统拒绝移动，并验证重装同名文件后两份数据均得以保留。测试通过只说明这条路径满足断言。需要桌面会话、管理员、独立卷、宿主或真实废纸篓的测试另有条件。不要为了跑测试移动工作用插件。

## 资源清单

- [项目文件索引](index.json) 包含运行时代码、测试、探针、资源、脚本、工作流和文档的相对路径，以及从 Swift 文本提取的类型和测试定位信息。它适合按任务取上下文。
- [原生测试探针](../../Tests/Support/) 提供侧栏、切页、持续运行、分段动画与三万项合成库实验。[性能样本](data/) 可离线计算并复核量级。
- [主题和历史验收](../README.md) 解释早期决策。[问题模板](../../.github/ISSUE_TEMPLATE/) 用来收集可以复现的现象。涉及用户设备时只提交脱敏样本。
- [模块地图](../../Sources/README.md)、[版本记录](../../CHANGELOG.md)、[项目指南](../project.md) 分别回答代码在哪里、何时改变和数据放在哪里。

手册给出可验证的设计依据、实现步骤和已知限制。旧测试数据只描述采样时的环境。任何“更快”“更省”都应同时交代比较对象、工作量和结果是否相同。遇到手册与运行代码不一致，以目标版本的实现和可复现实验为准，并更新对应章节。

## 公开范围

仓库保留上游历史和作者信息。InstallerShelf 组件的 [MIT 许可文本](../../Resources/InstallerShelf-LICENSE.txt) 随程序交付。该声明的适用范围见原文件。主项目没有在这次整理中新增或变更许可。仓库不包含真实插件、第三方安装器、商业字体、签名凭据、私人恢复区或运行者电脑上的完整日志。复现实验使用合成样本和系统自带工具。
