import {mkdir,writeFile,copyFile} from 'node:fs/promises'
import {execFileSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import {parseRelease,fallback} from './release.mjs'
import {page} from '../src/page.mjs'
import {chromium} from 'playwright-core'
import sharp from 'sharp'
process.chdir(fileURLToPath(new URL('../',import.meta.url)))
const origin=process.env.SITE_URL?new URL(process.env.SITE_URL).href.replace(/\/?$/,'/'):''
if(origin&&!/^https:\/\/[a-z0-9.-]+\/[\w./-]*$/i.test(origin))throw Error('SITE_URL 需为 HTTPS 网站根地址')
let r
if(process.argv.includes('--github')){
  r=parseRelease(JSON.parse(execFileSync('gh',['api','repos/wondersus/PluginShelf/releases/latest'],{encoding:'utf8',timeout:16000})))
  if(!r)throw Error('请复核 GitHub Release 文件')
}
if(!r&&!process.argv.includes('--offline')){
 try{
 const response=await fetch('https://api.github.com/repos/wondersus/PluginShelf/releases/latest',{signal:AbortSignal.timeout(7000)})
 if(response.ok) r=parseRelease(await response.json())
 }catch{}
}
const verifiedAt=r?Date.now():0
if(!r||r.tag.localeCompare(fallback.tag,'en',{numeric:true})<0){
 r=fallback; console.info('采用已验证的静态版本')
}
await mkdir('dist/assets',{recursive:true})
const assets=['GoogleSansFlex-OFL.txt','MaterialSymbols-LICENSE.txt','deactivate.webp','filtered.webp','installers.webp','library-sm.webp','library.webp','light.webp','pluginshelf.png','receipts.webp','recognition.webp','sans.woff2','symbols.woff2']
for(const name of assets)await copyFile('assets/'+name,'dist/assets/'+name)
for(const file of ['style.css','app.js'])await copyFile('src/'+file,'dist/'+file)
await copyFile('tools/release.mjs','dist/release.js')
await writeFile('dist/index.html',page(r,origin,verifiedAt))
const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'})
try {
 const tab=await browser.newPage({viewport:{width:1200,height:630}})
 await tab.goto(new URL('../dist/index.html',import.meta.url).href)
 await tab.addStyleTag({content:`
   *{animation:none!important}header,.hero-actions,.compat,.switch{display:none!important}
   .hero{height:630px;width:1090px;padding:0;grid-template-columns:36% 61%;gap:3%}
   h1{font-size:72px}.tagline{font-size:26px}.lede{font-size:16px}
 `})
 await tab.evaluate(()=>document.fonts.ready)
 const png=await tab.screenshot()
 await sharp(png).png({palette:true,colours:256}).toFile('dist/assets/share.png')
}finally{await browser.close()}
console.info('PluginShelf',r.tag,'→ dist/',origin)
