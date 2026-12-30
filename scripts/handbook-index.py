#!/usr/bin/env python3
"""生成手册索引。只读项目清单和 Swift 声明，不依赖 Git 或编译产物。"""

import argparse
import json
from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parent.parent
HANDBOOK = "docs/handbook"
INDEX = HANDBOOK + "/index.json"
ROOT_FILES = ".gitignore AGENTS.md CHANGELOG.md CONTRIBUTING.md Package.swift README.md README.en.md"
# 只列举这些目录的直接子文件。新增模块时在这里登记，避免收录本机备份和缓存。
FOLDERS = (
    ("source", ".swift .h .modulemap", "Sources/CArchive Sources/RackCore Sources/PluginShelf "
     "Sources/PluginShelf/InstallerManagement Sources/InstallerShelfCore Sources/InstallerShelfWorkflow"),
    ("test", ".swift", "Tests/PluginShelfTests Tests/RackCoreTests Tests/InstallerShelfTests"),
    ("probe", ".swift", "Tests/Support"),
    ("script", ".py .sh .swift", "scripts"),
    ("resource", ".plist .entitlements .txt .icns", "Resources"),
    ("workflow", ".yml .yaml", ".github/workflows"),
    ("template", ".yml .yaml .md", ".github/ISSUE_TEMPLATE"),
    ("doc", ".md .png", "Sources docs docs/media docs/handbook"),
    ("data", ".csv .json", "docs/handbook/data"),
)

# 章节文件名、常用问题、入口文件、建议阅读的测试。生成时将文件名解析成仓库相对路径。
ROUTES = (
    ("workflows", "第一次使用，怎样停用插件、检查旧工程再恢复原位", "LibraryView.swift Model.swift Vault.swift", "WorkflowTests.swift"),
    ("architecture", "应用从哪里启动，谁持有页面状态和异步结果", "PluginShelfApp.swift Model.swift ShelfModel.swift", "NavigationDataTests.swift BackgroundUpdateTests.swift"),
    ("catalog", "扫描漏掉插件，厂商或类型识别有误", "Library.swift Catalog.swift VendorCatalog.swift VendorAliases.swift", "CatalogEvidenceTests.swift ShelfTests.swift"),
    ("catalog", "搜索、排序、收藏或清单对比的结果不对", "CatalogModel.swift Library.swift Catalog.swift", "SortTests.swift LibraryPerformanceTests.swift CatalogPropertyTests.swift CatalogSelectionReuseTests.swift ShelfTests.swift"),
    ("catalog", "安装收据与共用偏好文件如何核对", "Receipts.swift ReceiptRemoval.swift", "ReceiptListingTests.swift HostPreviewPropertyTests.swift SelectionBoundaryTests.swift ShelfTests.swift"),
    ("vault", "已停用插件移至废纸篓被拒绝，或恢复时原位有同名文件", "Vault.swift Preview.swift Model.swift", "ShelfTests.swift WorkflowTests.swift"),
    ("vault", "批量授权移动取消或中断后如何恢复", "BatchMoveAuthorization.swift BatchMoveWorker.swift Vault.swift", "BatchAuthorizationTests.swift"),
    ("vault", "目录整理时为什么保留配套文件", "Organizer.swift Catalog.swift", "ShelfTests.swift"),
    ("vault", "音频宿主仍能发现插件，如何排查 AU 和 AUv3", "HostVisibility.swift HostAudioExtensions.swift", "HostVisibilityTests.swift HostVisibilityNavigationTests.swift"),
    ("installers", "安装包识别误判、排除筛选或重复识别缓存", "AudioPluginInspector.swift AudioPluginInspection.swift ShelfModel.swift", "AudioPluginTests.swift RecognitionCacheTests.swift"),
    ("installers", "检查嵌套压缩包、ZIP64 和 PKG 载荷", "ZipInstaller.swift PackageArchiveMetadata.swift NativeArchiveInstaller.swift", "InstallerArchiveRecognitionTests.swift ZipInstallerTests.swift"),
    ("installers", "更换管理目录，归档、撤销或删除安装包", "ManagedInstallerFolder.swift ShelfStore.swift ShelfModel.swift", "ManagedFolderTests.swift ShelfStoreTests.swift InstallerPropertyTests.swift"),
    ("installers", "安装包全选、待确认范围与搜索框焦点", "ShelfModel.swift InstallerFilesView.swift ShelfNativeTable.swift", "VisibleCheckTests.swift InstallerSelectAllTests.swift InstallerKeyboardTests.swift"),
    ("interface", "侧栏点击、开合、焦点和切页卡顿", "ShelfSidebarNavigation.swift ShelfSidebarToggle.swift ShelfPageViewport.swift", "SidebarSelectionTests.swift MotionTests.swift NavigationDataTests.swift"),
    ("interface", "明暗主题、玻璃按钮与操作栏、下拉菜单和分段悬停动画", "ShelfDesign.swift ShelfGlass.swift ShelfActionBar.swift ShelfDropdown.swift ShelfChoiceTrack.swift ShelfMotion.swift", "AppearanceIntegrationTests.swift DropdownMotionTests.swift ControlPropertyTests.swift LegacyLensTests.swift MotionTests.swift"),
    ("interface", "表格选中高亮、行分割线和快捷键冲突", "ShelfNativeTable.swift ShelfRowSelection.swift PluginShelfApp.swift", "FileRowRenderingTests.swift KeyboardTests.swift InstallerKeyboardTests.swift InstallerTablePropertyTests.swift"),
    ("performance", "复现耗时、内存和包体对照", "benchmark.py navigation-benchmark.py native-soak.py verify-build.py", "PerformanceTests.swift RecognitionPerformanceTests.swift"),
    ("testing", "怎样运行回归、打包并在不同 macOS 版本上验证发行产物", "swift-project.sh build-app.sh build-installer-pkg.py verify-build.py macos.yml release.yml", "WorkflowTests.swift"),
    ("history", "定位旧版本、分叉和优化回归", "CHANGELOG.md Info.plist", ""),
    ("maintenance", "接手维护、查找代码并更新机器可读索引", "handbook-index.py CONTRIBUTING.md Package.swift", ""),
)

CHAPTER = re.compile(r"\[(\d+) · ([^\]]+)\]\(([\w-]+)\.md\)")
TYPE = re.compile(
    r"^(?:@[\w.]+(?:\([^)]*\))?\s+|(?:public|package|internal|private|fileprivate|open|final|indirect|nonisolated)\s+)*"
    r"(struct|class|enum|actor|protocol|typealias)\s+(\w+)"
)


def swift_symbols(path):
    """按声明行定位。包含条件测试，参数化用例按函数计一次，不尝试解析完整 Swift 语法。"""
    types, tests = [], []
    pending = False
    in_string = False
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not in_string and line.startswith("//"):
            continue
        if line.count('"""') % 2:  # 部分测试内嵌 C 源码，避免提取其中的 struct。
            in_string = not in_string
            continue
        if in_string:
            continue
        declaration = TYPE.match(line)
        if declaration and declaration[2] not in ("func", "let", "var"):
            types.append({"name": declaration[2], "kind": declaration[1], "line": number})
        if re.match(r"^(?:@[\w.]+\s+)*@Test\b", line):
            pending = True
        if pending:
            function = re.search(r"\bfunc\s+(\w+)\s*\(", line)
            if function:
                tests.append({"name": function[1], "line": number})
                pending = False
    return {"types": types, "tests": tests}


def project_files():
    files = {INDEX: "data"}  # 首次生成与后续生成都包含索引自身。
    for name in ROOT_FILES.split():
        path = ROOT / name
        if not path.is_symlink() and path.is_file():
            files[name] = "doc" if name.endswith(".md") else "project"
    for kind, extensions, folders in FOLDERS:
        for name in folders.split():
            folder = Path(name)
            if any((ROOT / p).is_symlink() for p in reversed([folder, *folder.parents])):
                raise ValueError(f"索引目录不能是符号链接：{name}")
            for path in (ROOT / folder).iterdir():
                if path.name.startswith(".") or path.suffix not in extensions.split():
                    continue
                if not path.is_symlink() and path.is_file():
                    files[path.relative_to(ROOT).as_posix()] = kind
    for path, kind in sorted(files.items()):
        item = {"path": path, "kind": kind}
        if path.endswith(".swift"):
            item.update(swift_symbols(ROOT / path))
        yield item


def build_index():
    files = list(project_files())
    names = {}
    for item in files:
        names.setdefault(Path(item["path"]).name, []).append(item["path"])

    def resolve(group):
        paths = []
        for name in group.split():
            matches = names.get(name, [])
            if len(matches) != 1:
                raise ValueError(f"任务入口缺失或重名：{name}")
            paths.append(matches[0])
        return paths

    readme = HANDBOOK + "/README.md"
    if readme not in names.get("README.md", []):
        raise ValueError(f"缺少手册目录 {readme}")
    outline = CHAPTER.findall((ROOT / readme).read_text(encoding="utf-8"))
    chapters = [{"number": n, "title": title, "path": f"{HANDBOOK}/{slug}.md"}
                for n, title, slug in outline]
    numbers = {slug: n for n, _, slug in outline}
    if len(numbers) != len(outline) or len(set(numbers.values())) != len(outline):
        raise ValueError("手册目录中存在重复的文件名或章节编号")
    indexed = {item["path"] for item in files}
    for chapter in chapters:
        if chapter["path"] not in indexed:
            raise ValueError(f"章节缺失：{chapter['path']}")
    routes = [{"task": task, "chapter": numbers[slug], "entrypoints": resolve(entries), "tests": resolve(tests)}
              for slug, task, entries, tests in ROUTES]
    return {"schema": 1, "chapters": chapters, "routes": routes, "files": files}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="只核对现有索引，不写文件")
    args = parser.parse_args()
    index = build_index()
    output = ROOT / INDEX
    if output.is_symlink():
        raise ValueError(f"索引不能是符号链接：{INDEX}")
    expected = (json.dumps(index, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    if not output.exists() or output.read_bytes() != expected:
        if args.check:
            sys.exit(f"{INDEX} 缺失或已过期，请运行 python3 scripts/handbook-index.py")
        output.write_bytes(expected)
    print(f"{INDEX} · {len(index['files'])} 个文件 · {len(index['routes'])} 条任务路线")


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError) as error:
        sys.exit(f"无法生成手册索引：{error}")
