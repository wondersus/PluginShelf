const repo='https://github.com/wondersus/PluginShelf'
const icon=name=>`<span class="symbol" aria-hidden="true">${name}</span>`
const external=icon('arrow_outward')
const brand=`<a href="#top" class="brand" aria-label="PluginShelf，回到顶部"><img src="./assets/pluginshelf.png" alt="" width="44" height="44">PluginShelf</a>`
const features=[
 ['search','搜索与筛选','按厂商、类型或格式筛选。同名插件分开显示，可逐一核对版本和安装路径。','filtered','插件库筛选出两个 VST3 插件，右侧显示 Copper Delay 详情',1780,1184],
 ['settings_backup_restore','停用与恢复','退出音频宿主后，预览将要停用的插件。选择「停用并保留」，之后可从恢复区还原到原路径。','deactivate','停用预览中，将处理 VST3，受保护的 AU 会保留',1340,1016],
 ['package_2','安装包归档','识别压缩包里的音频插件，按批次归档或撤销。整理安装包不会卸载已安装的插件。','recognition','安装包识别报告列出压缩包内的 VST3 路径和 CLAP 插件',1300,930],
 ['tune','清单与安装收据','对比安装前后的插件清单，也可查阅 macOS 安装收据，核对写入的文件。','receipts','安装收据中列出的 AU 和 VST3 文件',2560,1544],
 ['computer','2.0 开发预览','从 DMG 拖到 ISO，核对映像后再勾选。归档后，直接在提示条里撤销本次操作。','installers','PluginShelf 2.0 的安装包分类滑轨，DMG 旁是 ISO，列表下方的玻璃提示条可撤销归档',2560,1584],
]
const faq=[
 ['支持哪些插件格式？','支持 AU、VST2、VST3、AAX、CLAP 和 RTAS。同一插件的不同格式可以单独管理。'],
 ['停用和移至废纸篓有什么区别？','停用的插件保存在恢复区，仍占用磁盘空间。移至废纸篓后由 Finder 管理，无法从 PluginShelf 恢复。'],
 ['插件清单会上传吗？','不会。扫描和识别在 Mac 上完成，清单与操作记录保存在本机。'],
]
function button(type,r){
 const {href,size}=r[type]
 return `<a class="action ${type}" href="${href}" data-asset="${type}">${icon(type==='zip'?'folder_zip':'package_2')}<span>下载 ${type.toUpperCase()}<small data-bytes="${type}">${(size/1e6).toFixed(2)} MB</small></span>${icon('download')}</a>`
}
const enlarge=icon('expand_content')
export function page(r,origin,verifiedAt){
 const title='PluginShelf · Mac 音频插件管理工具'
 const description='在 Mac 上查找、停用和恢复音频插件，识别与归档安装包，核对安装前后的变化。支持 AU、VST2、VST3、AAX、CLAP 和 RTAS。'
 return `<!doctype html>
<html lang="zh-CN" data-checked="${verifiedAt}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<meta name="description" content="${description}">
<meta name="theme-color" content="#f0f6fa">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:image" content="${origin}assets/share.png">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta property="og:type" content="website"><meta property="og:locale" content="zh_CN">
<meta name="twitter:card" content="summary_large_image">
${origin?`<link rel="canonical" href="${origin}"><meta property="og:url" content="${origin}">`:''}
<link rel="icon" type="image/png" href="./assets/pluginshelf.png">
<link rel="apple-touch-icon" href="./assets/pluginshelf.png">
<link rel="preload" href="./assets/sans.woff2" as="font" type="font/woff2" crossorigin>
<link rel="preload" href="./assets/symbols.woff2" as="font" type="font/woff2" crossorigin>
<script>let initial='system';try{initial=localStorage.getItem('ps-theme')||initial}catch{}
document.documentElement.dataset.initialMode=initial
document.documentElement.dataset.theme=initial==='dark'||(initial==='system'&&matchMedia('(prefers-color-scheme: dark)').matches)?'dark':'light'</script>
<link href="./style.css" rel="stylesheet">
<script type="module" src="./app.js"></script>
<script type="application/ld+json">${JSON.stringify({'@context':'https://schema.org','@type':'SoftwareApplication',name:'PluginShelf',applicationCategory:'MultimediaApplication',operatingSystem:'macOS 15.0+',description,softwareVersion:r.version,downloadUrl:r.zip.href,offers:{'@type':'Offer',price:'0',priceCurrency:'CNY'}})}</script>
</head>
<body id="top">
<a class="skip" href="#main">跳至主要内容</a>
<header><div class="navshell">
${brand}
<nav aria-label="主导航" id="nav"><a href="#features">功能介绍</a><a href="#download">下载</a><a href="${repo}">GitHub ${external}</a></nav>
<div class="appearance">
<button id="mode" class="round" aria-label="选择外观" title="选择外观" aria-expanded="false" aria-controls="modes">${icon('dark_mode')}</button>
<div id="modes" hidden role="group" aria-label="网站外观">${[['system','跟随系统','computer'],['light','浅色','light_mode'],['dark','深色','dark_mode']].map(([id,label,sym])=>`<button type="button" data-mode="${id}">${icon(sym)}${label}${icon('check')}</button>`).join('')}</div>
</div>
<button class="round" id="menu" aria-expanded="false" aria-label="打开导航" aria-controls="nav">${icon('menu')}</button>
</div></header>
<main id="main">
<section class="hero wrap" aria-labelledby="name">
<div class="copy">
<h1 id="name">PluginShelf</h1>
<p class="tagline">Mac 音频插件管理工具</p>
<p class="lede">按厂商和格式查找插件，批量停用或恢复，<br>集中管理安装包和安装记录。</p>
<a class="primary" href="${r.zip.href}" data-asset="zip" aria-label="下载 macOS 版，通用 ZIP 压缩包">${icon('download')}下载 macOS 版</a>
<p class="compat"><span data-version>${r.tag}</span><i></i>macOS 15 及以上<i></i>Apple 芯片与 Intel</p>
</div>
<div class="showcase">
<button class="window zoom" data-image="library" aria-label="放大查看插件库截图">
<span class="bar" aria-hidden="true"><i></i><i></i><i></i></span>
<img src="./assets/library.webp" srcset="./assets/library-sm.webp 1200w, ./assets/library.webp 2560w" sizes="(max-width: 940px) 92vw, (max-width: 1440px) 55vw, 800px" width="2560" height="1544" alt="PluginShelf 插件库，筛选器、八个插件文件与选中插件的详情" fetchpriority="high">
<span class="expand">${enlarge}</span></button>
<div class="switch" role="group" aria-label="预览应用外观">
<button data-view="library" aria-pressed="true">${icon('dark_mode')}深色</button>
<button data-view="light" aria-pressed="false">${icon('light_mode')}浅色</button>
</div>
</div>
</section>
<section class="section wrap" id="features">
<h2>功能介绍</h2>
<div class="explore">
<div class="topics">
${features.map(([symbol,label,desc,asset],i)=>`<div class="topic"><h3><button aria-expanded="${i===0}" aria-controls="desc${i} shot${i}" id="option${i}">${icon(symbol)}${label}${icon('expand_more')}</button></h3><p id="desc${i}" ${i?'hidden':''}>${desc}</p></div>`).join('')}
</div>
<div class="stage">${features.map(([,label,,asset,alt,w,h],i)=>`<button class="zoom" id="shot${i}" data-image="${asset}" aria-label="放大查看${label}的截图" ${i?'hidden':''}><img src="./assets/${asset}.webp" width="${w}" height="${h}" loading="lazy" alt="${alt}"><span class="expand">${enlarge}</span></button>`).join('')}</div>
</div></section>
<section class="download wrap" id="download">
<div class="get">
<h2>下载 PluginShelf</h2>
<p><span data-version>${r.tag}</span> · macOS 15 及以上 · Apple 芯片与 Intel</p></div>
<div class="packages"><div>${button('zip',r)}${button('pkg',r)}</div>
<p>ZIP 解压后拖入「应用程序」，或使用 PKG 安装。</p>
<p>应用采用临时签名，PKG 未签名，均未经 Apple 公证。</p></div>
<div class="resources"><a href="${repo}/blob/main/CHANGELOG.md">更新日志 ${external}</a><a href="${repo}/releases">GitHub Releases ${external}</a><a href="${r.sums}" data-asset="sums">SHA-256 校验文件 ${icon('download')}</a></div>
</section>
<section class="faq wrap"><h2>常见问题</h2>
<div>${faq.map(([q,a])=>`<details><summary>${q}${icon('add')}</summary><p>${a}</p></details>`).join('')}</div>
</section></main>
<footer class="wrap">${brand}<span>© PluginShelf 贡献者</span>
<a href="${repo}/tree/main/docs/handbook">使用与开发手册</a><a href="${repo}/issues">反馈问题</a><a href="${repo}">GitHub ${external}</a>
</footer>
<dialog aria-label="截图预览"><div class="viewer"><img src="./assets/pluginshelf.png" alt=""><button class="round" aria-label="关闭预览" autofocus>${icon('close')}</button></div></dialog>
</body></html>`
}
