# PluginShelf

A native Mac app for managing audio plug-ins and their installers. Find what’s installed, see which files an installer added, and move plug-ins you want to set aside into Recovery. The catalog, archives, and operation history stay on your Mac.

[简体中文](README.md)

Requires **macOS 15.0 or later**. The universal build supports **Apple silicon and Intel Macs**. The app interface is in Simplified Chinese.

![PluginShelf in dark mode, with format filters, a plug-in table, and a details panel](docs/media/plugin-library.png)

## Fork and local installation

This independently maintained fork of lzc’s PluginShelf starts from 1.0.0 build 30. The current development build is 1.2.4 (43). [Project guide and upstream history](docs/project.md)

Download the universal ZIP or PKG, or build from source using the commands below. Extract the ZIP in Finder and open `PluginShelf.app`. The fork keeps its preferences, recovery records, and installer archive in its own locations. Both apps scan the system’s standard plug-in directories. [Release downloads](https://github.com/wondersus/PluginShelf/releases/latest) · [Data locations and coexistence](docs/project.md#运行数据)

## What you can do

| Page | Tools |
| --- | --- |
| **Plug-in Library** (插件库) | Search, filter, and sort AUv2, VST2, VST3, AAX, CLAP, and RTAS. Inspect versions, vendors, and paths, install a local plug-in bundle, or preview and disable selected files. |
| **Installer Receipts** (安装收据) | Inspect plug-ins, standalone apps, and related files listed in macOS Installer receipts. Choose files and preview what will be staged or uninstalled. |
| **Installers** (安装包) | Identify packages containing audio plug-ins in Downloads or a folder you choose. Review the evidence, archive selected files, and restore items individually or undo a batch. |
| **Recovery** (恢复区) | Review operation batches, original paths, and file status. Restore eligible plug-ins to their original locations. |
| **Snapshot Comparison** (清单对比) | Record a baseline before trying an installer, refresh afterward, and see what plug-ins were added, removed, or changed. Export the inventory as JSON. |

To troubleshoot a DAW’s plug-in scan, quit the host and then use **对宿主隐藏全部插件…** in the library to temporarily hide plug-ins from it. Rescan from the host after restoring them. [Supported locations and restore steps in Chinese](docs/0.5.0.md#构建-20-的需求与计划)

<details>
<summary>See installer recognition</summary>

![Installer recognition results showing confirmed audio plug-in installers, formats, and the evidence used](docs/media/installer-recognition.png)

</details>

## Build and maintenance

Run these commands from the repository root. The app and universal ZIP go to `dist/`. The build wrapper selects SDK 26 when the installed standalone Command Line Tools lack the SDK 27 SwiftUI macro plugin. To build against SDK 27, select full Xcode. [Build details](CONTRIBUTING.md)

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
./scripts/build-app.sh
```

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Upstream 1.0.0 verification](docs/1.0.0-release.md)

The archived technical guide documents scan locations, receipt ownership checks, permissions, interface specifications, and local test procedures. [0.5.0 user and maintenance guide in Chinese](docs/0.5.0.md) · [Installer integration in Chinese](docs/installer-management.md) · [Archived technical guide in Chinese](https://github.com/simonli41/PluginShelf/blob/209b19597306efd97280c5adbb8f96eb46f02712/README.md) · [Past releases](https://github.com/simonli41/PluginShelf/releases)

The installer management integration incorporates components from InstallerShelf. Those components retain their MIT license and original copyright notice in the distributed app. [InstallerShelf project](https://github.com/simonli41/InstallerShelf) · [InstallerShelf license](Resources/InstallerShelf-LICENSE.txt)
