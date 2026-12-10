<p align="center">
  <img src="docs/media/app-icon.png" width="96" height="96" alt="">
</p>
<h1 align="center">PluginShelf</h1>
<p align="center">Find audio plug-ins, inspect installers, and organize files on your Mac</p>
<p align="center">
  <a href="https://github.com/wondersus/PluginShelf/releases/latest"><strong>Download for macOS</strong></a>
  · <a href="CHANGELOG.md">Changelog</a>
  · <a href="README.md">简体中文</a>
</p>
<p align="center">macOS 15.0 or later · Apple silicon and Intel · Simplified Chinese interface</p>

![PluginShelf's dark plug-in library, with navigation at left, the plug-in table, and file details at right](docs/media/plugin-library.png)

## Get started

1. Under **Assets** in the latest release, download the universal PKG, or extract the universal ZIP in Finder and open `PluginShelf.app`. The release page also lists signing and notarization status and includes a SHA-256 checksum file. [Downloads and checksums](https://github.com/wondersus/PluginShelf/releases/latest)
2. Open **Plug-in Library** (插件库) to find installed AU, VST2, VST3, AAX, CLAP, and RTAS plug-ins by name, vendor, or format. Select a plug-in to see its version and file path.
3. Open **Installers** (安装包), choose Downloads or another folder, and click **一键识别插件安装包**. The report groups installers by verdict and shows the file paths and formats that inform the result.

## Common workflows

| Task | Where to do it |
| --- | --- |
| **Hide confirmed plug-in installers** | Turn on **排除音频插件** in **Installers**. It applies to both the inbox and the archive. Click it again to show these installers. |
| **Organize installers** | In **待整理**, select items to archive or move to the Trash. Restore individual items in **已归档** or undo an archive batch in **整理记录**. |
| **Temporarily disable a plug-in** | In the library, preview the changes and move selected plug-ins to Recovery. You can restore them to their original locations later. |
| **Review what an installation changed** | Check **安装收据** for files tracked by macOS Installer. Use **清单对比** to save a baseline and review plug-ins added, removed, or changed since then. |

In **Installers**, use `⌘F` to search, `⌘R` to refresh, and `⇧⌘A` to archive the checked items in the current results. The catalog, archive, and recovery records stay on your Mac. [Guides and data locations in Chinese](docs/README.md)

<details>
<summary>See the installer recognition report</summary>

![The installer recognition report, with verdict tabs and paths to detected VST3 and CLAP files](docs/media/installer-recognition.png)

</details>

## Source and development

| Path | Contents |
| --- | --- |
| [Sources](Sources/README.md) | SwiftUI and AppKit views, the plug-in library, installer inspection, and archive operations |
| [Tests](Tests/) | Swift Testing coverage, native window fixtures, and performance probes |
| [scripts](scripts/) | Builds, package verification, benchmarks, and publishing |
| [docs](docs/README.md) | Project structure, design specification, data locations, and build records |

Run these commands from the repository root. The build writes the app and universal ZIP to `dist/`.

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
scripts/build-app.sh
```

Building and running regressions require an Apple toolchain with Swift Testing. [Toolchain setup, native window tests, and packaging](CONTRIBUTING.md) · [Report a problem](https://github.com/wondersus/PluginShelf/issues/new/choose)

## Project history

Development, issue tracking, and new releases are hosted at `wondersus/PluginShelf`. This repository continues from lzc’s PluginShelf 1.0.0 build 30 and preserves its original authorship and commit history. The included InstallerShelf components retain their MIT license and original copyright notices. [Upstream and migration history](docs/project.md) · [InstallerShelf license](Resources/InstallerShelf-LICENSE.txt)
