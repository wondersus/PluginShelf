<p align="center">
  <img src="docs/media/app-icon.png" width="96" height="96" alt="">
</p>
<h1 align="center">PluginShelf</h1>
<p align="center">在 Mac 上管理音频插件，整理安装包</p>
<p align="center">
  <a href="https://github.com/wondersus/PluginShelf/releases/latest"><strong>下载 macOS 版</strong></a>
  · <a href="docs/handbook/README.md"><strong>使用与开发手册</strong></a>
  · <a href="CHANGELOG.md">更新日志</a>
  · <a href="README.en.md">English</a>
</p>
<p align="center">macOS 15.0 及更新版本 · Apple 芯片与 Intel · 简体中文界面</p>

**[2.0 预发行版 · 构建 61](https://github.com/wondersus/PluginShelf/releases/tag/v2.0.0-beta.61)**　修复「安装包」全选按钮消失、⌘A 无响应的问题。ISO 等需要确认的文件仍默认不勾选。混合列表可用底栏的「全选（含待确认）」一起选中。[构建记录](docs/release-2.0.0.md) · [界面预览](website/assets/installers.webp) · 稳定版仍为 1.6.1。

![PluginShelf 插件库的深色界面，左侧为页面导航，中间为插件列表，右侧为文件详情](docs/media/plugin-library.png)

## 它做什么

同一个插件可能同时装了 AU 和 VST3 两种格式，下载目录里还留着安装包。用 PluginShelf 可以先核对格式和路径，只停用其中一份，再单独整理安装包。

| 你想知道的事 | 入口 | 得到的结果 |
| --- | --- | --- |
| 现在装了哪些插件 | **插件库** | AU、VST2、VST3、AAX、CLAP、RTAS 的厂商、版本与文件路径，可搜索和按列排序 |
| 下载目录里躺着什么 | **安装包** | 扫描下载目录或自选目录，列出候选安装包和判断依据，分为已确认、疑似、待判断、未发现 |
| 这次安装有哪些变化 | **安装收据 / 清单对比** | 在收据中查 macOS Installer 记录的文件，另用基准清单比对插件库变化 |
| 想先停用或删除插件 | **插件库 → 停用或删除…** | 可移入恢复区保留，或核对后移至废纸篓 |
| 安装包怎么收拾 | **待整理 / 已归档 / 整理记录** | 归档后可按项恢复或按批撤销归档，也可直接移至废纸篓 |

## 安装与上手

1. 打开 [最新发行](https://github.com/wondersus/PluginShelf/releases/latest) 的 **Assets**，下载通用 PKG 安装，或用 Finder 解压通用 ZIP 后打开 `PluginShelf.app`。任选一种即可。同页提供校验文件 `SHA256SUMS.txt`。
2. 打开「插件库」，按名称、厂商或格式筛选已安装的插件，选中一项即可查看版本和文件路径。
3. 打开「安装包」，选择下载目录或自定目录，点击「一键识别插件安装包」。识别结果会列出插件格式与文件路径等判断依据。

**第一次清理插件，建议先停用。** 退出音频宿主，在「插件库」选中插件，点右下角或右键菜单的「停用或删除…」。核对格式和路径后，保留默认的「停用并保留」。打开常用工程确认没有影响。需要时可在「恢复区」选择对应批次，点「恢复原位」。

若选择「移至废纸篓」，成功移走的插件或安装包由 Finder 管理，无法再从 PluginShelf 还原。清空废纸篓前请核对旧工程。[操作步骤和故障排查](docs/handbook/workflows.md)

## 常用操作

| 任务 | 入口 |
| --- | --- |
| **从列表里筛掉已确认的插件** | 在「安装包」点亮「排除音频插件」。它同时作用于待整理和已归档列表，再点一次即可恢复显示。 |
| **整理安装包** | 在「待整理」勾选要移动的文件，可归档或移到废纸篓。在「已归档」按项恢复，或在「整理记录」撤销一批归档。 |
| **删除已停用的插件** | 在「恢复区」选中已停用项，点「移至废纸篓…」。如有失败，查看该项的提示和暂存文件。 |
| **核对安装带来的变化** | 在「安装收据」查看 macOS Installer 记录的文件。在「清单对比」保存试装前的基准，筛查新增、移除和变更。 |

## 键盘快捷键

| 快捷键 | 作用 |
| --- | --- |
| `⌘1`–`⌘5` | 按侧栏顺序切换「插件库」「安装收据」「安装包」「恢复区」「清单对比」 |
| `⌥⌘1`–`⌥⌘3` | 在安装包页切换「待整理」「已归档」「整理记录」 |
| `⌘F` / `⌘R` | 搜索 / 刷新当前页面 |
| `⌘A` | 全选待整理列表中的当前结果。可归档和待确认项混合显示时，只补选可归档项。编辑搜索文字时全选文字 |
| `⇧⌘A` | 归档当前显示且已勾选的安装包 |
| `⌘O` | 安装本地插件 |
| `⇧⌘E` | 导出插件清单 |
| `⌃⌘S` | 收起或展开侧栏 |

插件清单、归档和恢复记录保存在本机，不上传。 [使用文档与数据位置](docs/README.md)

<details>
<summary>查看安装包识别界面</summary>

![安装包识别结果按确认程度分组，列出命中的 VST3 和 CLAP 文件](docs/media/installer-recognition.png)

</details>

## 源码与开发

从 [开发手册](docs/handbook/README.md) 了解识别算法、文件恢复和界面实现。接手具体任务可按 [维护路线](docs/handbook/maintenance.md) 和 [机器可读索引](docs/handbook/index.json) 定位源码与测试。请使用包含手册的完整仓库获取配套资料。

| 路径 | 内容 |
| --- | --- |
| [Sources](Sources/README.md) | SwiftUI/AppKit 窗口、插件库、安装包识别与归档 |
| [Tests](Tests/) | Swift Testing 用例、原生窗口和[性能实验](docs/handbook/performance.md) |
| [scripts](scripts/) | 构建、包体验证、性能基准及[测试与发行流程](docs/handbook/testing.md) |
| [docs](docs/README.md) | 项目结构、界面规范、运行数据和历史验收 |
| [website](website/README.md) | 独立构建的静态官网、产品截图与正式版下载信息 |

在仓库根目录运行，App 和通用 ZIP 输出到 `dist/`。

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
scripts/build-app.sh
```

构建和回归需要支持 Swift Testing 的 Apple 工具链。 [工具链、原生窗口回归与打包](CONTRIBUTING.md) · [报告问题](https://github.com/wondersus/PluginShelf/issues/new/choose)

## 项目沿革

开发、问题追踪和新版本发布都在 `wondersus/PluginShelf`。本仓库从 lzc 的 PluginShelf 1.0.0 构建 30 延续开发，保留原作者和提交历史。集成的 InstallerShelf 组件随 App 保留其 MIT 许可和版权声明。 [上游与迁移记录](docs/project.md) · [InstallerShelf 许可](Resources/InstallerShelf-LICENSE.txt)
