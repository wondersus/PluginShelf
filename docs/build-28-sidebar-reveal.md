# 构建 28 · 侧栏展开和收起

在 macOS 15.5 上记录系统侧栏按钮的实际过渡。原生分隔视图每次展开或收起会在约 215 ms 内连续给出十几种详情宽度。原实现把每个宽度写入 SwiftUI 主页面，使工具条、表格和详情反复排版。

`ShelfPageViewport` 仅在系统侧栏的 `isCollapsed` 目标发生变化时维持一个较宽的活动页布局。AppKit 继续调整侧栏和视口，视口裁剪活动页的可见部分。侧栏达到目标时，活动页使用准确定稿宽度。预期尺寸变化时有短时限，窗口交互缩放与「减弱动态效果」会直接提交尺寸。

原生插件库表格的单行标签复用高度、基线和字体高度测量。内容、字体、有效外观或窗口的像素比例变动时重新测量。安装包列表和插件库紧凑模式继续按最终内容尺寸决定。

版本字段保留 1.0.0，构建号提高至 28。`v1.0.0` 正式标签是构建 27。本轮的构建 28 用于本地测试和开发迁移。

## 同机对照

在 Apple M4 Pro、macOS 15.5 的原生测试窗口里加载 3,600 条合成插件，调用系统 `NSSplitViewController.toggleSidebar`，两版分别测量 8 次展开和 8 次收起。显示回调请求为 60 Hz。

| 指标 | 构建 27 | 构建 28 |
| --- | ---: | ---: |
| 展开首次可见位移中位数 | 50.35 ms | 21.68 ms |
| 展开显示回调间隔 P95 | 34.04 ms | 27.92 ms |
| 展开超过 1.5 个刷新间隔的回调 | 13/118 | 7/124 |
| 收起显示回调间隔 P95 | 32.49 ms | 27.57 ms |
| 单次切换的不同主内容布局宽度中位数 | 14 | 2 |

两版最终侧栏宽度都是 198 点。收起首次可见位移中位数为 36.40 → 38.57 ms。显示回调间隔和实际显示设备帧率是不同指标。本机验证包括 890 点窗口、75 ms 快速反向切换、主页面选择及搜索焦点。用 SwiftUI 测试环境覆盖模拟了「减弱动态效果」，系统辅助功能设置未改。

```sh
python3 scripts/navigation-benchmark.py --sidebar-reveal --rounds 8 --output dist/validation/sidebar-reveal/open-close.json
python3 scripts/navigation-benchmark.py --sidebar-reveal --reduce-motion --rounds 2 --output dist/validation/sidebar-reveal/reduce-motion.json
```

在同一电脑用 `--source` 指向构建 27 的独立工作树可复跑对照。正式验收的原始分布在 `dist/validation/sidebar-reveal/baseline.json` 和 `candidate.json`。
