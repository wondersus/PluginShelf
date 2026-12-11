<p align="center">
  <img src="docs/media/app-icon.png" width="96" height="96" alt="">
</p>
<h1 align="center">PluginShelf</h1>
<p align="center">Find audio plug-ins on your Mac, see what installers really contain, and undo your changes</p>
<p align="center">
  <a href="https://github.com/wondersus/PluginShelf/releases/latest"><strong>Download for macOS</strong></a>
  · <a href="CHANGELOG.md">Changelog</a>
  · <a href="README.md">简体中文</a>
</p>
<p align="center">macOS 15.0 or later · Apple silicon and Intel · Simplified Chinese interface</p>

![PluginShelf's dark plug-in library, with navigation at left, the plug-in table, and file details at right](docs/media/plugin-library.png)

## What it does

Working with audio plug-ins usually goes like this: download an installer, install it, forget what went in, want it out of the way for now, and finally want it back the way it was.
PluginShelf keeps that whole chain inside one native Mac window, and leaves a way back at every step.

| What you need to know | Where to look | What you get |
| --- | --- | --- |
| Which plug-ins are installed | **Plug-in Library** (插件库) | Vendor, version, and file path for AU, VST2, VST3, AAX, CLAP, and RTAS plug-ins, with search and column sorting |
| What is sitting in your downloads | **Installers** (安装包) | A scan of Downloads or any folder you pick, listing candidate installers with the evidence behind each verdict: confirmed, suspected, undecided, or none found |
| Which files an install touched | **Install Receipts** (安装收据) | The file list macOS Installer recorded, comparable against a baseline you saved before installing |
| A plug-in you want out of the way | **Recovery** (恢复区) | Selected plug-ins are moved into recovery with their original paths, ready to be restored later |
| Installers you want to put away | **Inbox / Archive / History** (待整理 / 已归档 / 整理记录) | Archive installers, move them to the Trash, or undo an archive batch |

## Get started

1. Open the **Assets** section of the [latest release](https://github.com/wondersus/PluginShelf/releases/latest) and download the universal PKG, or extract the universal ZIP in Finder and open `PluginShelf.app`. The same page provides the SHA-256 checksum file `SHA256SUMS.txt`.
2. Open **Plug-in Library** (插件库) to find installed AU, VST2, VST3, AAX, CLAP, and RTAS plug-ins by name, vendor, or format. Select a plug-in to see its version and file path.
3. Open **Installers** (安装包), choose Downloads or another folder, and click **一键识别插件安装包**. The report lists the plug-in formats and file paths that inform each verdict.

## Common workflows

| Task | Where to do it |
| --- | --- |
| **Hide confirmed plug-in installers** | Turn on **排除音频插件** in **Installers**. It applies to both the inbox and the archive. Click it again to show these installers. |
| **Organize installers** | In **待整理**, select items to archive or move to the Trash. Restore individual items in **已归档** or undo an archive batch in **整理记录**. |
| **Temporarily disable a plug-in** | In the library, preview the changes and move selected plug-ins to Recovery. You can restore them to their original locations later. |
| **Review what an installation changed** | Check **安装收据** for files tracked by macOS Installer. Use **清单对比** to save a baseline and review plug-ins added, removed, or changed since then. |

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘1`–`⌘5` | Move through the sidebar: Plug-in Library, Install Receipts, Installers, Recovery, and Manifest Comparison |
| `⌥⌘1`–`⌥⌘3` | Switch between the Inbox, Archive, and History in the Installers page |
| `⌘F` / `⌘R` | Search / refresh the current page |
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

Development, issue tracking, and new releases are hosted at `wondersus/PluginShelf`. This repository continues from lzc's PluginShelf 1.0.0 build 30 and preserves its original authorship and commit history. The included InstallerShelf components retain their MIT license and original copyright notices. [Upstream and migration history](docs/project.md) · [InstallerShelf license](Resources/InstallerShelf-LICENSE.txt)
