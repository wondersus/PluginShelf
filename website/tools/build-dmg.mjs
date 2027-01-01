import { execFileSync } from 'node:child_process'
import { constants } from 'node:fs'
import { access, copyFile, mkdir, mkdtemp, readFile, readlink, rm, symlink } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { chromium } from 'playwright-core'

const [source, target] = process.argv.slice(2)
if (process.platform !== 'darwin' || !source?.endsWith('/PluginShelf.app') || !target?.endsWith('.dmg')) {
  throw Error('在 macOS 上运行 node tools/build-dmg.mjs /目录/PluginShelf.app /输出/新镜像.dmg')
}
const app = resolve(source)
const volume = '/Volumes/PluginShelf'
const width = 624, height = 328
const iconX = 148, iconY = 194
const run = (tool, ...args) => execFileSync('/usr/bin/' + tool, args, {encoding:'utf8', timeout:90000})
const exists = async path => access(path).then(() => true, error => {
  if (error.code === 'ENOENT') return false
  throw error
})
if (await exists(target)) throw Error('输出文件已存在，请使用新的文件名')
if (await exists(volume)) throw Error('请先推出已挂载的 PluginShelf 镜像')
run('codesign', '--verify', '--strict', '--all-architectures', app)
const archs = run('lipo', '-archs', join(app,'Contents/MacOS/PluginShelf')).trim().split(/\s+/)
if (archs.sort().join(' ') !== 'arm64 x86_64') throw Error('请使用 Apple 芯片和 Intel 通用版应用')

// 背景只绘制标识和操作指引，应用与目标文件夹始终是 Finder 里的真实项目。
async function renderBackground(work) {
  const font = await readFile(new URL('../assets/sans.woff2', import.meta.url), 'base64')
  const html = `<!doctype html><html lang="zh-CN"><meta charset="utf-8">
  <style>
    @font-face{font-family:GS;src:url(data:font/woff2;base64,${font}) format('woff2');font-weight:1 1000}
    body{margin:0;text-align:center;background:#f2f8fc;color:#132c3a;font-family:GS,"PingFang SC",sans-serif}
    h1{margin:0;padding-top:29px;font-size:40px;line-height:50px;font-weight:620;letter-spacing:-.052em}
    h1 span{color:#00649b}
    p{margin:8px 0 0;font-size:16px;font-weight:500;line-height:24px;color:#435c6b}
    .well{box-sizing:border-box;position:absolute;top:${iconY-66}px;left:${iconX-86}px;width:172px;height:166px;
      border-radius:34px;background:linear-gradient(155deg,#fff,#e7f2fa);border:1px solid #ffffff;box-shadow:0 5px 18px -5px #163b5e24}
    .well+.well{left:auto;right:${iconX-86}px}
    svg{position:absolute;top:${iconY-28}px;left:50%;transform:translateX(-50%)}
  </style>
  <h1>Plugin<span>Shelf</span></h1>
  <p>将 PluginShelf 拖入右侧的「应用程序」文件夹</p>
  <div class="well"></div><div class="well"></div>
  <svg width="112" height="56" viewBox="0 0 112 56" fill="none" stroke="#00649b" stroke-width="5" stroke-linecap="round" stroke-linejoin="round">
    <path d="M6 26v4 M16 19v18 M26 9v38 M36 16v24 M46 23v10 M56 28h48 M88 12l16 16-16 16"/>
  </svg></html>`
  const browser = await chromium.launch({executablePath:process.env.CHROME_PATH || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'})
  try {
    for (const scale of [1, 2]) {
      const tab = await browser.newPage({viewport:{width, height}, deviceScaleFactor:scale})
      await tab.setContent(html)
      await tab.evaluate(() => document.fonts.ready)
      const file = join(work, 'art' + scale)
      await tab.screenshot({path:file + '.png'})
      const dpi = String(72 * scale)
      run('sips', '-s','format','tiff','-s','formatOptions','lzw','-s','dpiWidth',dpi,'-s','dpiHeight',dpi,
        file + '.png','--out',file + '.tiff')
      await tab.close()
    }
  } finally {
    await browser.close()
  }
  run('tiffutil','-cathidpicheck',join(work,'art1.tiff'),join(work,'art2.tiff'),'-out',join(work,'layout.tiff'))
}

const layout = `
tell application "Finder"
  set diskItem to disk "PluginShelf"
  open diskItem
  delay 0.65
  set win to container window of diskItem
  tell win
    set current view to icon view
    set toolbar visible to false
    set statusbar visible to false
    set pathbar visible to false
    set bounds to {300, 150, ${300+width}, ${150+height+32}}
  end tell
  set opts to icon view options of win
  set arrangement of opts to not arranged
  set icon size of opts to 108
  set text size of opts to 13
  set label position of opts to bottom
  set shows item info of opts to false
  set shows icon preview of opts to true
  set background picture of opts to file ".background:layout.tiff" of diskItem
  set position of item "PluginShelf.app" of diskItem to {${iconX}, ${iconY}}
  set position of item "Applications" of diskItem to {${width-iconX}, ${iconY}}
  update diskItem without registering applications
  delay 1
  close win
  delay 1
end tell`

const work = await mkdtemp(join(tmpdir(), 'PluginShelfImage-'))
const raw = join(work,'writable.dmg'), result = join(work,'finished.dmg')
try {
  await renderBackground(work)
  run('hdiutil','create','-size','32m','-fs','HFS+','-nospotlight','-volname','PluginShelf',raw)
  run('hdiutil','attach','-noautoopen','-nobrowse','-mountpoint',volume,raw)
  try {
    run('ditto',app,join(volume,'PluginShelf.app'))
    await symlink('/Applications',join(volume,'Applications'))
    await mkdir(join(volume,'.background'))
    await copyFile(join(work,'layout.tiff'),join(volume,'.background/layout.tiff'))
    run('osascript','-e',layout)
    const metadata = await readFile(join(volume,'.DS_Store'))
    if (!metadata.includes('layout.tiff') || metadata.includes('/Users/')) {
      throw Error('访达未保存镜像内的背景，或布局包含本机用户路径')
    }
  } finally {
    run('hdiutil','detach',volume)
  }
  run('hdiutil','convert',raw,'-format','UDZO','-imagekey','zlib-level=9','-o',result)
  run('hdiutil','verify',result)
  run('hdiutil','attach','-readonly','-noautoopen','-nobrowse','-mountpoint',volume,result)
  try {
    const copy = join(volume,'PluginShelf.app')
    run('diff','-qr',app,copy)
    run('codesign','--verify','--strict','--all-architectures',copy)
    if (await readlink(join(volume,'Applications')) !== '/Applications') throw Error('安装目标不正确')
  } finally {
    run('hdiutil','detach',volume)
  }
  await copyFile(result, target, constants.COPYFILE_EXCL)
  console.log('镜像已验证',target)
} finally {
  await rm(work,{recursive:true,force:true})
}
