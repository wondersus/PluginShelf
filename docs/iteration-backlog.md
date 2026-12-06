# PluginShelf 独立迭代记录

此记录随 `codex/independent-iteration` 分支保存。发现的需求按来源、用户价值、实现和验证逐项记录。未完成的条目持续跟进，完成后保留记录。

## 2026-12-01

本轮上游是 `codex/liquid-glass-installer-shelf` 的 `bced5bd`，即包含安装包整理的 0.4.7 整合版。检查了仓库 Issues、PR 和 Actions。本轮改进来自清单操作实测和 GitHub Actions 的运行提示。 [上游提交](https://github.com/simonli41/PluginShelf/commit/bced5bdb9668878cac76e3eb75c5246a356e43f6)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 扫描完成后再保存清单 | 菜单可在首次扫描时导出空清单，刷新时可能保存旧结果。 [原 PR](https://github.com/simonli41/PluginShelf/pull/1) | 已移植至整合版。对比页显示进度，菜单和快捷键与页面共用可用条件。首次扫描、刷新前后及旧基准保留均通过回归测试。 |
| 暂停对比不完整的扫描 | 临时用普通文件占用 AU 目录后，旧实现会把目录里的插件当成已移除。 | 已实现。暂停清单对比和更新基准，部分结果仍可导出并提示范围。实测检查了旧基准、恢复后的对比和提示界面。 |
| 更新 GitHub Actions 的 Node 运行时 | 原兼容性流程触发 Node.js 20 弃用警告。 [此前检查](https://github.com/simonli41/PluginShelf/actions/runs/46550162055) | 已将 checkout、上传和下载步骤改用原生 Node.js 24 的版本。迁移范围仅限独立分支的 GitHub 工作流。 |
| 在 GitHub 验证 InstallerShelf 独立测试 | 主包测试覆盖安装包页面的集成流程，独立包另外覆盖压缩包识别、日志恢复和并发归档。 | 已将独立包测试接入现有 macOS 15 和 27 矩阵，本地 14 项通过。 |

本机 macOS 15.5 主包 24 项、InstallerShelf 独立包 14 项全通过。通用 ZIP 解压后通过双架构签名校验，Apple Silicon 与 Rosetta 的只读扫描均与上游一致。同机同工具链的 ZIP 从 3,591,846 字节到 3,599,833 字节，增加 7,987 字节（0.22%），无新增运行时依赖。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 每 30 分钟排程的首轮（手动启动）

上游转到 `codex/0.4.7-installer-management` 的 `e151d37`。它基于封存的 0.4.7，已有新版安装包管理界面，InstallerShelf 的测试也已并入主测试套件。独立分支带入此前的清单修复和 Node.js 24 Actions 更新。 [上游提交](https://github.com/simonli41/PluginShelf/commit/e151d37764bfb21ae270d709cfde5b178f7baca5)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少安装收据扫描触发的界面刷新 | 收据扫描原先逐张通知界面。刷新后，上一轮排队的通知还可能覆盖新一轮的进度。 | 按批发布扫描进度，丢弃过期通知，并一次更新安装日期索引。模拟 120 张收据时从 121 次通知降至 21 次，返回相同的音频插件收据。真实收据只读回归通过。 |
| 将已有改进接入新版安装包管理 | 上游改变了 InstallerShelf 的包结构和测试入口。 | 清单回归继续通过，InstallerShelf 测试通过仓库根目录命令运行。用真实测试窗口验证了进入安装包页、归档、撤销和返回插件库。 |

本机 macOS 15.5 的 39 项测试全部通过，包含真实桌面点击、实时只读收据和临时样本废纸篓测试。ZIP 与 PKG 中的 App 文件一致，均通过双架构签名校验。Apple Silicon 与 Rosetta 的只读扫描输出均与新上游一致。同工具链的通用 ZIP 从 3,687,858 字节到 3,697,477 字节，增加 9,619 字节（0.26%），无新增运行时依赖。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 23:00 定时迭代

上游转到基于上一版继续开发的 `codex/0.5.0-plugin-recognition`，提交为 `87b464b`。沿用新版识别、外观、列头排序和图标，带入独立分支已有的清单、收据与 CI 改进。 [上游提交](https://github.com/simonli41/PluginShelf/commit/87b464be13abcf1b0518e9fb6d7f2e221fcc46d9)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 说明插件清单里具体变更了什么 | 只改修改时间或 Bundle ID 时，清单显示相同版本之间的箭头，难以看出原因。 | 对比结果带上字段名称，只在版本发生变化时显示版本前后值。回归测试覆盖仅修改时间变化和同时修改版本与 Bundle ID。 |
| 兼容清单中重复的插件路径 | 含重复路径的基准仍能被读取，但进入对比时会崩溃。 | 重复路径只比较一条，选用修改时间较新的记录，相同时间保留后出现的一条。回归测试覆盖基准 JSON 读取与当前扫描列表中的重复路径。 |

本机 macOS 15.5 的 49 项测试全部通过。0.5.0 的通用 ZIP 和 PKG 包含相同的 App 文件，签名通过双架构校验，Apple Silicon 和 Rosetta 的只读扫描与上游一致。同工具链的通用 ZIP 相对 0.5.0 上游增加 16,554 字节（0.43%），包含本轮与先前独立分支改进，无新增运行时依赖。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

## 2026-12-02

同步 `codex/0.5.0-plugin-recognition` 的 `e129ad9`，以包含一键识别的 0.5.0 构建 16 为上游。此前独立分支的清单、收据与 GitHub Actions 改进已带入。 [上游提交](https://github.com/simonli41/PluginShelf/commit/e129ad98d05a4f1d13bfe5de12ea18e843fe42b3)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 识别完成后直接显示有结果的分类 | 只有「待判断」或「未发现」时，完成页默认落在空的「已确认」分类。 | 默认打开第一个有结果的分类，保留用户手动选择。使用采样包、无法读取的安装包和仅靠名称识别的安装包验证了分类优先级。 |
| 恢复区操作结束后立即释放文件锁 | 上游 macOS 15 的并行测试报告恢复区仍被占用。临时样本复现了子进程存活期间无法继续恢复。 | 锁描述符在执行子进程程序时关闭，当前操作退出时显式解锁。旧实现会在子进程仍存活时触发占用错误，修复后同一测试可立即恢复。 [上游失败的检查](https://github.com/simonli41/PluginShelf/actions/runs/46681592165/job/142765230017) |

本机 macOS 15.5 的 55 项测试全部通过，另外按 GitHub 的默认并行配置运行了测试。通用 ZIP 和 PKG 包含相同的 App 文件，均通过双架构签名校验。Apple Silicon 和 Rosetta 的只读扫描与上游一致。同工具链的通用 ZIP 相对构建 16 上游增加 16,875 字节（0.42%），包含本轮与先前独立分支改进，无新增运行时依赖。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 00:28 定时迭代

同步 `codex/0.5.0-plugin-recognition` 的 `dad79cc`，纳入 0.5.0 构建 17 的自选管理目录、独立归档记录和后台磁盘映像测试。上游已采用恢复区锁修复，本轮沿用上游代码并保留复现该问题的回归测试。 [上游提交](https://github.com/simonli41/PluginShelf/commit/dad79cc2eef5a492ab627e4f7191de828226e151)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 批量勾选时统一更新列表 | 「全选结果」和「取消全选」原先每处理一个文件都发一次界面更新通知。结果较多时会重复通知安装包表格和详情区。 | 一次提交整批勾选状态，沿用表格计算出的勾选值。以临时目录中的 64 个筛选结果运行测试，每次操作从 64 次通知降到 1 次，筛选之外的勾选状态保持正确。 |

本机 macOS 15.5 的 59 项测试全部通过，包含原生窗口、自选目录与恢复区锁回归，默认并行配置也通过。ZIP 和 PKG 包含相同的 App 文件，双架构签名通过，Apple Silicon 与 Rosetta 只读自检输出均与上游一致。同工具链的通用 ZIP 相对构建 17 上游增加 20,718 字节（0.51%），包含本轮与此前独立分支改进，无新增运行时依赖。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

本轮 GitHub 的两次通用打包都在运行器接单前取消。独立分支改用 GitHub 提供的 Intel macOS 15 运行器执行通用打包和 macOS 15 验证，macOS 27 继续在 Apple Silicon 上验证。核对 YAML 后重新触发了检查。 [原检查](https://github.com/simonli41/PluginShelf/actions/runs/46693109463) · [GitHub 托管运行器](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)

### 01:44 定时迭代

同步 `codex/0.5.0-plugin-recognition` 的 `4c9e7d0`，纳入 0.5.0 构建 18 的「音频插件」筛选及识别结果归档。沿用该版本区分普通安装包与插件勾选的规则，并接回独立分支的批量更新。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 安装包表格和底栏共用筛选结果 | 搜索、勾选或后台识别更新界面时，表格和底栏各自计算并排序同一份安装包列表。 | 表格、勾选提示和底栏计数共用同一批行。普通与音频插件的批量勾选各一次发布状态。空结果或仅保留项时跳过更新。回归测试覆盖普通包、已确认插件、筛选后归档与保留项。 |

本机 macOS 15.5 的 61 项测试全部通过，包含原生窗口、识别结果归档和临时样本恢复。默认并行配置也通过。通用 ZIP 和 PKG 包含相同的 App 文件，双架构签名通过。Apple Silicon 和 Rosetta 的只读自检与上游一致。同工具链的通用 ZIP 相对构建 18 上游增加 15,971 字节（0.39%），包含本轮与此前独立分支改进，无新增运行时依赖。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 02:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 查看识别结果时复用已完成的检查 | 「音频插件」筛选完成后台识别后，点「查看识别结果」会重新检查整个目录，磁盘映像也可能重复挂载。 | 刷新目录清单并复用未变化文件的完整检查结果。替换过的文件及目录包重新读取，已移走的项目从结果中移除。「一键识别插件安装包」执行完整重扫。用安装包和压缩包样本复现重复检查，并验证替换文件、目录内部变化和移除项目。 |

本机 macOS 15.5 的 62 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检均与上游一致。通用 ZIP 本轮增加 612 字节（0.015%），相对构建 18 上游增加 16,602 字节（0.402%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 02:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 已存检索恢复产品系列条件 | 在插件库依次点「只看这个系列」和「保存当前检索」，再打开已存检索时，系列限制会丢失。 | 复用厂商与系列的现有标识保存筛选。回归测试以两家厂商的同名系列复现，并核对重开应用后只显示原系列及旧格式检索可读取。原生窗口验证系列暂无匹配项时，仍显示可移除的筛选标记。 |

本机 macOS 15.5 的 63 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 974 字节（0.024%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 03:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 批量停用后可及时停止剩余项目 | 点击「停止后续项目」后，旧流程仍为每个未处理项目发送进度并重写整个批次记录。 | 取消后一次写入剩余项目的状态。以 64 项临时插件样本验证，在第二项开始时取消，进度次数从 64 次降至 2 次，剩余 63 项位于原路径，已停用的一项可从恢复区恢复。 |

本机 macOS 15.5 的 64 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 747 字节（0.018%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 03:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 插件库搜索共用产品系列分组 | 表格、详情已经对整份清单分组，筛选每次又计算同一批系列成员。 | 表格、详情与筛选使用同一份分组。仅在多条目筛选需要分组时，单独调用的筛选流程才会计算分组。回归覆盖跨格式系列、同名不同厂商及预览使用的筛选结果。 |

用本机 Release 构建和 2,000 个合成条目对比。每种条件取九组各 12 次筛选耗时均值的中位数。格式与类型筛选由 12.601 毫秒降至 8.844 毫秒，叠加多条目系列筛选由 13.097 毫秒降至 9.311 毫秒，两组结果数一致。

本机 macOS 15.5 的 64 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮缩小 641 字节（0.015%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 04:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 短版本缺失时显示可读取的版本 | 短版本字段为空白或类型异常时，插件库会跳过构建号，版本列以及按版本检索可能漏掉信息。 | 依次读取短版本、构建号和 VST3 模块版本，跳过空白与非字符串。用 AU 和 VST3 临时样本覆盖优先级、无版本占位以及按构建号检索。 [Apple 短版本](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleshortversionstring) · [Apple 构建号](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleversion) · [Steinberg 模块信息](https://steinbergmedia.github.io/vst3_dev_portal/pages/Technical%2BDocumentation/VST%2BModule%2BArchitecture/ModuleInfo-JSON.html) |

本机 macOS 15.5 的 65 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 569 字节（0.014%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 04:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 类型查询纳入多用途插件 | 在插件库输入 `type:fx` 或 `类型:乐器` 时，旧版会漏掉类型菜单已纳入的多用途插件。 | 搜索与类型菜单共用多用途的分类规则。使用效果器、乐器和多用途 VST3 样本验证中英文类型查询、组合条件与排除条件。 |

本机 macOS 15.5 的 66 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 1,245 字节（0.030%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 05:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 刷新插件库时更新安装日期依据 | 刷新开始后清除了上一轮收据列表，日期列和仅收据日期筛选仍可能采用旧日期索引。 | 同时清理收据日期，在重扫期间使用可用的文件创建时间。收据扫描成功后恢复使用新收据日期。插件库流程测试覆盖刷新前后仅收据筛选及日期回退。 |

本机 macOS 15.5 的 66 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 实测较上一轮增加 2 字节。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 05:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 在整理记录查看归档目录不可用的原因 | 临时用普通文件占用归档路径后，整理记录中的项目显示「当前位置不可用」，具体原因只能在列表页查看。 | 安装包列表与整理记录共用警告入口及详情。原生窗口实测点击「归档文件夹不可用」打开原因，恢复临时归档目录后，点击「撤销本批」成功恢复样本。 |

本机 macOS 15.5 的 66 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮缩小 352 字节（0.008%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 06:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 归档目录移走时说明如何恢复 | 临时移走整个归档文件夹，仍有归档记录的整理记录页只显示「当前位置不可用」。 | 目录缺失且存在待恢复记录时显示「找不到归档文件夹」，详情给出应移回的目录名称。原生窗口验证缺失和路径被普通文件占用两种提示，移回目录后成功撤销。另核对首次使用及全部恢复后的提示状态。 |

本机 macOS 15.5 的 66 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 990 字节（0.024%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 06:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 加快整理记录的可恢复项目判定 | 批次的可恢复计数及详情会为各个项目重复查找归档列表，批次增大时会占用界面线程。 | 扫描一遍当前归档，整理出本批可恢复的项目。计数、详情和撤销按钮复用结果。验证同批部分恢复、目标冲突后重试、文件移走及另一批归档。 |

本机 Release 构建使用两个临时批次共 1,500 项。选中的 1,000 项中有 10 项已恢复、10 项已移出归档，两种实现均得到 980 项可恢复。每种实现取九组各 12 次计算耗时均值的中位数，计数由 32.639 毫秒降至 0.290 毫秒。

本机 macOS 15.5 的 66 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 3,034 字节（0.073%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 07:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少插件库按日期搜索时的日历计算 | 日期查询会为每个插件重新解析同一日期，并重复计算日界。 | 解析查询时生成本地日界，匹配时直接比较时间。回归覆盖中英文日期条件、排除、闰日、无效日期、无日期及午夜边界。 |

本机 Release 构建用 2,000 条合成记录，取九组各 12 次查询耗时均值的中位数。单日查询从 6.669 毫秒降至 0.736 毫秒，范围查询从 11.958 毫秒降至 1.252 毫秒，两种查询分别匹配 200 和 1,200 条。

本机 macOS 15.5 的 67 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 1,942 字节（0.047%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 07:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 粘贴带中文引号的检索可保留完整短语 | `vendor:“Desk Audio”` 和 `厂商:「Desk Audio」` 等查询原先会把带空格的厂商名拆开。 | 识别直双引号、弯双引号和直角引号的配对。回归覆盖厂商字段、短语排除、不同引号嵌套和输入中尚未闭合的短语。 |

本机 macOS 15.5 的 68 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 116 字节（0.003%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 08:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少插件库按厂商搜索的重复解析 | 插件库每检查一项，都重新识别查询中的厂商别名。没有检索词时，也会为每项准备搜索字段。 | 每次解析查询时识别其中的厂商别名，空白搜索跳过字段匹配。对照检查了已知别名、自定义厂商、排除、空白和普通文本检索，逐条匹配结果一致。 |

本机使用优化构建和 2,000 个合成条目，取九组各 16 次查询耗时均值的中位数。已知厂商别名与 VST3 组合查询由 5.847 毫秒降至 4.320 毫秒，自定义厂商查询由 5.617 毫秒降至 2.789 毫秒，排除厂商由 5.737 毫秒降至 3.436 毫秒。

本机 macOS 15.5 的 68 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 394 字节（0.009%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 08:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 替换无法读取的清单基准前先确认 | 用格式不完整的临时 JSON 复现。关闭读取提示后，旧版的「记录当前清单」会直接覆盖原文件。 | 清单对比显示读取错误，可导出当前清单。点击「替换基准…」后需明确确认才会写入。回归覆盖意外写入、错误状态和成功替换，原生窗口实测取消后字节一致、确认后清单可读取。 |

本机 macOS 15.5 的 69 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 4,767 字节（0.115%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 09:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 一键识别提示归档文件夹缺失 | 已归档项目仍有整理记录时，移走归档文件夹后识别结果会显示「识别完成」，用户难以判断检查范围。 | 识别结果和整理记录共用缺失判定。结果页显示「已检查可读取的项目」，提示将归档文件夹移回管理目录。原生窗口验证警告与结果同屏，移回后重扫可识别归档样本，两个过程的归档记录逐字节一致。 |

本机 macOS 15.5 的 70 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 753 字节（0.018%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 09:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 加快插件清单差异计算 | 清单对比会先合并并排序全部路径，即使只有少数插件发生变化。 | 用前后清单已有的路径索引找出变化，再按绝对路径排序差异。回归覆盖重复路径、单字段变更和新增、修改、移除混合时的显示顺序。 |

本机使用优化构建与 2,000 条合成记录，取九组各 16 次对比耗时均值的中位数。无变化从 1.442 毫秒降至 0.926 毫秒，40 处变化从 1.502 毫秒降至 0.951 毫秒，全部 2,000 条有变化从 1.756 毫秒降至 1.544 毫秒。三组输出的路径和顺序逐条对照一致。

本机 macOS 15.5 的 70 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 5,123 字节（0.123%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 10:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 按插件名称查找安装收据 | 厂商收据的包标识可能使用版本代号或套装名称。用收据记录的插件名搜索时，旧版列表没有匹配结果。 | 搜索复用已读取的收据包标识与插件文件名。原生窗口输入带首尾空格、混用大小写的插件名，成功定位带重音符号的样本。包标识检索、已忽略收据和中文文件名也经测试。 |

本机 macOS 15.5 的 71 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过，窄栏预览完整显示「包标识或插件名」。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 597 字节（0.014%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 10:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 收据详情跟随当前搜索结果 | 原生窗口中已有选中收据时，输入无匹配的查询，旧版右侧仍显示上一张收据和「预览 1 项」。 | 搜索筛掉选中收据时清除选择，并沿用详情清理逻辑重置勾选。原生回归检查了选中项仍匹配、无结果、改查另一张收据和旧条目重新出现的流程。 |

本机 macOS 15.5 的 71 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 3,520 字节（0.085%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 11:14 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 归档通知按可恢复文件启用「撤销本次」 | 移走归档文件夹后，旧版的按钮仍可点击，恢复失败会覆盖原来的归档提示。 | 复用当前归档清单中已核对文件身份的批次信息。原生窗口验证目录缺失和同名文件替换时的按钮状态，并通过实际归档和快捷撤销核对恢复后的文件字节。 |

本机 macOS 15.5 的 71 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 1,126 字节（0.027%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 11:44 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少插件库日期菜单的重复计算 | 使用「最近 7 天」「最近 30 天」或「最近 90 天」时，每个插件都会重新计算同一个日期范围。 | 每次筛选计算一次起始和结束时间，逐条匹配时直接比较。回归覆盖两个边界、过期日期、未来日期和无日期，插件库列表也经回归验证。 |

本机使用优化构建与 2,000 条合成日期，取九组各 16 次匹配耗时均值的中位数。「最近 7 天」判定由 0.853 毫秒降至 0.033 毫秒，30 天由 0.872 毫秒降至 0.033 毫秒，90 天由 0.882 毫秒降至 0.035 毫秒。三组分别匹配 98、378 和 1,143 条，逐条匹配结果一致。

本机 macOS 15.5 的 72 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 含相同的 App 文件，双架构签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 1,389 字节（0.033%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 12:15 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 批量整理插件时合并保存分类和收藏 | 每移动一个插件，旧版会重新编码整份分类并排序保存整份收藏。批量恢复也会重复同样的工作。 | 收集成功整理或选中恢复的路径，每类有变化的设置只保存一次。使用 12 个临时插件包核对移动和部分恢复后的路径，并重新创建模型验证保存结果。 |

整理 12 项时，分类和收藏各自的变更通知由 24 次降至 1 次。恢复其中 6 项时，各自由 12 次降至 1 次。重复恢复同一批已完成的项目时，各自由 6 次降至 0 次。

本机 macOS 15.5 的 73 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 2,745 字节（0.066%），PKG 增加 2,338 字节（0.056%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 12:45 定时迭代

核对开发分支、发布记录、GitHub Issues、PR 和公开反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 在恢复区显示无法读取的批次 | 临时使用损坏的批次记录复现。没有可读取的批次时，旧版会显示「恢复区是空的」。 | 复用空状态组件与扫描提示。所有批次都无法读取时显示原因入口，有正常批次时显示无法读取的数量。原生窗口验证了空恢复区、提示明细、恢复正常批次及重新扫描后提示消失。恢复后的临时插件内容和用于核查的损坏记录均通过字节对照。 |

本机 macOS 15.5 的 73 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 4,144 字节（0.099%），PKG 增加 5,105 字节（0.122%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 13:15 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 插件库扫描复用元数据的文件属性 | 读取一份 Info.plist 或 VST3 模块信息前，应用分别查询文件类型和大小。 | 从同一次系统查询取出类型和大小。临时插件回归覆盖正好 4 MiB、超过上限 1 字节、多个元数据来源以及文件与上级目录是符号链接时的版本识别。 |

本机以优化构建扫描同一批 1,500 个合成 AU 和 VST3 插件，交替运行九组，每组各取三次扫描的平均耗时。旧版中位耗时为 404.051 毫秒，新版为 360.718 毫秒，逐组计算的降幅中位数为 10.24%。两版扫描结果的 JSON 逐字节一致。

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮减少 2,067 字节（0.050%），PKG 减少 2,457 字节（0.059%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 13:45 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 同名冲突时说明如何重新恢复 | 暂存插件后在原位放入同名样本。旧版显示英文错误。接着成功恢复同批另一项，仍会弹出先前的冲突。 | 提示原位置已有同名项目，移开后可重试。弹窗按本次所选项目生成，先前的冲突可在恢复区记录中查看。原生窗口验证了同名冲突、单独恢复同批另一项，以及移开重装样本后重试。原暂存样本与重装样本均通过字节对照。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 892 字节（0.021%），PKG 增加 878 字节（0.021%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 14:15 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 用中文全角冒号检索插件字段 | 原生搜索框输入 `格式：CLAP` 后，旧版结果为零，已选中的 CLAP 插件也离开了当前操作范围。 | 引号外的全角冒号复用半角字段语法。原生窗口验证筛选结果和选中插件一致，回归覆盖厂商、类型、日期、路径、排除条件和引号内的全角冒号。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 55 字节，PKG 减少 62 字节。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 14:45 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少字段检索准备的数据 | 检索格式、日期或厂商时，原来每个插件都会先组合搜索普通关键词所需的全部字段。 | 普通关键词或带冒号的原文匹配需要这些字段时才组合一次。回归覆盖格式字段加短语、带冒号的路径、排除条件和混合检索。 |

本机在优化构建中用 2,000 个合成插件交替运行九组，每组各取 16 次查询的平均耗时，旧版和新版各取中位数。格式与版本组合由 3.155 毫秒降至 2.692 毫秒，日期与格式组合由 2.209 毫秒降至 1.733 毫秒，厂商与类型组合由 6.423 毫秒降至 5.969 毫秒。混合检索从 7.043 毫秒降至 6.636 毫秒，普通关键词由 26.219 毫秒变为 26.382 毫秒，带冒号的字面匹配由 23.964 毫秒降至 23.598 毫秒。六组结果逐条一致。

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 319 字节（0.008%），PKG 增加 639 字节（0.015%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 15:15 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少刷新安装包列表时多发的勾选更新 | 首次读取和刷新目录都会重建两份用于勾选的文件索引，并重新发布普通勾选与识别选择。 | 已保存的选择复用一份索引，每类选择的清理结果有变化时再发布。测试了保留普通勾选和识别结果勾选、替换文件重新使用默认勾选值，以及筛选后准确归档。 |

使用 512 个临时安装包通过实际列表模型测量。首次读取的模型状态通知从 7 次降至 5 次，连续五次刷新同一目录也分别从 7 次降至 5 次。替换一个曾手动取消勾选的安装包后，通知从 7 次降至 6 次。替换文件按默认规则勾选，另一项保留手动设置，筛选归档实际只移动了指定的一个安装包。

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮减少 1,385 字节（0.033%），PKG 减少 1,669 字节（0.040%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 15:45 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 从安装包各标签页直接停止后台识别 | 用 12 个临时磁盘映像启动后台识别，切到「整理记录」后，旧版需要再次打开进度窗口才能停止。 | 把现有的「停止识别」入口移到安装包页面顶部。停止期间显示状态并停用重复点击。原生窗口实测从「整理记录」触发停止，任务进入已停止状态，页面仍在整理记录。样本磁盘映像均已卸载。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮减少 5,019 字节（0.120%），PKG 减少 4,957 字节（0.119%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 16:28 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 生成归档清单时先按勾选筛选 | 只勾选少数安装包时，旧版仍先对当前列表的全部安装包排序。 | 表格和归档清单复用筛选与排序规则，生成归档清单时先取勾选项。回归核对排序、名称筛选和勾选身份，实际归档只移动本轮筛选命中的一个临时安装包。 |

本机调试构建以 512 个临时安装包对照，每版九组，每组各取 16 次生成清单的平均耗时，再取中位数。勾选 8 项时由 16.767 毫秒降至 1.294 毫秒，全勾选时由 16.895 毫秒变为 16.313 毫秒。两种勾选场景的归档清单均与表格中的勾选项目逐条同序。

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮减少 694 字节（0.017%），PKG 减少 845 字节（0.020%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 17:24 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 部分插件路径失效时保留停用预览 | 扫描后从临时目录移走一个已选插件，旧版会中止整批预览。 | 在后台逐项核对路径，仍可处理的插件进入原停用预览。跳过项显示路径和原因，找不到插件时提示刷新插件库。回归覆盖部分路径失效和全部路径失效，原生窗口确认预览可打开、跳过项可见，两个临时样本的内容均通过字节核对。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 2,290 字节（0.055%），PKG 增加 1,937 字节（0.046%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 17:54 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 收据勾选随路径保护即时更新 | 临时收据已有勾选项时添加保护，旧版仍显示「预览 1 项」，实际预览已筛除该项。 | 添加保护时使用现有路径判定取消受影响的勾选。验证保护父目录或包内文件时的勾选变化、其他项可预览、全受保护时不生成预览，以及解除保护后可以手动重新选择。原生窗口复测预览数量从 1 更新到 0。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 1,341 字节（0.032%），PKG 增加 1,379 字节（0.033%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 18:24 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 本地安装提前报告同名冲突 | 用临时插件重现重复安装。上一轮会写入临时副本，再显示通用的文件已存在错误。 | 复制前检查目标，遇到现有项目或悬空符号链接时直接显示冲突路径。完成复制时仍由原子重命名检查并发冲突，保留先到达目标的项目。回归测试证实已有插件的内容保持原样，重复安装的目录写入事件从 1 次减为 0 次。 |

以含 128 个资源文件的 4 MiB 临时 VST3 插件测量同名失败路径。每版九组，取每组五次的平均耗时再取中位数，耗时由 14.54 毫秒降至 0.20 毫秒。

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 675 字节（0.016%），PKG 增加 516 字节（0.012%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 18:54 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 将缺少版本号的插件排在版本列表末尾 | 用临时插件清单复现。旧版升序时会把显示「—」的插件放在实际版本号前面，打开已存的升序检索时同样如此。 | 版本升序和降序都将缺少版本号的记录放在末尾。已有版本按数字顺序比较，无版本号的记录按插件名称排列。回归覆盖 2.2 与 2.10、多个未知版本、已存检索恢复顺序，并在原生窗口实际点击版本表头验证两个方向。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮减少 642 字节（0.015%），PKG 减少 548 字节（0.013%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 19:24 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 按可恢复清单撤销归档 | 从同批临时归档移走一个安装包再刷新，记录里已标为「当前位置不可用」，按批撤销仍尝试恢复该项并报告失败。 | 两个批次撤销入口使用已核对的可恢复项目，清单为空时保留当前提示。回归覆盖目标已存在同名文件、已移走的文件和移回后重试。原生窗口实际点击「撤销本次」，核对恢复数量和两个临时样本的文件内容。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮减少 94 字节（0.0023%），PKG 增加 60 字节（0.0014%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 19:54 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 清楚提示无法查看的归档 | 原生窗口中，将临时归档移走或用普通文件占用归档路径时，「已归档」页同时显示「归档为空」、零项结果和目录警告。 | 目录不可访问时，列表区域直接显示现有警告入口并省去结果计数。原生窗口验证两种不可用状态，实际点击警告打开详情，恢复目录后完成撤销，再检查真正空归档的提示。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 2,683 字节（0.0643%），PKG 增加 3,078 字节（0.0738%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 20:42 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 日期检索接受简体中文日期列的写法 | 简体中文的日期列会显示 `2026/4/2`，此前按此写法检索得不到匹配。 | 日期条件接受年在前的斜杠或连字符写法，月份和日期可省略前导零。语法帮助加入示例。回归覆盖精确日期、早于、晚于、排除、当地跨天边界和无效日期，并在原生搜索框输入 `日期：2026/4/2` 核对实际结果。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 123 字节（0.0029%），PKG 增加 322 字节（0.0077%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 21:42 定时迭代

接续上一轮的停用恢复提示改动。核对开发分支、发布记录和仓库反馈，本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 恢复插件时提示无法使用的原目录 | 停用临时插件后移走原目录，或用普通文件占用目录路径，原流程只返回系统错误。 | 核对原目录并在恢复记录中给出路径和重试方法。回归确认暂存插件和占用目标路径的文件内容，原生窗口实际点击「恢复原位」，验证失败提示、放回目录后重试和恢复后的插件内容。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 1,111 字节（0.0266%），PKG 增加 1,319 字节（0.0316%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 22:12 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 在清单对比中显示各类变化数量 | 用临时插件记录基准后，新增两项、移除一项并修改一项。旧页需要从每行的标记数出各类数量。 | 遍历已生成的差异一次，在列表上方显示新增、移除和变更的数量。原生窗口实际记录基准，核对无变化时的提示，以及刷新后显示的 2 项新增、1 项移除和 1 项变更。 |

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名通过，Apple Silicon 和 Rosetta 的只读自检与上一轮一致。通用 ZIP 本轮增加 4,097 字节（0.0981%），PKG 增加 4,362 字节（0.1044%）。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 22:42 定时迭代

核对开发分支、发布记录和仓库反馈。本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 减少 GitHub 兼容性流程的重复发布构建 | 通用打包和 macOS 27 SDK 打包各自编译 Release 版本。两个验证任务还分别执行一次独立的 Release 编译。 | 删除验证矩阵中额外的 Release 命令。解析 YAML 核对本轮只删除该步骤。通用打包、两个系统的测试和签名包只读自检，以及 SDK 27 的原生打包覆盖实际发布入口。 |

最近三次成功运行中，两个验证任务的独立 Release 编译合计分别耗时 217、139 和 167 秒，中位数 167 秒。 [最近一次](https://github.com/simonli41/PluginShelf/actions/runs/46902144428) · [第二次](https://github.com/simonli41/PluginShelf/actions/runs/46895382348) · [第三次](https://github.com/simonli41/PluginShelf/actions/runs/46885708225)

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，双架构 App 签名和只读自检通过。本机重新打包的通用 ZIP 减少 30 字节，PKG 减少 5 字节。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

### 23:42 定时迭代

接续上一轮的 PKG 打包检查。核对开发分支、发布记录和仓库反馈，本轮基于 0.5.0 构建 18 的 `4c9e7d0`。 [上游提交](https://github.com/simonli41/PluginShelf/commit/4c9e7d0f14405df347dbf735d3ad805d95fc089e)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 将通用 PKG 纳入 GitHub 打包验证 | v0.4.7 的发布文件是 PKG。兼容性流程的打包任务验证的是 ZIP。 | 在通用 App 构建后复用现有 PKG 生成脚本。展开 PKG，核对安装位置为 `/Applications`、App 双架构签名通过、文件内容与已打包的 App 一致。实际运行工作流命令，并用安装位置不同的临时 PKG 验证该检查能够报错。 |

本机重跑新增的生成与核对步骤耗时 0.514 秒。 [v0.4.7 发布文件](https://github.com/simonli41/PluginShelf/releases/tag/v0.4.7)

本机 macOS 15.5 的 74 项测试全部通过，包含原生窗口、实时只读扫描与临时样本废纸篓检查。默认并行配置也通过。通用 ZIP 和 PKG 所含 App 文件的校验值一致，Apple Silicon 和 Rosetta 的只读自检通过。本机重新打包的通用 ZIP 增加 14 字节，PKG 减少 5 字节。 [独立分支运行记录](https://github.com/simonli41/PluginShelf/actions?query=branch%3Acodex%2Findependent-iteration)

## 2026-12-07

以独立分支的 52 项记录为起点，合入 PluginShelf 0.5.0 构建 20 的最新开发提交。GitHub 发布目标为原仓库分叉 `wondersus/PluginShelf` 的 `codex/independent-iteration`。 [开发版基线](https://github.com/simonli41/PluginShelf/commit/50a8aeea20d4b055f9f528269410fbb5c64ae6c3)

| 需求 | 来源与用户价值 | 实现与验证 |
| --- | --- | --- |
| 将批量授权和宿主可见性纳入独立分支 | 构建 20 已加入批量授权、宿主插件隐藏与恢复、外接卷和 AUv3 状态处理。 | 复用构建 20 的批次移动和恢复入口，保留独立分支的取消、恢复冲突说明、选中项结果和一次性设置迁移。恢复区同时显示无法读取的批次和 AUv3 状态。用原生窗口验证隐藏、重开及恢复。用构建 18 生成的旧暂存记录验证新版本仍可读取和逐字节恢复。 |
| 重复打包时完整替换 App | 用 `ditto` 覆盖已有 App 会留下旧的资源，导致严格签名验证失败。 | 在输出目录的同一卷内生成签名 App 和 ZIP，整体替换 App，再发布 ZIP。ZIP 发布失败时还原上一份 App。通过实际重复打包与注入 ZIP 发布失败验证两条路径。 |
| 为分支同时生成 ZIP 与 PKG | 已验证的 PKG 也需要能作为工作流产物获取。 | 通用打包作业运行重复打包回归，检查 PKG 安装位置、双架构签名和 App 文件一致性，再分别上传 ZIP 和 PKG。双系统验证继续使用同一通用 ZIP，并在各自系统运行批量授权、临时卷和 Core Audio 测试。 |

本机 macOS 15.5 在 Apple Silicon 下执行 88 项测试并通过，包括原生窗口、真实插件与收据的只读扫描、临时卷和废纸篓。默认并行配置在 Apple Silicon 和 Rosetta 下各执行 82 项并通过。独立 AudioToolbox 宿主在临时自定义目录验证同一 AU 插件可加载、隐藏后不可见、恢复后可加载。图形管理员确认和全局 Core Audio 注册实验各有单独的环境条件。

本机通用 ZIP 为 4,491,167 字节，PKG 为 4,492,337 字节。同机同 SDK 下，对纯构建 20 的包分别增加 49,991 字节（1.13%）和 49,024 字节（1.10%）。应用继续使用系统框架，Swift 包的外部依赖为零。ZIP、PKG 与原始 App 的文件内容一致，两个架构均通过严格签名验证和打包后二进制只读自检。

首次云端运行在 macOS 27 上完成了真实 AU 注册的三个阶段。macOS 15 Intel 的独立宿主能加载样本，但系统注册表在隐藏前未发现用户目录中的样本。Intel 运行机改用系统插件目录，并继续要求系统和独立宿主都验证发现、隐藏和恢复三个阶段。 [首次运行的 Intel 作业](https://github.com/wondersus/PluginShelf/actions/runs/47681154935/job/146183887450)
