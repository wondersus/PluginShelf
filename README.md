<p align="center">
  <img src="docs/media/app-icon.png" width="96" height="96" alt="">
</p>
<h1 align="center">PluginShelf</h1>
<p align="center">在 Mac 上找到音频插件，看清安装包，随时回退</p>
<p align="center">
  <a href="https://github.com/wondersus/PluginShelf/releases/latest"><strong>下载 macOS 版</strong></a>
  · <a href="CHANGELOG.md">更新日志</a>
  · <a href="README.en.md">English</a>
</p>
<p align="center">macOS 15.0 及更新版本 · Apple 芯片与 Intel · 简体中文界面</p>

![PluginShelf 插件库的深色界面，左侧为页面导航，中间为插件列表，右侧为文件详情](docs/media/plugin-library.png)

## 它做什么

音频插件的日常链路通常是：下载安装包 → 安装 → 记不清装了什么 → 临时想停用 → 最后想还原。
PluginShelf 把这条链路上的信息收进一个原生 Mac 窗口，并让每一步都留有退路。

| 你想知道的事 | 入口 | 得到的结果 |
| --- | --- | --- |
| 现在装了哪些插件 | **插件库** | AU、VST2、VST3、AAX、CLAP、RTAS 的厂商、版本与文件路径，可搜索和按列排序 |
| 下载目录里躺着什么 | **安装包** | 扫描下载目录或自选目录，列出候选安装包和判断依据，分为已确认、疑似、待判断、未发现 |
| 这次安装动了哪些文件 | **安装收据** | macOS Installer 记录的文件清单，可与安装前的基准逐项比对 |
| 先别让它加载 | **恢复区** | 把选中的插件移入恢复区并保留原路径，之后按原位置还原 |
| 安装包怎么收拾 | **待整理 / 已归档 / 整理记录** | 归档、移入废纸篓，或按批撤销一次整理 |

## 安装与上手

1. 打开 [最新发行](https://github.com/wondersus/PluginShelf/releases/latest) 的 **Assets**，下载通用 PKG 完成安装；或下载通用 ZIP，在 Finder 中解压后打开 `PluginShelf.app`。同页提供 SHA-256 校验文件 `SHA256SUMS.txt`。
2. 打开「插件库」，按名称、厂商或格式筛选已安装的插件，选中一项即可查看版本和文件路径。
3. 打开「安装包」，选择下载目录或自定目录，点击「一键识别插件安装包」。识别结果会列出插件格式与文件路径等判断依据。

## 常用操作

| 任务 | 入口 |
| --- | --- |
| **从列表里筛掉已确认的插件** | 在「安装包」点亮「排除音频插件」。它同时作用于待整理和已归档列表，再点一次即可恢复显示。 |
| **整理安装包** | 在「待整理」勾选要移动的文件，可归档或移到废纸篓。在「已归档」按项恢复，或在「整理记录」撤销一批归档。 |
| **暂时停用插件** | 在「插件库」预览后将选中的插件移入恢复区，随后可按原路径恢复。 |
| **核对安装带来的变化** | 在「安装收据」查看 macOS Installer 记录的文件。在「清单对比」保存试装前的基准，筛查新增、移除和变更。 |

## 键盘快捷键

| 快捷键 | 作用 |
| --- | --- |
| `⌘1`–`⌘5` | 按侧栏顺序切换「插件库」「安装收据」「安装包」「恢复区」「清单对比」 |
| `⌥⌘1`–`⌥⌘3` | 在安装包页切换「待整理」「已归档」「整理记录」 |
| `⌘F` / `⌘R` | 搜索 / 刷新当前页面 |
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

| 路径 | 内容 |
| --- | --- |
| [Sources](Sources/README.md) | SwiftUI/AppKit 窗口、插件库、安装包识别与归档 |
| [Tests](Tests/) | Swift Testing 用例、原生窗口和性能探针 |
| [scripts](scripts/) | 构建、包体验证、性能基准及发布脚本 |
| [docs](docs/README.md) | 项目结构、界面规范、运行数据和历史验收 |

在仓库根目录运行，App 和通用 ZIP 输出到 `dist/`。

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
scripts/build-app.sh
```

构建和回归需要支持 Swift Testing 的 Apple 工具链。 [工具链、原生窗口回归与打包](CONTRIBUTING.md) · [报告问题](https://github.com/wondersus/PluginShelf/issues/new/choose)

## 项目沿革

开发、问题追踪和新版本发布都在 `wondersus/PluginShelf`。本仓库从 lzc 的 PluginShelf 1.0.0 构建 30 延续开发，保留原作者和提交历史。集成的 InstallerShelf 组件随 App 保留其 MIT 许可和版权声明。 [上游与迁移记录](docs/project.md) · [InstallerShelf 许可](Resources/InstallerShelf-LICENSE.txt)
