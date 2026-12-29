# 07 · 性能实验室

[手册目录](README.md) · [界面实现](interface.md) · [原始样本](data/) · [测试与发行](testing.md)

性能问题首先是描述问题的方式。一次搜索中，拆分查询、生成匹配结果、主线程更新表格、合成下一帧发生在不同阶段。把查询从 5 毫秒降到半毫秒，并不能保证输入事件到屏幕显示也缩短十倍。这里保留测量方法、能再次计算的原始数据、改进的范围以及退步的项目，便于下一位维护者决定先改哪一层。

## 一、先选择能够回答问题的探针

| 想回答什么 | 工作负载和输出 | 入口 |
| --- | --- | --- |
| 搜索、排序、收藏和生成列表到底花多久 | Swift 测试产生独立的纳秒样本与校验值 | [benchmark.py](../../scripts/benchmark.py)、[PerformanceTests](../../Tests/PluginShelfTests/PerformanceTests.swift) |
| 真正访问磁盘、收据、压缩包会怎样 | 合成文件、目录、PKG、ZIP 和冷暖检查 | [LibraryPerformanceTests](../../Tests/RackCoreTests/LibraryPerformanceTests.swift)、[RecognitionPerformanceTests](../../Tests/PluginShelfTests/RecognitionPerformanceTests.swift)、[ReceiptPerformanceTests](../../Tests/RackCoreTests/ReceiptPerformanceTests.swift) |
| 点击后可见列表什么时候准备好 | 点击分发、就绪、回调间隔、内存、未就绪次数 | [navigation-benchmark.py](../../scripts/navigation-benchmark.py)、[NavigationBenchmark](../../Tests/Support/NavigationBenchmark.swift) |
| 侧栏开合时边缘是否跟上 | 原生分隔线与内容边界的几何采样 | [SidebarRevealBenchmark](../../Tests/Support/SidebarRevealBenchmark.swift) |
| 连续操作后是否还能恢复文件 | 多页面、查询、勾选、窗口尺寸、外观与合成恢复场景 | [native-soak.py](../../scripts/native-soak.py)、[NativeSoak](../../Tests/Support/NativeSoak.swift) |
| 格式条的合成改动是否减轻 CPU 负担 | 七个选项，固定的近跳、远跳和反向操作 | [ChoiceBenchmark](../../Tests/Support/ChoiceBenchmark.swift) |
| 大库多种排序与搜索会占多少物理内存 | 三万条元数据，六次排序，八个查询，分阶段取值 | [LargeCatalog](../../Tests/Support/LargeCatalog.swift) |

### 最小复现命令

先复算历史数据，不需要编译，也不会动用户文件。

```sh
python3 scripts/benchmark.py compare docs/handbook/data/before.json docs/handbook/data/after.json
```

要在自己的 Mac 上建立一组新的样本，按问题选择命令。创建新的输出子目录，避免把新结果写到保留的历史基准里。窗口实验需要图形登录会话，保持窗口可见，不要在取样过程中更换屏幕或操作测试窗口。

```sh
mkdir -p dist/verification
out="$(mktemp -d "$PWD/dist/verification/bench.XXXXXX")"
python3 scripts/benchmark.py run "$out/catalog" --suite catalog
# 需要完整指标和原生窗口时使用这一条
python3 scripts/benchmark.py run "$out/all" --ui
# 切页、短暂停留和真实开合分别取数
python3 scripts/navigation-benchmark.py --rounds 3 --output "$out/navigation.json"
python3 scripts/navigation-benchmark.py --rounds 1 --dwell --output "$out/dwell.json"
python3 scripts/navigation-benchmark.py --sidebar-reveal --rounds 8 --require-matched-edges --output "$out/reveal.json"
python3 scripts/native-soak.py --seconds 30 --output "$out/soak.log"
```

`benchmark.py run` 需要带 Git 历史的检出才能读取提交信息，结果在指定目录的 `benchmark.json` 和 `benchmark.log`。只下载源码 ZIP 时可以运行离线复算和下面两个小探针。输出会记录机器环境，公开前先去除绝对路径与可识别信息。已有本次源代码对应的 Release 测试对象时，支持 `--skip-build` 的探针可以复用它们。切换分支、SDK、优化等级或改完源文件后先重新编译。旧对象也可能成功链接，最难察觉的问题就是“测到了上一个版本”。

新加入仓库的两个小探针通过 [run-probe.sh](../../scripts/run-probe.sh) 链接已有 Release 测试对象。只依赖本地模块、系统库和 Swift 工具链。探针的临时可执行程序在结束后由脚本清理。已有符合条件的测试构建时可从第二行开始。

```sh
scripts/swift-project.sh test -c release -Xswiftc -Osize --disable-xctest --no-parallel
scripts/run-probe.sh catalog
scripts/run-probe.sh choices
```

## 二、数据的来历与计算

[before.json](data/before.json) 和 [after.json](data/after.json) 来自构建 49 开发期间保留的同机对照，分别为 matched-before 和 final 采样。原记录的基准提交都是 `e3b6007e6a156ea515fdecf68293ba8bc96ebced`，两边的 `dirty` 都为 true。它们描述同一开发过程中的两个工作树状态，无法仅靠签出这一个提交重建当时的两份源码。可以复算数值和工作量，也可以在有记录的相邻版本之间重新设计同机对照。请勿把表格标成构建 49 对 50 的测量。

两次记录均为 arm64、macOS 27.2.1、SDK 26.5、Apple Swift 6.4.2，设备匿名代号相同。仅保留测量所需的数据。`ns` 保留原顺序，单位是纳秒。`checksum` 使用十进制字符串存储，避免部分 JavaScript 读取器将大整数舍入。新跑的 benchmark 脚本写出的是整数。比较历史文件和新文件时应先把两边的校验值规范为十进制字符串，或用支持任意精度整数的读取器。

1. 首先比较指标键集合。现有 compare 只输出两边共有的指标，单边少采一个指标容易被忽略。
2. 对每个指标分别排序，样本数为 n。中位数按中间值计算，偶数个就取中间两个的平均。P95 取第 `ceil(n × 0.95)` 个元素，从 1 开始计数。纳秒除以一百万得到毫秒。
3. 变化率为 `(之后中位数 / 之前中位数 − 1) × 100%`。负数表示用时缩短。表格保留四位小数，百分比按未舍入数计算。
4. 对比结果校验值。这些值随探针计算方式而异，例如结果数量、内容或次序的累积值。相同能排除一部分跳过工作的问题，不能证明每条数据都完全正确。仍要看功能断言和典型输入的逐行输出。

下面的独立复算只需要 Python 标准库，对全部 28 组做集合、样本数、分位和校验值检查。少量样本时 P95 可能就是最大值，单个离群观测影响很大。

```python
import json, math, statistics
from pathlib import Path

folder = Path("docs/handbook/data")
a, b = (json.loads((folder / name).read_text())["measurements"]
        for name in ("before.json", "after.json"))
assert a.keys() == b.keys()
for metric, row in a.items():
    assert int(row["checksum"]) == int(b[metric]["checksum"]), metric
    for result in (row, b[metric]):
        samples = sorted(result["ns"])
        assert len(samples) == result["samples"]
        p95 = samples[math.ceil(0.95 * len(samples)) - 1]
        assert statistics.median(samples) / 1e6 == result["median_ms"]
        assert p95 / 1e6 == result["p95_ms"]
print(len(a), "组指标完成复算")
```

### 全部对照

| 指标 | 样本数 前/后 | 中位数 前→后 ms | 变化 | P95 前→后 ms | 两边校验值 |
| --- | ---: | ---: | ---: | ---: | ---: |
| catalog.query-terms.3600 | 21/21 | 5.1151 → 0.6330 | -87.6% | 9.4366 → 3.6961 | 26647 |
| catalog.selection-refresh.3600 | 21/21 | 0.0005 → 0.0005 | +8.4% | 0.0011 → 0.0009 | 75600 |
| catalog.typing.3600 | 21/21 | 5.5201 → 0.4725 | -91.4% | 11.3102 → 3.7200 | 26647 |
| catalog.header-sort.3600 | 21/21 | 0.7808 → 0.0030 | -99.6% | 98.3872 → 0.2992 | 75600 |
| catalog.favorite-refresh.3600 | 11/11 | 132.4097 → 0.8718 | -99.3% | 133.3533 → 0.9558 | 11 |
| catalog.typing.300 | 21/21 | 0.4738 → 0.0477 | -89.9% | 0.7986 → 0.3011 | 1565 |
| catalog.index-rebuild.3600 | 11/11 | 31.9514 → 24.4879 | -23.4% | 60.7587 → 24.9312 | 39600 |
| catalog.repeated-product.3600 | 5/5 | 31.4730 → 21.6075 | -31.3% | 31.5411 → 22.2459 | 18000 |
| snapshots.compare.12000 | 21/21 | 5.5598 → 2.8746 | -48.3% | 6.0502 → 3.3671 | 5040 |
| disk.plugin-scan.720 | 11/11 | 48.2297 → 45.0547 | -6.6% | 49.1551 → 54.4769 | 7920 |
| disk.host-preview.720 | 11/11 | 28.6486 → 28.5921 | -0.2% | 29.2940 → 29.4462 | 7920 |
| disk.stage.180 | 8/8 | 73.1465 → 74.3933 | +1.7% | 122.5826 → 78.6417 | 1620 |
| disk.restore.180 | 8/8 | 73.4448 → 73.3324 | -0.2% | 121.3742 → 85.7408 | 1620 |
| installers.name-evidence.1500 | 11/11 | 57.6288 → 35.6865 | -38.1% | 74.8553 → 36.0616 | 6600 |
| installers.row-inspections.1500 | 11/11 | 20.8227 → 1.0408 | -95.0% | 25.1064 → 1.1523 | 6600 |
| installers.selection-refresh.1500 | 21/21 | 0.0780 → 0.0769 | -1.4% | 0.0783 → 0.0817 | 63000 |
| installers.typing.1500 | 21/21 | 1.8922 → 1.7982 | -5.0% | 3.8554 → 3.0861 | 6750 |
| installers.toggle-all.1500 | 21/21 | 2.3080 → 1.3772 | -40.3% | 3.3961 → 2.2818 | 16500 |
| recognition.file-batch.72 | 5/5 | 14.5543 → 13.7498 | -5.5% | 15.9518 → 15.1826 | 540 |
| window.selection.3600 | 16/16 | 8.0552 → 9.0211 | +12.0% | 13.9325 → 15.2101 | 16 |
| window.typing.3600 | 16/16 | 23.8388 → 11.7781 | -50.6% | 66.5253 → 66.5832 | 16 |
| window.scroll.3600 | 16/16 | 12.4702 → 12.5015 | +0.3% | 15.1766 → 28.8216 | 16 |
| window.receipt-progress.3600 | 16/16 | 0.0684 → 0.0760 | +11.1% | 0.1020 → 0.1892 | 16 |
| window.inactive-installer-update.3600 | 16/16 | 0.7337 → 1.6099 | +119.4% | 0.8271 → 1.9295 | 16 |
| window.installers-selection.1500 | 16/16 | 13.6590 → 13.4948 | -1.2% | 14.7781 → 15.1442 | 16 |
| window.installers-scroll.1500 | 16/16 | 25.7033 → 24.6019 | -4.3% | 27.8860 → 32.1793 | 16 |
| recognition.pkg-zip.36 | 5/5 | 140.1811 → 135.9840 | -3.0% | 144.0945 → 137.2632 | 180 |
| recognition.repeated-pkg-zip.36 | 5/5 | 1.9194 → 1.0649 | -44.5% | 1.9790 → 1.1358 | 180 |

## 三、从结果追到代码

### 目录计算

一次收藏切换只改变有限的行。若为此重新读取元数据、重新生成搜索文本、再次比较所有厂商名，成本会与整个库存一起增长。把 [目录数据](../../Sources/RackCore/Catalog.swift)、[展示顺序与筛选](../../Sources/PluginShelf/CatalogModel.swift)、[模型刷新](../../Sources/PluginShelf/Model.swift) 分开后，可以保留未改变的展示数据，对受影响的字段更新，并只在相关的排序和筛选规则要求时重算。收藏影响“只看收藏”，收据日期影响日期排序，分类覆盖可能同时影响文本搜索和分组。缓存有效性要按这些实际依赖定义。

历史的 3,600 条收藏刷新中位数从 132.410 毫秒降到 0.872 毫秒。输入查询从 5.520 降到 0.472 毫秒，整个窗口输入中位数却是 23.839 降到 11.778 毫秒。后者还要更新选择、表格和布局。表头排序几微秒的结果很大程度反映已准备好顺序的复用。单独看 index-rebuild 和 repeated-product 才能知道冷构建量级。测试缓存时至少要各做一次首次构造、完全相同输入、仅一个字段变化、切换规则后再返回。

### 真实窗口的反例

窗口输入的 P95 仍在约 66.5 毫秒。3,600 行选择中位数从 8.055 升到 9.021 毫秒，滚动 P95 从 15.177 升到 28.822 毫秒，后台安装包更新触发的窗口工作中位数从 0.734 升到 1.610 毫秒。这些数据提示下一次要分开观察首次布局、可见行更新、过期视图的订阅、选择回写和内存回收。当前记录不能证明是其中某一个原因。不要根据一个微基准决定把所有更新都搬到另一个线程。

### 磁盘与压缩包

720 项实际扫描的中位数改善约 6.6%，P95 却变长。180 项暂存中位数从 73.146 变为 74.393 毫秒。移动过程需要查身份、写清单和处理冲突，不能用去掉写入或跳过检查换取更好看的数字。遇到慢磁盘时记录文件数、层级、是否同一卷、缓存是否预热和每批持久化次数。比较量级相似的实验再判断。

36 项 PKG 和 ZIP 的首次识别与重复识别属于两种工作量。首次要读证据、检查边界与解析元数据，重复时若对象身份及相关输入仍然相同，可以复用结果。修改同名文件、替换目录或改变选项后，应检查结果是否重新生成。缓存失效测试和识别准确率必须与命中速度一起看。

## 四、分段动画的两次独立对照

[choices.csv](data/choices.csv) 记录了两个阶段的 before 与 after。`track` 对应分段绘制路径的改动，`hover` 对应后续悬停轮廓调整前后。每个阶段的每一侧有两次 60 毫秒间隔和两次 200 毫秒间隔。每侧合计 192 个操作，选择下标累积校验值均为 492。两阶段的起点不同，不能把节省百分比直接相加。

| 开发阶段 | CPU 合计 前→后 | 用时变化 | 能支持的判断 |
| --- | ---: | ---: | --- |
| track | 5084.518 → 2125.705 ms | −58.19% | 这组切换中绘制路径调整后 CPU 时间较低，前组的两轮差异明显 |
| hover | 1565.091 → 1469.940 ms | −6.08% | 悬停轮廓调整后该切换序列没有表现出更高的 CPU 合计 |

程序创建 540 × 92 点深色窗口，装入同一个 `ShelfAdaptiveChoices`。先以 40 毫秒间隔走一轮预热，再使用同一条 16 步序列。短间隔重复四轮，长间隔两轮。每步更新绑定、强制布局、刷新事务，再等待下一次输入。`clock()` 量进程 CPU 时间，`CACurrentMediaTime()` 计算墙钟和分发耗时。此探针的 P50 用排序后从零开始的 `n / 2` 整数下标，P95 用 `n × 95 / 100` 的整数下标，和上面的 Python 统计口径有细小差异。

探针没有真的移动指针，也没有测 GPU 的帧呈现或整机功耗。hover 这一组意味着“修改悬停代码后用同一切换序列检查开销”。要证明鼠标命中时轮廓正确，还要检查 [MotionTests](../../Tests/PluginShelfTests/MotionTests.swift) 中的悬停路径断言。若要评价输入跟手程度，保留分发数据之外还需要实际可见状态与显示回调。

```python
import csv
from collections import defaultdict
from pathlib import Path

totals = defaultdict(lambda: [0, 0, 0.0])
with Path("docs/handbook/data/choices.csv").open(newline="") as source:
    for row in csv.DictReader(source):
        entry = totals[row["experiment"], row["variant"]]
        entry[0] += int(row["samples"])
        entry[1] += int(row["checksum"])
        entry[2] += float(row["cpu_ms"])
for key, (count, checksum, cpu_ms) in totals.items():
    assert (count, checksum) == (192, 492)
    print(key, round(cpu_ms, 3))
```

## 五、侧栏的速度与内存交换

[构建 42 的实测记录](../build-42-sidebar-navigation.md) 给出了一个能同时看见收益与代价的例子。相隔 1.15 秒的八次点击，构建 41 会在上一次切换停顿 700 毫秒后卸载隐藏页面。构建 42 多保留最近一页，约 5 秒后再回收。就绪中位数 116.68 降至 27.80 毫秒，回调间隔 P95 从 124.99 降到 39.38 毫秒，两边都完成 8/8。回到已经回收的页面仍有一次需要 136.78 毫秒。另一组空闲第八秒的物理内存从 86.75 增至 93.61 MiB。缓存确实有成本。

判断下一次改动是否值得，应同时取首次、慢切、快切、停留、内存压力和重建后的选区。若把保留时间无限延长，短时切换指标可能更好，但大型列表常驻成本也会升高。若立即丢弃所有宿主，读一个文件详情再返回就可能重复创建整张表。两种行为都要用真实用户的停留间隔来约束。

## 六、构建 50 的单次观察

[build-50.json](data/build-50.json) 是 macOS 27.3、SDK 26.5、arm64 上针对 `df960db` 应用代码的独立摘要。新探针源码随手册补齐。这里没有同环境上一版的配对样本，因此只作为将来复测的参照。

### 点击到目标列表可见

本次窗口记录 1280 × 772，请求 60 Hz，显示间隔中位数约 16.67 毫秒。三轮导航。`dispatch_ms` 衡量输入分发。`ready_ms` 要等显示回调能确认目标表格已经有可见内容。`callback_gap_ms` 取输入后 250 毫秒观察窗口相交的相邻回调间隔，超过刷新周期的 1.5 倍计入延迟。回调之间有间隙，不能据此直接断言屏幕实际丢失多少帧。

| 场景 | 下次操作前就绪 | 分发中位数 ms | 就绪中位数 ms | 就绪 P95 ms | 回调间隔 P95 ms | 延迟间隔 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 首次进入 | 5/5 | 4.29 | 138.37 | 378.33 | 191.67 | 8/31 |
| 稳定往返 | 30/30 | 6.63 | 21.64 | 30.21 | 24.98 | 22/463 |
| 快速连续切换 | 30/30 | 3.04 | 16.47 | 27.01 | 29.53 | 18/110 |

首次只有五次观察，P95 等于这组最大值。首次进入仍有明显延迟，不能用连续切换的中位数代表启动体验。导航开始和结束时记录 117,540,112 与 148,850,008 字节物理内存。终点可能仍有刚访问的页面，应另取空闲阶段与多轮趋势判断是否持续增长。

### 大库和控件

三万条合成插件包含六种格式，名称中有中英文、组合重音字符和大小写变化。按名称、厂商、格式、版本、系列和时间各排序一次。八条查询覆盖重音折叠、全角、结构化和清除。每轮排序把路径 UTF-8 字节累积到一个 64 位值，查询再累积结果数量。校验值为 `10099563538710240135`。夹具、初始列表、六次排序、查询后对应进程物理内存分别为 14,959,120、34,275,856、37,487,120、37,749,264 字节。实验故意延长初始列表寿命，所以这里包含它与排序结果共存的开销。

单次格式切换探针中，60 毫秒间隔 64 次操作记录 364.735 毫秒 CPU 时间，校验 164。200 毫秒间隔 32 次记录 327.078 毫秒 CPU 时间，校验 82。不要直接对比历史四轮的加总时间。

### 持续操作

30 秒里完成 345 个操作循环和 5 次恢复检查，动作 P95 约 66.63 毫秒。脚本在操作之间有休眠间隔，动作耗时不等于帧时间。内存每约 30 秒采样，只有一条进度样本，暖机、已采样峰值和末值同为 98,124,952 字节。短时检查只说明这一段流程能完成。要判断长时间是否稳定，需要更长的观察、多次空闲窗口和具体分配栈。即使采样值相同也可能错过瞬间峰值。

## 七、体积实验如何保证不裁掉功能

[构建脚本](../../scripts/build-app.sh) 使用发布配置和 `-Osize`。构建 59 起，SwiftPM 支持 `--experimental-lto-mode` 时，打包额外启用全模块链接时优化并关闭调试信息生成。未提供该选项的工具链和日常测试仍使用原编译方式。脚本控制导出符号与剥离调试信息，合并两个处理器切片，准备图标、资源和签名，再用 ditto 生成 ZIP。[安装包脚本](../../scripts/build-installer-pkg.py) 生成 PKG。压缩后的下载体积、解压后 App 占用、运行时物理内存是三种不同的测量。构建 50 的 ZIP 为 3,360,604 字节，PKG 为 2,422,763 字节，二者包含相同的应用内容。

要判断某次减小体积是否可接受，先确认 arm64 与 x86_64 都在，两个切片最低版本相同，许可文件、资源、图标和 Info.plist 齐全。再展开两份产物逐文件比对、核对签名、自检和业务回归。少了一个切片、漏拷一个资源或把手册塞进运行时资源，都可能改变包体大小。开发资料跟随源码发布，让只想安装程序的人不必下载完整开发包。

## 八、下一轮对照该记录什么

保存两端完整提交号、是否有未提交更改、测试夹具版本、系统与 SDK、物理机器代号、编译参数、窗口与刷新率、是否连接外屏、样本顺序、预热和空闲条件。优先交错运行 A、B、B、A，减少机器逐渐升温和文件缓存预热带来的偏差。保留所有结果再决定是否需要扩大样本，先检查校验值，再看中位数、长尾和最差样本。交付报告必须写出没有改善的指标和缺少的验证条件。
