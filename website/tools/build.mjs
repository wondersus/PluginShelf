import {mkdir,writeFile,copyFile,readFile,rm,rename,mkdtemp} from 'node:fs/promises'
import {constants} from 'node:fs'
import {basename,join} from 'node:path'
import {tmpdir} from 'node:os'
import {fileURLToPath,pathToFileURL} from 'node:url'
import {downloads as r,files,verifyDownloads} from './release.mjs'
import {page} from '../src/page.mjs'
import {chromium} from 'playwright-core'
import sharp from 'sharp'
process.chdir(fileURLToPath(new URL('../',import.meta.url)))
const origin=process.env.SITE_URL?new URL(process.env.SITE_URL).href.replace(/\/?$/,'/'):''
if(origin&&!/^https:\/\/[a-z0-9.-]+\/[\w./-]*$/i.test(origin))throw Error('SITE_URL 需为 HTTPS 网站根地址')
const source=process.env.PLUGINSHELF_PACKAGES || join('../dist/website',r.tag)

const staging=await mkdtemp(join(tmpdir(),'PluginShelfSite-'))
const out=join(staging,'site')
let restore=false
try {
 await mkdir(join(out,'downloads',r.tag),{recursive:true})
 for(const path of files)await copyFile(join(source,basename(path)),join(out,path),constants.COPYFILE_FICLONE)
 verifyDownloads(...await Promise.all(files.map(path=>readFile(join(out,path)))))
 await mkdir(join(out,'assets'))
 const assets=['GoogleSansFlex-OFL.txt','MaterialSymbols-LICENSE.txt','deactivate.webp','filtered.webp','installers.webp','library-sm.webp','library.webp','light.webp','pluginshelf.png','receipts.webp','recognition.webp','sans.woff2','symbols.woff2']
 for(const name of assets)await copyFile('assets/'+name,join(out,'assets',name))
 for(const file of ['style.css','app.js'])await copyFile('src/'+file,join(out,file))
 await writeFile(join(out,'index.html'),page(r,origin))
 const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'})
 try {
  const tab=await browser.newPage({viewport:{width:1200,height:630}})
  await tab.goto(pathToFileURL(join(out,'index.html')).href)
  await tab.addStyleTag({content:`
    *{animation:none!important}header,.hero-actions,.compat,.switch{display:none!important}
    .hero{height:630px;width:1090px;padding:0;grid-template-columns:36% 61%;gap:3%}
    h1{font-size:72px}.tagline{font-size:26px}.lede{font-size:16px}
  `})
  await tab.evaluate(()=>document.fonts.ready)
  const png=await tab.screenshot()
  await sharp(png).png({palette:true,colours:256}).toFile(join(out,'assets/share.png'))
 }finally{await browser.close()}
 const previous=join(staging,'previous')
 try {await rename('dist',previous);restore=true} catch(e) {if(e.code!=='ENOENT')throw e}
 await rename(out,'dist')
 restore=false
} finally {
 if(restore)await rename(join(staging,'previous'),'dist')
 await rm(staging,{recursive:true,force:true})
}
console.info('PluginShelf',r.tag,'→ dist/',origin)
