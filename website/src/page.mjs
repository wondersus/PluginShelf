const repo='https://github.com/wondersus/PluginShelf'
const icon=name=>`<span class="symbol" aria-hidden="true">${name}</span>`
const external=icon('arrow_outward')
const brand=`<a href="#top" class="brand" aria-label="PluginShelf，回到顶部"><img src="./assets/brand.webp" alt="" width="44" height="44">PluginShelf</a>`
const features=[
 ['settings_backup_restore','只停用不需要的格式','保留 AU，只停用同名的 VST3。退出宿主后选中 VST3，核对预览，点「停用并保留」。需要时从恢复区还原。','deactivate','停用预览中，将处理 VST3，受保护的 AU 会保留',1340,1016],
 ['search','查找同名插件','按厂商、类型或格式筛选。对照版本和安装路径，分清哪些插件供所有用户使用，哪些只装在自己的账户下。','filtered','插件库筛选出两个 VST3 插件，右侧显示 Copper Delay 详情',2360,1480],
 ['package_2','识别插件安装包','在下载目录中找出插件安装包，查看压缩包或磁盘映像里的插件。确认后再归档，已安装的插件不受影响。','recognition','安装包识别报告列出压缩包内的 VST3 路径和 CLAP 插件',1300,930],
 ['computer','批量整理下载目录','在「待整理」按 <kbd>⌘A</kbd>，勾选当前结果中所有可选项，包括待确认的 ISO 映像。归档后可按批次撤销。','installers','安装包列表中 8 项全部勾选，其中两份 ISO 映像标为待确认',2560,1664],
 ['tune','核对安装前后的变化','安装前先保存一份基准清单，安装后对比新增、移除和变更的插件。还可用安装收据核对安装器写入的文件。','receipts','安装收据中列出的 AU 和 VST3 文件',2560,1648],
]
export const compactImages=['light',...features.filter(row=>row[5]>2000).map(row=>row[3])]
function sources(name,width){
 return `./assets/${name}-sm.webp 1200w, ./assets/${name}.webp ${width}w`
}
const faq=[
 ['DMG 和 PKG 选哪一个？','两者包含同一个通用版应用，任选一种即可。DMG 适合拖入「应用程序」直接安装。PKG 会将应用装进「应用程序」下的 PluginShelf 文件夹。更新时沿用原来的方式，可以避免出现两份应用。'],
 ['支持哪些插件格式？','支持 AU、VST2、VST3、AAX、CLAP 和 RTAS。同一插件的不同格式可以单独管理。'],
 ['停用和移至废纸篓有什么区别？','停用的插件保存在恢复区，仍占用磁盘空间。移至废纸篓后由 Finder 管理，无法从 PluginShelf 恢复。'],
 ['插件清单会上传吗？','不会。扫描和识别在 Mac 上完成，清单与操作记录保存在本机。'],
]
function button(type,r){
 const {href,size}=r[type]
 return `<a class="action ${type}" href="${href}" download data-asset="${type}">${icon(type==='pkg'?'package_2':'computer')}<span>下载 ${type.toUpperCase()}<small>${(size/1e6).toFixed(2)} MB</small></span>${icon('download')}</a>`
}
const enlarge=icon('expand_content')
export function page(r,origin,revision=r.tag){
 const primary=r.dmg?'dmg':'zip'
 const href=r[primary].href
 const title='PluginShelf · Mac 音频插件管理工具'
 const description='在 Mac 上查找、停用和恢复音频插件，识别与归档安装包，核对安装前后的变化。支持 AU、VST2、VST3、AAX、CLAP 和 RTAS。'
 return `<!doctype html>
<html lang="zh-CN">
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
<link rel="icon" type="image/png" href="./assets/favicon.png" sizes="48x48">
<link rel="apple-touch-icon" href="./assets/pluginshelf.png">
<link rel="preload" href="./assets/sans.woff2" as="font" type="font/woff2" crossorigin>
<link rel="preload" href="./assets/symbols.woff2" as="font" type="font/woff2" crossorigin>
<script>let initial='system';try{initial=localStorage.getItem('ps-theme')||initial}catch{}
document.documentElement.classList.add('loading')
document.addEventListener('DOMContentLoaded',()=>document.documentElement.classList.remove('loading'))
document.documentElement.dataset.initialMode=initial
document.documentElement.dataset.theme=initial==='dark'||(initial==='system'&&matchMedia('(prefers-color-scheme: dark)').matches)?'dark':'light'</script>
<link href="./style.css?v=${revision}" rel="stylesheet">
<script defer src="./app.js?v=${revision}"></script>
<script type="application/ld+json">${JSON.stringify({'@context':'https://schema.org','@type':'SoftwareApplication',name:'PluginShelf',applicationCategory:'MultimediaApplication',operatingSystem:'macOS 15.0+',description,softwareVersion:r.version,downloadUrl:origin?new URL(href,origin).href:href,offers:{'@type':'Offer',price:'0',priceCurrency:'CNY'}})}</script>
</head>
<body id="top">
<a class="skip" href="#main">跳至主要内容</a>
<header><div class="navshell">
${brand}
<nav aria-label="主导航" id="nav"><a href="#features">功能介绍</a><a href="#download">下载</a><a href="#faq">常见问题</a><a href="${repo}">GitHub ${external}</a></nav>
<div class="appearance">
<button id="mode" class="round" aria-label="选择外观" title="选择外观" aria-expanded="false" aria-controls="modes">${icon('dark_mode')}</button>
<div id="modes" hidden role="group" aria-label="网站外观">${[['system','跟随系统','computer'],['light','浅色','light_mode'],['dark','深色','dark_mode']].map(([id,label,sym])=>`<button type="button" data-mode="${id}">${icon(sym)}${label}${icon('check')}</button>`).join('')}</div>
</div>
<button class="round" id="menu" aria-expanded="false" aria-label="打开导航" aria-controls="nav">${icon('menu')}</button>
</div></header>
<main id="main">
<section class="hero wrap" aria-labelledby="name">
<div class="copy">
<h1 id="name">Plugin<span>Shelf</span></h1>
<p class="tagline">管理 Mac 上的音频插件</p>
<p class="lede">按厂商和格式筛选，批量停用或恢复。<br>整理插件安装包，对比安装前后的变化。</p>
<div class="hero-actions">
<a class="primary" href="${href}" download data-asset="${primary}" aria-label="下载 ${primary.toUpperCase()}，macOS 通用版">${icon('download')}下载 ${primary.toUpperCase()}</a>
<a class="notes" href="#download">安装选项 ${icon('expand_more')}</a>
</div>
<p class="compat"><span data-version>${r.tag}</span><i></i>macOS 15 及以上<i></i>Apple 芯片与 Intel</p>
</div>
<div class="showcase">
<a class="window zoom" data-image="library" href="./assets/library.webp" aria-label="放大查看插件库截图">
<img src="./assets/library.webp" srcset="${sources('library',2560)}" sizes="(max-width: 800px) 91vw, (max-width: 940px) 720px, (max-width: 1466px) 55vw, 810px" width="2560" height="1640" alt="PluginShelf 插件库，列出 13 个插件文件，右侧为 Copper Delay 的 VST3 版本详情" fetchpriority="high">
<span class="expand">${enlarge}</span></a>
<div class="switch" role="group" aria-label="预览应用外观">
<button data-view="library" data-srcset="${sources('library',2560)}" aria-pressed="true">${icon('dark_mode')}深色</button>
<button data-view="light" data-srcset="${sources('light',2560)}" aria-pressed="false">${icon('light_mode')}浅色</button>
</div>
</div>
</section>
<section class="section wrap" id="features">
<div class="explore">
<h2>常用操作</h2>
${features.map(([symbol,label,desc,asset,alt,w,h],i)=>`<div class="topic">
<div class="entry"><h3><button disabled aria-expanded="${i===0}" aria-controls="desc${i} shot${i}" id="option${i}">${icon(symbol)}<span class="label">${label}</span>${icon('expand_more')}</button></h3>
<p id="desc${i}" ${i?'hidden':''}>${desc}</p></div>
<div class="stage"><a class="zoom${w<1800?' compact-shot':''}" id="shot${i}" href="./assets/${asset}.webp" aria-label="查看大图，${label}" ${i?'hidden':''}>
<img src="./assets/${asset}.webp" ${compactImages.includes(asset)?`srcset="${sources(asset,w)}" sizes="(max-width: 700px) 86vw, (max-width: 940px) 620px, (max-width: 1466px) 48vw, 700px"`:''} width="${w}" height="${h}" loading="lazy" alt="${alt}"><span class="expand">${enlarge}<span class="zoom-hint">查看大图</span></span></a></div>
</div>`).join('')}
</div></section>
<section class="download wrap" id="download" aria-labelledby="download-title">
<div class="get">
<h2 id="download-title">下载 PluginShelf</h2>
<p><span data-version>${r.tag}</span> · macOS 15 及以上 · Apple 芯片与 Intel</p></div>
<div class="packages"><div>${button(primary,r)}${button('pkg',r)}</div>
<p>${r.dmg?'打开 DMG，将 PluginShelf 拖入「应用程序」。':'解压后将 PluginShelf 拖入「应用程序」。'}<br>或打开 PKG，按安装器提示操作。</p>
<p>应用采用临时签名，安装包未签名。<span class="notice">两者均未经 Apple 公证。</span></p></div>
<div class="resources"><a href="${r.url}" data-release>更新日志 ${external}</a><a href="${r.sums}" download data-asset="sums">SHA-256 校验文件 ${icon('download')}</a></div>
</section>
<section class="faq wrap" id="faq"><h2>常见问题</h2>
<div>${faq.map(([q,a])=>`<details><summary>${q}${icon('add')}</summary><p>${a}</p></details>`).join('')}</div>
</section></main>
<footer class="wrap">${brand}<span>© PluginShelf 贡献者</span>
<a href="${repo}/tree/main/docs/handbook">使用与开发手册</a><a href="${repo}/issues">反馈问题</a><a href="${repo}">GitHub ${external}</a>
</footer>
<dialog aria-label="截图预览">
<div class="viewerbar"><button class="round close" aria-label="关闭预览" autofocus>${icon('close')}</button>
<span id="caption"></span><button class="magnify" aria-pressed="false">${icon('add')}<span>放大</span></button></div>
<div class="viewer"><button class="canvas" aria-label="放大截图"><img src="./assets/brand.webp" alt="" draggable="false"></button></div>
</dialog>
</body></html>`
}
