<p align="center">
  <img src="docs/media/app-icon.png" width="96" height="96" alt="">
</p>
<h1 align="center">PluginShelf</h1>
<p align="center">Find, disable, or remove audio plug-ins and organize installers on your Mac</p>
<p align="center">
  <a href="https://github.com/wondersus/PluginShelf/releases/latest"><strong>Download for macOS</strong></a>
  · <a href="docs/handbook/README.md"><strong>Handbook (中文)</strong></a>
  · <a href="CHANGELOG.md">Changelog</a>
  · <a href="README.md">简体中文</a>
</p>
<p align="center">macOS 15.0 or later · Apple silicon and Intel · Simplified Chinese interface</p>

**[2.0 prerelease · Build 61](https://github.com/wondersus/PluginShelf/releases/tag/v2.0.0-beta.61)** · Restores the Select All button and ⌘A in Installers. ISO images and other files needing review start unchecked. In mixed results, use **全选（含待确认）** to include those files explicitly. [Preview](website/assets/installers.webp) · [Build notes](docs/release-2.0.0.md) · The stable download remains 1.6.1.

![PluginShelf's dark plug-in library, with navigation at left, the plug-in table, and file details at right](docs/media/plugin-library.png)

## What it does

You might have both the AU and VST3 versions of a plug-in installed, plus the original installer in Downloads. PluginShelf lets you check the paths, disable just the format you no longer use, and organize the installer separately.

| What you need to know | Where to look | What you get |
| --- | --- | --- |
| Which plug-ins are installed | **Plug-in Library** (插件库) | Vendor, version, and file path for AU, VST2, VST3, AAX, CLAP, and RTAS plug-ins, with search and column sorting |
| What is sitting in your downloads | **Installers** (安装包) | A scan of Downloads or another folder, with the evidence behind each classification |
| What changed after an installation | **Install Receipts / Manifest Comparison** (安装收据 / 清单对比) | Review files tracked by macOS Installer and compare the current plug-in library with a saved baseline |
| How to disable or remove a plug-in | **Plug-in Library → 停用或删除…** | Keep a plug-in in Recovery or move it to the Trash after reviewing the selection |
| Installers you want to put away | **Inbox / Archive / History** (待整理 / 已归档 / 整理记录) | Archive installers, move them to the Trash, or undo an archive batch |

## Get started

1. Open the **Assets** section of the [latest release](https://github.com/wondersus/PluginShelf/releases/latest) and download the universal PKG, or extract the universal ZIP in Finder and open `PluginShelf.app`. The same page provides the SHA-256 checksum file `SHA256SUMS.txt`.
2. Open **Plug-in Library** (插件库) to find installed AU, VST2, VST3, AAX, CLAP, and RTAS plug-ins by name, vendor, or format. Select a plug-in to see its version and file path.
3. Open **Installers** (安装包), choose Downloads or another folder, and click **一键识别插件安装包**. The report lists the plug-in formats and file paths that inform each verdict.

**Try disabling a plug-in first.** Quit your audio host, select the plug-in in **插件库**, and choose **停用或删除…** at the bottom right or in the context menu. Check the format and path, then confirm the default **停用并保留**. Open your usual projects to see whether they still work. To bring the plug-in back, select its batch in **恢复区** and click **恢复原位**.

If you choose **移至废纸篓**, Finder takes over once a plug-in or installer reaches the Trash. PluginShelf can no longer restore it. Check older projects before emptying the Trash. [Walkthrough and troubleshooting in Chinese](docs/handbook/workflows.md)

## Common workflows

| Task | Where to do it |
| --- | --- |
| **Hide confirmed plug-in installers** | Turn on **排除音频插件** in **Installers**. It applies to both the inbox and the archive. Click it again to show these installers. |
| **Organize installers** | In **待整理**, select items to archive or move to the Trash. Restore individual items in **已归档** or undo an archive batch in **整理记录**. |
| **Remove a disabled plug-in** | Select it in **恢复区** and click **移至废纸篓…**. If the operation fails, review the message and inspect the staged file. |
| **Review what an installation changed** | Check **安装收据** for files tracked by macOS Installer. Use **清单对比** to save a baseline and review plug-ins added, removed, or changed since then. |

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘1`–`⌘5` | Switch between Plug-in Library, Install Receipts, Installers, Recovery, and Manifest Comparison |
| `⌥⌘1`–`⌥⌘3` | Switch between the Inbox, Archive, and History in the Installers page |
| `⌘F` / `⌘R` | Search / refresh the current page |
| `⌘A` | Check the current Inbox results. In mixed results, add only items ready to archive. When editing a search query, select the text. |
| `⇧⌘A` | Archive the checked installers in the current results |
| `⌘O` | Install a local plug-in |
| `⇧⌘E` | Export the plug-in manifest |
| `⌃⌘S` | Collapse or expand the sidebar |

The plug-in catalog, archive, and recovery records stay on your Mac and are never uploaded. [Guides and data locations in Chinese](docs/README.md)

<details>
<summary>See the installer recognition report</summary>

![The installer recognition report, with verdict tabs and paths to detected VST3 and CLAP files](docs/media/installer-recognition.png)

</details>

## Source and development

The [Chinese handbook](docs/handbook/README.md) explains recognition, file recovery, and the native interface. Use the [maintenance guide](docs/handbook/maintenance.md) and [machine-readable index](docs/handbook/index.json) to locate code and tests. Get the full repository with the handbook to include the companion materials.

| Path | Contents |
| --- | --- |
| [Sources](Sources/README.md) | SwiftUI and AppKit views, the plug-in library, installer inspection, and archive operations |
| [Tests](Tests/) | Swift Testing coverage, native window fixtures, and [performance experiments](docs/handbook/performance.md) |
| [scripts](scripts/) | Builds, package verification, benchmarks, and [release procedures](docs/handbook/testing.md) |
| [docs](docs/README.md) | Project structure, design specification, data locations, and build records |
| [website](website/README.md) | Static product site, app screenshots, and stable release links |

Run these commands from the repository root. The build writes the app and universal ZIP to `dist/`.

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
scripts/build-app.sh
```

Building and running regressions require an Apple toolchain with Swift Testing. [Toolchain setup, native window tests, and packaging](CONTRIBUTING.md) · [Report a problem](https://github.com/wondersus/PluginShelf/issues/new/choose)

## Project history

Development, issue tracking, and new releases are hosted at `wondersus/PluginShelf`. This repository continues from lzc's PluginShelf 1.0.0 build 30 and preserves its original authorship and commit history. The included InstallerShelf components retain their MIT license and original copyright notices. [Upstream and migration history](docs/project.md) · [InstallerShelf license](Resources/InstallerShelf-LICENSE.txt)
