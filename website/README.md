# PluginShelf 产品官网

本目录与 macOS 工程独立。页面以静态 HTML、CSS 和原生 JavaScript 交付。只发布 `dist/` 的内容。站点直接提供 DMG、PKG 和 SHA-256 清单。所有下载都与页面同源，无需脚本或第三方下载服务。

## 开发与构建

构建前请将正式版的 `PluginShelf-2.0.0-universal.dmg`、`PluginShelf-2.0.0-universal.pkg` 和 `SHA256SUMS.txt` 放在仓库根目录的 `dist/website/v2.0.0/`，也可将环境变量 `PLUGINSHELF_PACKAGES` 指向包含这三个文件的本地目录。安装包和构建输出不提交到 Git。

使用 Node.js 22 及以上、npm 和本地 Chrome。在本目录执行以下命令。构建时会使用 Chrome 渲染 1200 × 630 的分享图。默认读取 macOS 的 Chrome，其他位置可为单次命令传入 `CHROME_PATH`。

```sh
npm ci
npm test
npm run build
npm run preview
```

本地预览地址为 http://127.0.0.1:4173/ 。首次部署可使用相对路径。取得正式域名后，下一次构建传入以 HTTPS 开头的站点根地址 `SITE_URL`，生成绝对规范网址、Open Graph 链接和结构化数据中的下载网址。构建不查询线上版本。

- `src/page.mjs` 维护导航、产品说明、五个正式版场景、常见问题和下载区。首屏与下载区共用同一个 DMG 地址。「安装选项」定位到下载区，更新日志指向同一版本标签。
- `src/style.css` 管理与应用相呼应的浅雾蓝和深海蓝色调、排版、断点和运动。`src/app.js` 控制网站外观、图片预览、功能切换。首屏截图可通过点击、拖动和左右方向键切换，独立于网站外观。预览默认显示完整截图，点按可放大局部，放大后可拖动。手机上展开功能时会就地显示对应截图。
- `assets/` 存放产品截图、原版图标、精简本地字体和许可。2.0.0（构建 62）的明暗主图来自同一组 13 个合成插件文件，保留原生标题栏。`installers.webp` 使用三个 DMG、三个 PKG 和两份待确认 ISO，按下 ⌘A 后勾选数从 6 变为 8。更新时可从 `Tests/PluginShelfTests/WorkflowTests.swift` 和 `InstallerManagementTests.swift` 的预览输出选取，检查每张图的路径和文件名，再以原比例输出 WebP。小图供窄屏使用。
- `tools/build.mjs` 复制明确列出的文件，在干净输出目录构建。图标、窄屏截图和静态脚本样式的缓存版本由构建过程生成，原尺寸截图保留用于放大查看。构建成功后整体替换 `dist/`。不要在其中保存其他文件。
- `reports/` 和 `.work/` 分别保留本机测评和中间文件，均不部署。部署目录无需开发依赖、脚本源文件、Git 历史、服务器或密钥。

## 发布新版本

官网使用单独的 DMG 和校验清单，原始发行目录保持不变。先在原始发行目录中执行 `shasum -a 256 -c SHA256SUMS.txt`，再用 `ditto -x -k` 将应用解压到临时目录。只在应用或安装界面有变更时制作镜像。

在本目录运行 `node tools/build-dmg.mjs /临时目录/PluginShelf.app /输出目录/PluginShelf-2.0.0-universal.dmg`，输出路径须为新文件。使用有图形桌面的 Mac，并先推出已挂载的 PluginShelf 卷。脚本会调用访达排布原生图标，用本地字体生成安装提示和 1×、2× 背景，检查应用的签名完整性和架构，转换成只读镜像后再挂载比对。请在访达中打开成品核对左侧应用、右侧「应用程序」与箭头的位置。

1. 将已验证的 DMG 和原始 PKG 放入官网版本目录，在该目录用 `shasum -a 256 *.dmg *.pkg > SHA256SUMS.txt` 生成只含这两个文件的清单。保留已验证的镜像供后续构建使用，重新制作镜像会改变摘要。更新 `tools/release.mjs` 中的版本号、PKG 与 DMG 的字节数及清单本身的 SHA-256。版本目录由版本号生成。
2. 运行 `npm test`、`npm run build`。构建会核对清单和两个安装包的摘要，只写入验证通过的原始字节。有文件缺失或不符时，保留上次构建结果。
3. 将 **整个 `website/dist/`** 部署为静态站点，保留 `downloads/v2.0.0/` 等版本目录。确认托管允许提供 `.pkg`、`.dmg` 和 `.txt`，不要将下载路径重写到首页。镜像和清单链接带有摘要参数。刷新旧首页和下载缓存，尤其要留意忽略查询参数的托管服务。
4. 用下方交互检查复核线上地址。部署在子路径时，地址以斜线结尾。只更新应用仓库不会改变已部署网页的下载内容。

## 浏览器验收

```sh
npm run audit:ui -- http://127.0.0.1:4173/ reports/local
node tools/interactions.mjs http://127.0.0.1:4173/
npx --no-install lighthouse http://127.0.0.1:4173/ --chrome-flags="--headless=new" --output=json --output-path=./reports/local.json
```

将示例地址换成生产网址即可复核。截图脚本以七组视口分别跑浅色和深色，包含首屏、长页面、资源加载、横向溢出、控制台及两档 axe 自动检查。宽度不超过 768 像素时模拟触摸屏。交互检查包括移动导航、主题记忆、键盘、截图预览、FAQ 和减少动态效果，并在桌面和手机视口实际下载四个入口的文件，检查文件名、同源地址和 SHA-256。Lighthouse 分数随网络和机器状态波动。

## 设计与授权

[Google Design 的 Material 3 Expressive 研究](https://design.google/library/expressive-material-design-google-research) 强调通过颜色、大小、形状和动效引导注意。本页将最强对比留给下载按钮和真实应用截图。首屏和分享图以品牌文字与应用截图为主。外观切换使用颜色过渡，开启减少动态效果时即时切换。参考 [Chrome](https://www.google.com/chrome/) 的直接下载、[Pixel](https://store.google.com/product/pixel_10_pro_specs?hl=en-US) 的产品与规格分层、[Android](https://www.android.com/new-features-on-android/featured/) 的功能叙事、[CleanShot X](https://cleanshot.com/) 与 [Raycast](https://www.raycast.com/) 的实际操作示例。没有使用这些网站的图片。

西文使用 [Google Sans Flex](https://fonts.google.com/specimen/Google+Sans+Flex) 可变字重拉丁子集，附带 [SIL OFL 1.1](assets/GoogleSansFlex-OFL.txt)。中文使用本机苹方、微软雅黑或系统无衬线字体。图标采用 [Material Symbols Rounded](https://developers.google.com/fonts/docs/material_symbols) 子集，附带 [Apache 2.0](assets/MaterialSymbols-LICENSE.txt)。页面不远程加载字体，不含第三方统计脚本。
