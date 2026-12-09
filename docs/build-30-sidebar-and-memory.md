# 构建 30 · 侧栏首响、窗口边界与活跃内存

优化以构建 29 的 `579aa85` 为对照，两个版本均用 `-Osize` 编译。应用版本为 `1.0.0`，本地发布构建号为 `30`。

## 侧栏与布局

AppKit 展开原生侧栏时会先插入分隔线，再开始增加侧栏宽度。第一步只调整活动页在外边距内的位置，保持内容右边缘与窗口对齐。侧栏开始实际移动后，活动页按每次有效宽度重新布局。窗口缩放及减弱动态效果遵循正常布局。

890 点窄窗的原生分栏在展开期间可能暂时保留旧宽度，外层 SwiftUI 容器也可能同时调整位置。活动页用 `NSWindow.contentView` 的边界约束可用宽度，监听原生分栏和外层容器的几何变化。插件库的列表、详情布局跟随可用宽度，搜索栏和表格只在跨过对应的布局断点时切换样式。

验收脚本测量活动页右边缘相对于窗口内容区的位置。构建 29 的窄窗一次展开有 9 次显示回调采样错位，最大错位 99.5 点。只比较活动页和它所在的 SwiftUI 视口会漏掉这类问题。另用 ScreenCaptureKit 逐帧检查合成测试窗口内的详情卡片边距，并抽查右侧标题按钮及底部工具栏。

| 侧栏测试 | 构建 29 | 构建 30 |
| --- | ---: | ---: |
| 展开指令同步处理，中位数 | 18.89 ms | 7.78 ms |
| 点击到展开位移超过 1 点，中位数 | 50.27 ms | 39.29 ms |
| 展开显示回调间隔 P95 | 33.28 ms | 35.14 ms |
| 展开回调间隔超过 1.5 倍刷新间隔 | 19/115 | 18/109 |
| 收起显示回调间隔 P95 | 42.46 ms | 42.29 ms |
| 收起回调间隔超过 1.5 倍刷新间隔 | 22/101 | 21/99 |

两版各执行 8 对开合，按 60 Hz 请求显示回调。构建 30 的 1,019 个窗口边缘采样没有错位。应用级减弱动态效果的独立测试另有 407 个采样，均对齐窗口。测试包含 1,395 点和 890 点窗口、双向切换与 75 毫秒反转。展开首响约快 22%，回调尾部仍有波动。同一构建另录制两轮各宽度的物理画面，共解码 130 帧。每帧详情卡片的右侧间距均为 46 个物理像素，与静止时一致。旧版 890 点窗口的对照录屏有 10 帧把详情卡片裁到窗口边缘。

## 内存

停止切页 700 毫秒后清理隐藏页面。持续切页时，每个隐藏页面按最后访问时间决定何时回收，后台停留超过 5 秒即可释放。一直使用的两个页面因此仍可快速往返，其余页面无需在内存中一起续期。返回已释放的页面时，从数据模型恢复选择和已记录的滚动位置。

插件目录索引内联存储只有一个成员的产品系列。安装包的深度识别状态与识别结果共用同一条缓存记录。此前试验中的隐藏页面立即卸载和动画期间缩放活动页增加了内存或显示回调延迟，已从交付代码撤掉。

| 物理内存采样 | 构建 29 | 构建 30 |
| --- | ---: | ---: |
| 首次显示插件库 | 56.22 MiB | 57.95 MiB |
| 五个页面快速切换后 | 116.50 MiB | 117.25 MiB |
| 五页测试结束，空闲 8 秒 | 93.11 MiB | 94.59 MiB |
| 持续双页往返 50 次后 | 115.33 MiB | 100.70 MiB |
| 双页往返后的隐藏表格 | 4 | 1 |
| 双页往返就绪延迟 P95 | 17.52 ms | 16.60 ms |

双页持续切换样本减少约 12.7%。两版的 50 次切换均在下一次输入前显示目标表格。首屏、五页测试和空闲样本仍在 0.75–1.73 MiB 范围内略高于对照，节省主要来自长期不用的页面及时卸载。

## 功能回归与发包

Release 测试执行并通过 92 项，11 项需要单独启用的用例跳过。覆盖原生侧栏选中、切页后滚动位置恢复、减弱动态效果、安装包识别与归档、本机只读扫描、临时卷和废纸篓样本。通用 ZIP 和 PKG 的 App 内容一致，Apple Silicon 与 Intel 切片均通过签名及只读运行检查。

原生窗口持续测试 60 秒，完成 653 次操作及 10 次合成插件暂存恢复校验。预热时物理内存 75.28 MiB，峰值 77.42 MiB。操作延迟 P95 为 76.75 毫秒，这个混合样本包含持续切页、窗口调整和文件恢复等待。

## 复测命令

```sh
python3 scripts/navigation-benchmark.py --sidebar-reveal --require-matched-edges \
  --rounds 8 --output dist/validation/build-30/sidebar-candidate.json

python3 scripts/navigation-benchmark.py --sidebar-reveal --reduce-motion --require-matched-edges \
  --rounds 2 --output dist/validation/build-30/reduced-candidate.json

PLUGIN_SHELF_MEMORY_IDLE_SECONDS=8 python3 scripts/navigation-benchmark.py \
  --rounds 3 --output dist/validation/build-30/memory-candidate.json

PLUGIN_SHELF_MEMORY_IDLE_SECONDS=8 PLUGIN_SHELF_MEMORY_ALTERNATE=1 \
  python3 scripts/navigation-benchmark.py --rounds 1 \
  --output dist/validation/build-30/memory-alternate-candidate.json

PLUGIN_SHELF_NATIVE_UI=1 PLUGIN_SHELF_LIVE_READ=1 \
  PLUGIN_SHELF_TEST_TRASH=1 PLUGIN_SHELF_TEST_HOST_VOLUME=1 \
  swift test -c release -Xswiftc -Osize --disable-xctest --no-parallel

python3 scripts/native-soak.py --skip-build --seconds 60 \
  --output dist/validation/build-30/native-soak.log
```

使用 `--source` 可指定独立的对照源码工作区。回调间隔反映主线程处理显示回调的节奏。物理内存使用 `task_info` 的 `phys_footprint`。测试使用合成插件、安装包、安装收据与恢复样本。
