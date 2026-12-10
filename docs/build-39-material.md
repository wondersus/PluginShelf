# 构建 39 · Material 3 界面细化

构建 38 的源码以 `pluginshelf-build-38` 为版本基线。已在本机另存只读 Git bundle、签名 ZIP 和 PKG、校验值、调试符号与验收样本。构建 39 沿用 PluginShelf 的品牌配色和 macOS 的窗口、菜单、表格与快捷键。

| 依据 | 在 PluginShelf 中的应用 |
| --- | --- |
| [Material 3 Expressive 研究](https://design.google/library/expressive-material-design-google-research) · [按钮等级](https://m3.material.io/components/buttons/overview) | 让当前可执行的主要动作更醒目。安装包识别可在多个标签中使用，因此用次强调色阶。归档沿用主要动作的实色。 |
| [颜色角色](https://m3.material.io/styles/color/the-color-system/) · [弹层规格](https://m3.material.io/components/dialogs/specs) | 弹层内容使用高一阶的表面色。搜索边界和描边按钮使用更清晰的轮廓色，格式标记用成对的容器色与文字色。 |
| [AndroidX 的 Material 3 状态层](https://android.googlesource.com/platform/frameworks/support.git/%2B/HEAD/compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/tokens/StateLayerTokens.kt) · [Material 动效](https://m3.material.io/styles/motion/overview/how-it-works) | 普通按钮和分组选项共用 8% 悬停、10% 按下的色层强度。沿用已有过渡时序和系统减弱动态效果设置。 |
| [排版角色](https://m3.material.io/styles/typography/applying-type) · [桌面界面](https://m3.material.io/foundations/desktop) · [列表与详情布局](https://developer.android.com/develop/ui/compose/layouts/adaptive/canonical-layouts) | 让窄窗优先保留目录操作按钮和详情字段名。路径中间省略，详情长值换行，完整路径仍可通过帮助查看。 |
| [Apple 原生材质指南](https://developer.apple.com/design/human-interface-guidelines/materials) · [Apple 辅助功能测试](https://developer.apple.com/documentation/accessibility/testing-system-accessibility-features-in-your-app) · [WCAG 非文字对比度](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast.html) | 侧栏用小标记区分选中页的实际键盘焦点。定量检查文字与其实际背景的对比度，以及用于辨认控件的边界。 |

增强了现有 sRGB 对比度测试。浅色、深色及增强对比度的搜索边界、焦点和描边按钮要求至少 3∶1，弹层正文、次要文字和搜索提示要求至少 4.5∶1。原生测试用合成项目覆盖键盘、筛选、宽窄窗和文件操作。

在 macOS 27.2.1、SDK 26.5 上完成 Release 回归，108 项通过，14 项按条件跳过。其中包含系统文件选择面板的安装包工作流单独运行并通过。对照了 890 点安装包窄窗、插件库宽窄窗、浅色、深色、增强对比度及识别弹层。通用 ZIP 与 PKG 的签名应用内容一致，两种架构均通过只读自检。日志和预览位于 `dist/verification/build39/`。
