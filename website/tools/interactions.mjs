import { chromium } from 'playwright-core'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'
import {downloads, manifestSHA256, verifyDownloads} from './release.mjs'
const url=process.argv[2]||'http://127.0.0.1:4173/'
const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'})
try{
 for(const width of [1440,390]){
   const page=await browser.newPage({viewport:{width,height:width===390?844:900},reducedMotion:'reduce',colorScheme:'light',hasTouch:width===390,isMobile:width===390})
   page.setDefaultTimeout(6500)
   const errors=[]
   page.on('pageerror',err=>errors.push(err.message))
   page.on('request',req=>{
     if(/^https?:/.test(req.url()) && new URL(req.url()).origin!==new URL(url).origin)errors.push(req.url())
   })
   await page.goto(url,{waitUntil:'domcontentloaded'})
   const verify=async selector=>assert.ok(await page.locator(selector).isVisible(),selector)
   await verify('html[data-theme=light]')
   await page.click('#mode')
   await page.click('[data-mode=dark]')
   await verify('html[data-theme=dark]')
   await page.reload()
   await verify('html[data-theme=dark]')
   const dark=await page.locator('[data-view=library]').boundingBox()
   const light=await page.locator('[data-view=light]').boundingBox()
   const y=dark.y+dark.height/2
   await page.mouse.move(dark.x+dark.width/2,y)
   await page.mouse.down()
   await page.mouse.move(light.x+light.width/2,y,{steps:5})
   await verify('.switch.dragging')
   await verify('.window[data-image=library]')
   await page.mouse.up()
   await page.waitForSelector('.window[data-image=light]')
   await verify('html[data-theme=dark]')
   await page.locator('[data-view=light]').press('ArrowLeft')
   await page.waitForSelector('.window[data-image=library]')
   if(width===390) await page.tap('[data-view=light]')
   else await page.click('[data-view=light]')
   await page.waitForSelector('.window[data-image=light]')
   await page.click('#mode')
   await page.click('[data-mode=system]')
   await verify('html[data-theme=light]')
   await page.click('.window')
   await verify('dialog[open]')
   await page.locator('dialog img').evaluate(img=>img.decode())
   const fit=await page.locator('dialog img').boundingBox()
   assert.ok(fit.x>=0&&fit.x+fit.width<=width&&fit.y>=0&&fit.y+fit.height<=page.viewportSize().height)
   await page.click('.magnify')
   assert.ok((await page.locator('dialog img').boundingBox()).width>fit.width)
   if(width===1440){
     await page.mouse.move(720,450)
     await page.mouse.down()
     await page.mouse.move(600,430,{steps:5})
     await page.mouse.up()
     await verify('.viewer.large')
   }
   await page.click('.canvas')
   await verify('.viewer:not(.large)')
   await page.keyboard.press('Escape')
   assert.ok(await page.locator('.window').evaluate(el=>document.activeElement===el))
   if(width===390) await page.tap('#menu')
   await page.click('nav [href="#features"]')
   await page.waitForURL(/#features$/)
   for (const i of [1,2,3,4,0]){
     await page.click('#option'+i)
     await verify('#shot'+i)
     await verify('#desc'+i)
     if(width===390){
       const box=await page.locator('#shot'+i).boundingBox()
       assert.ok(box.y>=0&&box.y+box.height<=844,'预览应与当前功能一起可见')
     }
     await page.click('#shot'+i)
     await page.locator('dialog img').evaluate(img=>img.decode())
     await verify('.viewer:not(.large)')
     await page.click('dialog button')
   }
   if(width===390){
     await page.click('#option0')
     assert.equal(await page.locator('#shot0').isVisible(),false)
     await page.click('#option0')
   }
   await page.locator('#option0').press('ArrowDown')
   await verify('#shot1')
   for(const q of await page.locator('summary').all()){await q.click();await q.click()}
   if(width===390)await page.tap('#menu')
   await page.click('nav [href="#download"]')
   await page.waitForURL(/#download$/)
   assert.equal(await page.locator('a[data-asset]').count(),4)
   const tag=await page.locator('.compat [data-version]').textContent()
   assert.equal(tag,downloads.tag)
   assert.equal(await page.locator('[data-release]').getAttribute('href'),downloads.url)
   assert.equal(await page.locator('.primary').getAttribute('href'),await page.locator('.action.dmg').getAttribute('href'))
   const saved={}
   for(const a of await page.locator('a[data-asset]').all()){
     const type=await a.getAttribute('data-asset')
     const name=type==='sums'?'SHA256SUMS.txt':'PluginShelf-'+tag.slice(1)+'-universal.'+type
     const revision=type==='pkg'?'':'?v='+manifestSHA256.slice(0,12)
     const href='./downloads/'+tag+'/'+name+revision
     assert.equal(await a.getAttribute('href'),href)
     assert.notEqual(await a.getAttribute('download'),null)
     const [file]=await Promise.all([page.waitForEvent('download',{timeout:30000}),width===390?a.tap():a.click()])
     assert.equal(file.url(),new URL(href,url).href)
     assert.equal(file.suggestedFilename(),name)
     assert.equal(await file.failure(),null)
     const bytes=await readFile(await file.path())
     if(saved[type])assert.ok(bytes.equals(saved[type]))
     saved[type]=bytes
     await file.delete()
   }
   verifyDownloads(saved.dmg,saved.pkg,saved.sums)
   assert.deepEqual(errors,[])
   console.log(width,'导航、主题、截图、键盘、FAQ、四处直链下载和 SHA-256 校验通过')
   await page.close()
 }
 const plain=await browser.newPage({viewport:{width:390,height:844},javaScriptEnabled:false})
 await plain.goto(url)
 for(const selector of ['nav','#desc4','#shot4','.primary','.action.pkg']){
   assert.ok(await plain.locator(selector).isVisible(),selector)
 }
 assert.equal(await plain.locator('a[download]').count(),4)
 await plain.close()
 console.log('无脚本模式的导航、功能说明和下载入口通过')
}finally{await browser.close()}
