# PluginShelf 产品官网

本目录与 macOS 工程独立。页面以静态 HTML、CSS 和原生 JavaScript 交付。只发布 `dist/` 的内容。安装包由 [GitHub Releases](https://github.com/wondersus/PluginShelf/releases) 提供，站点不托管安装包、插件文件或应用源码。

## 开发与构建

使用 Node.js 22 及以上、npm 和本地 Chrome。在本目录执行以下命令。构建时会使用 Chrome 渲染 1200 × 630 的分享图。默认读取 macOS 的 Chrome，其他位置可为单次命令传入 `CHROME_PATH`。

```sh
npm ci
npm test
npm run build
npm run preview
```

本地预览地址为 http://127.0.0.1:4173/ 。首次部署可使用相对路径。取得正式域名后，下一次构建传入以 HTTPS 开头的站点根地址 `SITE_URL`，生成绝对规范网址与 Open Graph 链接。需要 GitHub CLI 读取正式版时使用 `npm run build -- --github`。离线使用 `npm run build -- --offline`。

- `src/page.mjs` 维护导航、产品说明、四个正式版场景、2.0 开发预览、常见问题和下载区。正式发布 2.0 时同步核对预览文案、Resources/Info.plist、结构化元数据和签名说明。
- `src/style.css` 管理与应用相呼应的浅雾蓝和深海蓝色调、排版、断点和运动。`src/app.js` 控制网站外观、图片预览、功能切换和在线版本检查。首屏截图可通过点击、拖动和左右方向键切换，独立于网站外观。
- `assets/` 存放产品截图、原版图标、精简本地字体和许可。正式版截图来自构建 50 的合成插件与安装包用例，`installers.webp` 展示构建 56 在 macOS 27 上的 ISO 分类与归档后的液态玻璃提示条。分类选中状态由滑块标识，文件列表仍保留勾选框。更新时可从 `Tests/PluginShelfTests/WorkflowTests.swift` 和 `InstallerManagementTests.swift` 的预览输出选取，检查每张图的路径和文件名，再以原比例输出 WebP。小图供窄屏使用。
- `tools/build.mjs` 复制明确列出的文件，在干净输出目录构建。发布前复核文件列表，避免遗留文件随站点上传。`tools/release.mjs` 同时供构建和客户端使用。
- `reports/` 和 `.work/` 分别保留本机测评和中间文件，均不部署。部署目录无需开发依赖、脚本源文件、Git 历史、服务器或密钥。

## 发布新版本

构建阶段从固定仓库的 latest 接口获取正式版本，或通过本机已登录的 gh 读取公开元数据。浏览器无须凭据。已核实版本的前六小时使用静态值，之后在页面加载完成时取最新元数据，成功结果本地缓存一小时。只更新版本号、两个下载地址、体积和摘要清单链接。遇到断网、限流或响应不完整时仍使用构建时版本。

更新下载前检查正式标签、资产名称、数量、状态、大小及完整下载地址。变更发行命名、增加附件或变更系统要求时先调整解析器和测试。每次发布后建议同步 `fallback` 到已验证版本，再重建并复核下载。即便客户端成功同步，搜索引擎和离线访问仍以生成的 HTML 为准。

[TRAE 产物部署说明](https://docs.trae.cn/ide_deploy-artifacts?lang=zh) 支持静态网站。仅将生成后的 dist 目录用作工作区，选择「我的站点」，核对站点名称和当前计费条件。更新已存在的站点需先获维护者明确批准。托管限免和模型对话额度分开计算。

## 浏览器验收

```sh
npm run audit:ui -- http://127.0.0.1:4173/ reports/local
node tools/interactions.mjs http://127.0.0.1:4173/
npx --no-install lighthouse http://127.0.0.1:4173/ --chrome-flags="--headless=new" --output=json --output-path=./reports/local.json
```

将示例地址换成生产网址即可复核。截图脚本以七组视口分别跑浅色和深色，包含首屏、长页面、资源加载、横向溢出、控制台及两档 axe 自动检查。交互检查包括移动导航、主题记忆、键盘、截图预览、FAQ、下载入口和减少动态效果。另需核对实际安装包内容与发行清单。Lighthouse 分数随网络和机器状态波动。

## 设计与授权

[Google Design 的 Material 3 Expressive 研究](https://design.google/library/expressive-material-design-google-research) 强调通过颜色、大小、形状和动效引导注意。本页将最强对比留给下载按钮和真实应用截图。首屏和分享图以品牌文字与应用截图为主。外观切换使用颜色过渡，开启减少动态效果时即时切换。参考 [Chrome](https://www.google.com/chrome/) 的直接下载、[Pixel](https://store.google.com/product/pixel_10_pro_specs?hl=en-US) 的产品与规格分层、[Android](https://www.android.com/new-features-on-android/featured/) 的功能叙事、[CleanShot X](https://cleanshot.com/) 与 [Raycast](https://www.raycast.com/) 的实际操作示例。没有使用这些网站的图片。

西文使用 [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) 可变字重拉丁子集，附带 [SIL OFL 1.1](assets/GoogleSansFlex-OFL.txt)。中文使用本机苹方、微软雅黑或系统无衬线字体。图标采用 [Material Symbols Rounded](https://developers.google.com/fonts/docs/material_symbols) 子集，附带 [Apache 2.0](assets/MaterialSymbols-LICENSE.txt)。页面不远程加载字体，不含第三方统计脚本。
