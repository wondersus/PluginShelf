<p align="center">
  <img src="docs/media/app-icon.png" width="96" height="96" alt="">
</p>
<h1 align="center">PluginShelf</h1>
<p align="center">在 Mac 上查找音频插件、检查安装包、整理文件</p>
<p align="center">
  <a href="https://github.com/wondersus/PluginShelf/releases/latest"><strong>下载 macOS 版</strong></a>
  · <a href="CHANGELOG.md">更新日志</a>
  · <a href="README.en.md">English</a>
</p>
<p align="center">macOS 15.0 及更新版本 · Apple 芯片与 Intel · 简体中文界面</p>

![PluginShelf 插件库的深色界面，左侧为页面导航，中间为插件列表，右侧为文件详情](docs/media/plugin-library.png)

## 安装与上手

1. 在最新发行的 **Assets** 中下载通用 PKG，或下载通用 ZIP，在 Finder 解压后打开 `PluginShelf.app`。发行页同时提供签名、公证状态和 SHA-256 校验文件。 [下载与校验](https://github.com/wondersus/PluginShelf/releases/latest)
2. 打开「插件库」，按名称、厂商或格式筛选已安装的 AU、VST2、VST3、AAX、CLAP 和 RTAS，选中一项即可查看版本和文件路径。
3. 打开「安装包」，选择下载或自定目录，点击「一键识别插件安装包」。识别结果列出插件格式、文件路径等判断依据，并区分已确认、疑似、待判断、未发现。

## 常用操作

| 任务 | 入口 |
| --- | --- |
| **从安装包列表筛掉已确认的插件** | 在「安装包」点亮「排除音频插件」。它同时适用于待整理和已归档列表。再点一次即可恢复显示。 |
| **整理安装包** | 在「待整理」勾选要移动的文件，可归档或移到废纸篓。在「已归档」按项恢复，或在「整理记录」撤销一批归档。 |
| **暂时停用插件** | 在「插件库」预览后将选中的插件移入恢复区，随后可按原路径恢复。 |
| **核对安装带来的变化** | 在「安装收据」查看 macOS Installer 记录的文件。在「清单对比」保存试装前的基准，筛查新增、移除和变更。 |

在安装包页面可用 `⌘F` 搜索、`⌘R` 刷新、`⇧⌘A` 归档当前显示且已勾选的项目。插件清单、归档和恢复记录保存在本机。 [使用文档与数据位置](docs/README.md)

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
