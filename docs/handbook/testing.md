# 08 · 从复现到交付，怎样验证 PluginShelf 的改动

[手册目录](README.md) · [上一章](performance.md) · [下一章](history.md)

本章供维护者和代码助手使用。遇到「旧 Mac 上插件移不进废纸篓」，先在临时目录里模拟拒绝访问，核对恢复记录和未选中的文件。遇到「发布页下载的 App 能否在 Intel 上启动」，则要取回那一份 ZIP，确认摘要并在 Intel 主机上运行。两种问题需要不同的证据。

## 一、从症状找到最短的复现路径

在含 [Package.swift](../../Package.swift) 的仓库根目录执行。先记录提交、工作树状态、主机、编译器和项目实际选择的 SDK。下面各段命令可按需使用，修改一处无需把所有示例各跑一遍。

```bash
git rev-parse HEAD
git status --short --branch
sw_vers
uname -m
swift --version
scripts/swift-project.sh sdk-version
scripts/swift-project.sh sdk-path
```

[swift-project.sh](../../scripts/swift-project.sh) 为 SwiftPM 选择 SDK、原生构建系统和测试框架搜索路径。只安装 Command Line Tools 且默认 SDK 为 27 或更高时，脚本会尝试使用已安装的 26 SDK，以满足当前 SwiftUI 宏的编译要求。显式指定了较新 SDK 或缺少备用 SDK 时会提示需要完整 Xcode。可以为单条命令设置 `DEVELOPER_DIR` 指向完整 Xcode 的开发目录，或用 `PLUGIN_SHELF_SDK` 指向已安装的兼容 SDK。实际使用 27 及以上 SDK 时脚本定义 `SHELF_MACOS27_SDK`。记录「主机 27，SDK 26，最低目标 15」完全合理。

使用 Swift Testing 的 Release 配置。下面第一条只选取本次废纸篓修复的三个函数，含开关的参数化组合。第二条适合基础回归。第三条适合有桌面会话的 Mac，会同时运行基础用例和原生窗口用例。若已运行第三条且结果完整，通常无需再运行第二条。

```bash
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel \
  --filter 'deniedPluginTrashMovesOnlyItsPrivateFolderAndPreservesTheJournal|trashFallbackRefusesExtraFilesReplacementsAndOtherErrors|trashCancellationStopsBeforeFallbackAndLeavesRemainingFilesRestorable'

scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel

PLUGIN_SHELF_NATIVE_UI=1 scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
```

`--disable-xctest` 保留 Swift Testing，`--no-parallel` 降低多组窗口同时争用焦点的影响。验收时同时看进程退出码、Swift Testing 结尾汇总、目标函数的结果和跳过原因。仅看到编译完成、过滤到零项，或启用了条件却没进入目标函数，都不能记录为验证通过。下面给出替换 `--filter` 内容的索引。

| 用户观察到的现象 | 推荐的函数名或正则片段 | 需要核对的结果 |
| --- | --- | --- |
| 重装后点击恢复，原位已经有同名插件 | [reversibleBatchAndReinstallCollision](../../Tests/RackCoreTests/ShelfTests.swift) | 新装文件仍在，旧件保留可恢复记录 |
| 一批跨三个目录的文件弹出多次授权 | [oneAdminRequestPerStageAndRestoreAcrossDirectories](../../Tests/RackCoreTests/BatchAuthorizationTests.swift) | 一次停用和一次还原各发一批请求，可写项走普通移动 |
| 刷新后旧清单详情盖过新选择 | [snapshotPreparationPublishesOnlyTheCurrentComparison](../../Tests/PluginShelfTests/NavigationDataTests.swift) | 只有当前对比结果可以发布 |
| 收据在安装更新之后仍显示旧内容 | [receiptListingRevalidatesReinstallsRemovalsAndLayouts](../../Tests/RackCoreTests/ReceiptListingTests.swift) | 重装、移除及布局改变后的列表重新核验 |
| 同名安装包误用上一份识别结论 | [rowCacheKeepsSameNamedFilesSeparateAcrossRefreshAndMove](../../Tests/InstallerShelfTests/RecognitionCacheTests.swift) | 刷新和移动前后分别核实每个文件 |
| 普通压缩包被识别为安装器 | [zipDirectoryIdentifiesInstallersWithoutPromotingOrdinaryArchives](../../Tests/InstallerShelfTests/ZipInstallerTests.swift) | 普通 ZIP 和含安装器的 ZIP 分开判断 |
| 归档撤销时已有同名新文件 | [undoConflictLeavesBothItemsAndCanBeRetried](../../Tests/InstallerShelfTests/ShelfStoreTests.swift) | 冲突后两件都留存，解除冲突后可以再试 |
| 焦点在搜索栏时误触发文件操作 | [installerFileListKeyCommandsRespectFocusAndEligibility](../../Tests/PluginShelfTests/InstallerKeyboardTests.swift) | 开启原生窗口开关，检查焦点、选择和可用状态 |
| 全选入口缺失或勾选范围不一致 | [筛选矩阵](../../Tests/InstallerShelfTests/VisibleCheckTests.swift) 与 [原生全选](../../Tests/PluginShelfTests/InstallerSelectAllTests.swift) | 检查纯待确认、混合结果、重复 ⌘A、原生菜单与底栏点击 |
| 选中行上方多出一条分割线 | [libraryDividersStayAwayFromBothEdgesOfSelectedRows](../../Tests/PluginShelfTests/FileRowRenderingTests.swift) | 开启原生窗口开关，检查选中行两侧的实际像素 |
| 菜单切换时留有浮层或键盘焦点丢失 | [dropdownMenusRespondToKeyboardAndSwitchWithoutLeavingExtraPanels](../../Tests/PluginShelfTests/DropdownMotionTests.swift) | 开启原生窗口开关，检查键盘操作和关闭后的面板数量 |

## 二、怎样写能证明文件安全的夹具

SwiftPM 有三个测试目标。优先在最接近故障的位置构造最小反例，再按需要补上层用例。

### RackCoreTests 处理路径、身份和恢复

[ShelfTests.swift](../../Tests/RackCoreTests/ShelfTests.swift) 中的 `Fixture` 在独立临时目录下模拟用户资源库、系统资源库、应用程序和状态目录。先解析物理目录，可以减少系统临时路径别名对路径判断的干扰。用 `f.plugin(..., at: f.layout.root(..., user: false))` 模拟系统范围的插件，实际文件仍在夹具内。插件包含测试用可执行文件占位和元数据，适合测发现、搬动、身份与记录。验证宿主是否真的加载 AU 需要后文的注册探针。

以 [1.6.1 的故障](../release-1.6.1.md) 为例，可按以下顺序读懂回归测试，也能照此扩展新错误码。

1. 在模拟系统 VST 目录创建 `Kontakt 5.vst`，另建一个 `Keep.vst3`。先通过 `Vault.stage` 把两件放到同一批次，保留第一条的 ID、身份和 `payload` 路径。在原安装位置再造一件同名插件，模拟用户已经重装。
2. 构造第二个 `Vault` 并注入 `recycle`。第一次收到指定插件路径时抛出 `CocoaError(.fileWriteNoPermission)`。后续调用只接受这件插件的独立父目录，将其移动到临时的模拟废纸篓。注入的 `authorize` 一旦被调用就记录失败。这样可准确区分普通移动、目录重试和管理员请求。
3. 只选第一条执行 `finish`，把 `finder` 开、关各测一次。期望两个状态依次为 `.trashed` 和 `.stored`。重新读取 `history()`，检查记录指向新目录内的插件，核对其身份与原件一致，原安装位置的新插件身份不同，同批未选中的文件保持原身份。
4. 为每个会扩大影响范围的分支写反例。在独立目录放置隐藏的 `.keep`、调用过程中替换同名对象、模拟用户取消、磁盘已满，以及独立目录也拒绝移动。失败项应保留提示，不能填入虚假的 `trashPath`。检查重读历史时被替换的对象能否被识别。
5. 在第二项拒绝移动时取消当前任务。第一项已成功，后两项应仍可恢复。再次调用还原后期望 `[.trashed, .restored, .restored]`。此例能发现只检查「整个操作是否抛错」容易遗漏的部分成功问题。

模拟权限错误可以稳定覆盖决策分支。原始机器的磁盘格式、父目录权限、系统版本和废纸篓实现仍会影响现场结果。报告中应把「模拟拒绝后成功重试」「实机把合成文件移入废纸篓」「原用户在旧系统上验证」分开记录。评估修复不需要降低真实插件目录权限或清空废纸篓。

### InstallerShelfTests 处理扫描、归档和安装包识别

[ShelfFixture](../../Tests/InstallerShelfTests/ShelfStoreTests.swift) 用单独的 `Downloads` 和 `State` 初始化 `ShelfLocations`。重现中断时保留这一组位置，重新创建读取者，让恢复逻辑从磁盘记录和现场文件判断进度。可对照 `journalRecoversMovesAndRestoresInterruptedBeforeFinalWrite` 和 `interruptedTrashNeverConfirmsAnItemJustBecauseItIsMissing`。后者强调「源文件消失」单独不足以证明文件已进入废纸篓。

若改动覆盖扫描与执行之间的时间窗口，参照 `trashRechecksEachItemAfterThePreviousMove`，在第一件移动时改变第二件，再检查第二件是否仍符合预览。涉及识别缓存时，另加[完整与未完成结果复用](../../Tests/InstallerShelfTests/RecognitionCacheTests.swift)的样本。仅仅核对列表条数会漏掉同名串用、选择漂移和错误复用。对归档操作还应比对原始字节，可参考 [ZIP 往返用例](../../Tests/InstallerShelfTests/ZipInstallerTests.swift)。

### PluginShelfTests 处理用户动作与实际显示

[WorkflowTests.swift](../../Tests/PluginShelfTests/WorkflowTests.swift) 用独立的 `UserDefaults` suite 和临时 `Layout` 创建模型，结束时清除本次 suite 与目录。异步用例里的 `settle` 每 20 毫秒检查一次状态，最多等 15 秒，随后断言忙碌标志和提示均已清空。要验证预期失败时另写等待条件，保留应当出现的错误。捕捉「刷新较慢时旧结果覆盖新结果」时应主动控制两个任务的完成次序，避免靠固定睡眠碰概率。

复现首次使用、暗色和小窗布局时可以导出合成预览。下列示例在仓库被忽略的 `.build` 下创建新目录，避免覆盖前一次图片。

```bash
(
  set -e
  mkdir -p .build
  previews=$(mktemp -d "$PWD/.build/previews.XXXXXX")
  printf '%s\n' "$previews"
  PLUGIN_SHELF_PREVIEW_DIRECTORY="$previews" scripts/swift-project.sh test \
    -c release -Xswiftc -Osize --disable-xctest --no-parallel \
    --filter libraryPreviewStageRestoreThroughModel
)
```

先看 `first-use.png` 的 890 × 560 空选区，再看 `compact.png` 选中后是否露出主操作，接着用 `dark.png`、`library-contrast.png`、`library-empty.png` 和 `receipts.png` 检查暗色、增强对比度、筛选为空以及收据页。静态截图无法证明真实点击和焦点切换。此类改动还需用[安装包窗口交互](../../Tests/PluginShelfTests/InstallerNavigationTests.swift)、[侧栏选中状态](../../Tests/PluginShelfTests/SidebarSelectionTests.swift)或[空闲页面回收后恢复滚动位置](../../Tests/PluginShelfTests/NavigationDataTests.swift)确认。

## 三、可选开关及副作用

下表的布尔变量均用 `1` 启用。建议只为目标命令设置，避免把真实系统测试带入之后的普通回归。运行前确认当前终端没有继承无需的开关。

| 环境变量 | 影响与使用边界 |
| --- | --- |
| `PLUGIN_SHELF_NATIVE_UI` | 启用 AppKit 窗口、键盘、菜单及绘制等用例。需正常图形会话，期间切换应用可能影响焦点。 |
| `PLUGIN_SHELF_PREVIEW_DIRECTORY`、`PLUGIN_SHELF_SCREENSHOT` | 前者是图片输出目录，后者是旧版单张预览的文件路径。写入前使用独立位置。 |
| `PLUGIN_SHELF_EXPECT_SMARTISAN` | 在字体测试中要求指定的常规、中等和粗体 PostScript 名。仅用于预装这些字体的环境。 |
| `PLUGIN_SHELF_LIVE_READ` | [读取本机目录和收据](../../Tests/RackCoreTests/ShelfTests.swift)，并运行[真实宿主预览](../../Tests/RackCoreTests/HostVisibilityTests.swift)。输出可能反映本机插件情况，对外分享前检查隐私。 |
| `PLUGIN_SHELF_TEST_TRASH` | 插件和安装包各有一条真实系统废纸篓测试。只给合成件使用，普通错误注入无需启用。 |
| `PLUGIN_SHELF_TEST_ADMIN_BATCH` | [批量移动夹具](../../Tests/RackCoreTests/BatchAuthorizationTests.swift)在一次性运行器使用 `sudo -n` 调用工作进程。默认路径只临时修改夹具自己的目录权限。 |
| `PLUGIN_SHELF_INTERACTIVE_ADMIN` | 单独测试系统管理员授权面板，交互移动三个临时文件。仅在明确要验证授权界面的受控桌面使用。 |
| `PLUGIN_SHELF_TEST_HOST_VOLUME` | 用 `hdiutil` 创建并挂载 16 MB HFS+ 镜像，模拟卷断开、部分恢复、重新挂载及再次恢复。 |
| `PLUGIN_SHELF_TEST_HOST_AU` | 还要求 `GITHUB_ACTIONS=true`。[宿主测试](../../Tests/RackCoreTests/HostVisibilityTests.swift)编译独立 AU 并写入真实组件目录，验证注册、隐藏、恢复。保留给一次性 GitHub 主机，避免在工作用 Mac 上模拟该环境。 |

## 四、从同一份源码得到可比较的通用包

构建前确认 [Info.plist](../../Resources/Info.plist) 的短版本、构建号与 [CHANGELOG](../../CHANGELOG.md) 和对应发行说明一致。构建脚本可读取工作树中尚未提交的文件。发行应从干净的候选提交开始，记录其完整 SHA，并为候选包保留单独的输出目录。下列命令只生成和展开检查本地产物，不执行安装或上传。

```bash
(
  set -eu
  mkdir -p .build
  DIST_DIR=$(mktemp -d "$PWD/.build/candidate.XXXXXX")
  export DIST_DIR
  printf '%s\n' "$DIST_DIR"
  export BUILD_ARCHS="arm64 x86_64"
  scripts/build-app.sh
  python3 scripts/build-installer-pkg.py
  python3 scripts/verify-build.py "$DIST_DIR" --skip-smoke
  version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
  cd "$DIST_DIR"
  shasum -a 256 "PluginShelf-$version-universal.zip" "PluginShelf-$version-universal.pkg" > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
  shasum -a 256 SHA256SUMS.txt
)
```

1. [build-app.sh](../../scripts/build-app.sh) 按 SDK 分开构建缓存，分别为 `arm64` 和 `x86_64` 指定 macOS 15.0 目标，使用 `-Osize` 编译，由 `lipo` 合并，剥离本地符号后放入图标、许可与元数据，应用签名并压缩。默认使用临时签名，`SIGN_IDENTITY` 可指定 App 签名身份。通用包会生成带版本和不带版本的两份同内容 ZIP，后者供兼容性工作流使用。
2. [build-installer-pkg.py](../../scripts/build-installer-pkg.py) 要求 App 与仓库的元数据一致、签名可校验且恰有两种架构。组件关闭自动迁移，安装在应用程序目录下的 PluginShelf 子目录。脚本调用 `pkgbuild` 和 `productbuild`，未执行安装器签名和公证。单独构建的 arm64 SDK 验证包不能用来生成这份 PKG。
3. [verify-build.py](../../scripts/verify-build.py) 检查两份 ZIP 摘要一致，展开 ZIP 及 PKG，限定安装组件数量、标识和目的地，逐项检查 App 信息、图标哈希、代码签名和切片的 `minos`。再按相对文件路径比较每份 App 的文件 SHA-256 集合。可以由此发现资源缺漏、包中混入旧 App 等问题。展开检查没有实际运行系统安装器，也未核验 Apple 公证状态。
4. `--skip-smoke` 保留静态检查，跳过逐架构启动。去掉此参数会用 `arch` 分别启动输出目录中 App 的两个切片，适用于可运行两个架构的机器。Intel 主机无法原生执行 arm64，Apple 芯片上运行 Intel 切片需具备对应运行环境。若只能运行本机架构，可单独运行候选目录中的 `PluginShelf.app/Contents/MacOS/PluginShelf --check`，记录实际执行的架构。[自检入口](../../Sources/PluginShelf/PluginShelfApp.swift) 会读取当前机器的插件目录。出现 `scan warnings:` 表明输出了扫描结果，警告数量仍要另读。
5. 如另有 SDK 27 的单架构 ZIP，可在校验通用包时附加 `--sdk27 <该 ZIP 的路径>`。此时还会确认它只有 arm64、链接 SDK 为 27.x、最低目标为 15.0。链接 SDK、最低系统版本和跑过的真实系统是三个独立字段。

## 五、分清发布、源码兼容检查和已发布包复验

**1.6.1（构建 50）采用本地构建路径。** 在本机用源码生成并验证通用 App、ZIP 和 PKG，候选提交推到独立仓库的 `main` 后，通过 [publish-release.sh](../../scripts/publish-release.sh) 上传草稿并下载回验。该版本的本机系统、SDK、已知警告和现场验证边界见[发行记录](../release-1.6.1.md)。分支推送产生的 GitHub 兼容性构建与这批上线资产来源各自独立。

| 入口 | 从哪里拿到包 | 结束时能回答的问题 |
| --- | --- | --- |
| 本地构建后调用发布脚本 | 维护者保留的候选目录 | 草稿中三份文件与这批本地产物是否对应 |
| 手动 [release.yml](../../.github/workflows/release.yml) | 从 `main` 选择的提交，在 `macos-15-intel` 重新构建 | 远程构建、基础测试、通用包检查、自检、生成发布草稿能否完成 |
| [macos.yml](../../.github/workflows/macos.yml) 的分支推送、PR 或不填写标签的手动运行 | `package` 构建一份通用 ZIP 给矩阵共用 | 同一个 CI 产物能否在指定系统自检，配套源码测试是否通过 |
| 同一兼容性工作流，手动填写已发布标签 | 下载 Release 的版本化 ZIP、PKG 及摘要文件 | 用户可下载的实际资产是否符合已保存的校验值，ZIP 内程序能否在所选系统自检 |

### 草稿的输入和停止条件

本地路径需要 `gh`、`jq` 和目标仓库的发布权限。先确认 `origin` 与 `GH_REPO` 都指向 `wondersus/PluginShelf`。脚本用 Git 查询前者的标签，用 GitHub CLI 操作后者的 Release。若上游与独立仓库同时存在，不能只凭当前目录名称判断目标。

脚本的两个位置参数是无 `v` 前缀的三段版本号和候选目录，环境变量 `GITHUB_SHA` 必须是已经验收的 40 位提交，且等于当前 `HEAD`。脚本检查清单内容与按 ZIP、PKG 顺序计算的结果一致，检查远程轻量标签或附注标签所指提交。如果进程发现同名已发布版本，会直接成功退出。这条退出路径不会重新下载或替换已公开文件，验收时要区分它与输出 `Verified draft` 的路径。

可续传的草稿须同时匹配目标提交及说明中的隐藏提交标记。脚本优先读取对应的 `docs/release-版本号.md`，首次建草稿后重试不会自动刷新说明。上传使用 `--clobber` 替换草稿同名资产，再检查恰好有三份文件，下载后逐字节比较清单、重算两个包的摘要、复核标签。手动工作流的 `draft` 任务在 Ubuntu 上调用同一脚本，只有这一任务获得写权限。两条路径都还需要单独确认并公开草稿。发布前核实版本、目标提交、说明、临时签名及未公证状态，避免同时让两条路径更新同一草稿。

发布后复验时，给 `release_tag` 填入带 `v` 的标签，给 `manifest_sha256` 填入**本地保留的 SHA256SUMS.txt 本身的 64 位小写摘要**，不要误填其中某个包的哈希。`macos_major` 默认 `all` 覆盖 15、26、27，也可单选系统或用 `both` 复现旧的 15、27 组合。选择 `intel_15` 将 15 的运行主机换成 Intel。手动验证源码时，这个选项也让通用包在 Intel 主机上构建，避免依赖另一台 Apple 芯片主机。默认分支检查仍在 macOS 26 打包。验证链依次是受信的清单摘要、下载的清单、两份资产和解包后的 App 内容。工作流会为下载的版本化 ZIP 创建兼容名称的硬链接，此时两个名称指向同一文件。这里最关键的外部依据是提交和事先保存的清单摘要。

## 六、收到 GitHub 失败通知时

从邮件提取仓库、工作流、提交短 SHA、分支或标签、尝试次数。先查对应运行，避免把旧版的失败邮件当作当前安装包出错。以下是需要 GitHub 访问权限的只读查询，按实际运行编号使用，公开日志前检查路径和账户信息。

```bash
gh run list --repo wondersus/PluginShelf --workflow macos.yml --limit 12 \
  --json databaseId,headBranch,headSha,event,status,conclusion,url
gh run view "$RUN_ID" --repo wondersus/PluginShelf --attempt "$ATTEMPT"
gh run view "$RUN_ID" --repo wondersus/PluginShelf --attempt "$ATTEMPT" --log-failed
```

| 首个异常位置 | 怎么判断 | 后续处理 |
| --- | --- | --- |
| 等待运行器，或任务已取消 | 查队列、注释及同一分支后续运行。当前兼容性工作流按 ref、标签和系统选择分组，新任务可取消同组旧任务。矩阵配置为 `fail-fast: false`。 | 取消的系统记为未完成。查看该次提交的工作流文件，历史规则可能不同。 |
| `package` 显示跳过 | 手动验证发行版时按设计跳过重新打包。源码路径若构建失败，后续验证可能未执行。 | 先核实是否有 `release_tag`，再查上游任务结论。 |
| 主机版本或 SDK 校验失败 | 查看 `sw_vers`、Swift、`xcrun` 和实际 `vtool` 输出。通用包在 `macos-26` 上构建。15 默认使用 `macos-15`，可选 `macos-15-intel`。26 和 27 分别使用 `macos-26` 与 `xcode-27`。 | 确认镜像提供的系统和工具链，保留版本校验。27 的额外 SDK 构建单独定位。 |
| 下载、版本或摘要不符 | 对比标签源码的 Info.plist、资产名、清单摘要及两个包的摘要。 | 暂停分发判断，核查候选目录和仓库。保留原清单作为调查依据。 |
| Swift Testing 失败 | 找第一条断言及参数，确认是合成夹具、授权工作进程、外置卷还是 AU 注册。 | 用相应最小用例复现。兼容性工作流开启批量授权、挂载卷和 AU 探针，未启用原生窗口或真实废纸篓开关。 |
| 同包启动失败 | 先看解压与签名验证，再看 `--check` 的退出状态、架构和警告。 | 区分程序无法启动、正常扫描但有警告，以及另行编译的 SDK 27 样本出错。 |

特殊历史情况是手动验证 `v1.4.0` 时，当前兼容性工作流会从触发提交取回新版 `HostVisibilityTests.swift` 作为运行器夹具。发布资产仍从该标签下载。报告时要同时注明版本与夹具来源。调查其他标签遵循对应工作流自己的实际步骤。

## 七、提交、回滚和交接

- 按[项目指南](../project.md)从当前开发线建立 `codex/` 任务分支。将故障夹具、修复和说明组织成可审阅的提交。合入 `main` 后记录最终提交与包的对应关系。若验收后发生变基、合并或修改资源，重新核对发布目标与受测源码是否一致。脚本验证当前提交和文件摘要，无法单凭这两项推导当初用哪份工作树编译。
- 若草稿阶段发现问题，保留失败步骤、提交和摘要，查明属于生成、上传还是应用行为。相同提交的网络中断可在确认草稿标记和原始包之后续传。源码已改变则重新建立候选关系，避免把新文件混入旧提交的草稿。
- 已公开的补丁若需回退，在修复分支以新的反向提交撤销有问题的改动，保留已发布标签和提交历史。验证旧记录可读、同名文件不会被覆盖和中断仍可恢复后，以新版本和新构建号交付。恢复旧程序之前，先确认它认得当前数据格式。更换程序不会自动还原插件，也不会把废纸篓中的文件搬回原位。
- 收尾时保留可追溯的验收记录和公开资产摘要。仅清理本次生成且可重建的候选目录、预览和缓存。工作树外的恢复区、安装包归档、用户偏好和原始插件均包含用户状态，不能作为构建缓存处理。

建议用下面的字段交接。对未验证的系统、跳过的测试和已观察到的警告分别填写，即使最终结论为通过也保留这些边界。

| 记录项 | 应填写的证据 |
| --- | --- |
| 代码 | 仓库、分支、完整提交、标签、短版本、构建号、工作树是否干净 |
| 环境 | 实测系统、当前进程架构、Swift、构建 SDK、各切片最低系统 |
| 复现 | 合成数据结构、故障注入点、用户动作、预期与实际的文件及日志状态 |
| 测试 | 选择的命令、启用开关、通过与跳过数、首个失败、仍存在的警告 |
| 交付 | 本地或远程构建、ZIP 和 PKG 摘要、清单自身摘要、草稿回验与公开版本链接 |
| 兼容性 | 每个运行的链接和尝试次数、实际下载来源、系统分别得到的结果及尚未实测的场景 |
