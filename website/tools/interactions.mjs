import { chromium } from 'playwright-core'
import assert from 'node:assert/strict'
const url=process.argv[2]||'http://127.0.0.1:4173/'
const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'})
try{
 for(const width of [1440,390]){
   const page=await browser.newPage({viewport:{width,height:width===390?844:900},reducedMotion:'reduce',colorScheme:'light',hasTouch:width===390,isMobile:width===390})
   page.setDefaultTimeout(6500)
   await page.goto(url,{waitUntil:'domcontentloaded'})
   const errors=[]
   page.on('pageerror',err=>errors.push(err.message))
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
   await page.keyboard.press('Escape')
   if(width===390) await page.tap('#menu')
   await page.click('nav [href="#features"]')
   await page.waitForURL(/#features$/)
   for (const i of [1,2,3,4,0]){
     await page.click('#option'+i)
     await verify('#shot'+i)
     await verify('#desc'+i)
     await page.click('#shot'+i)
     await page.locator('dialog img').evaluate(img=>img.decode())
     await page.click('dialog button')
   }
   await page.locator('#option0').press('ArrowDown')
   await verify('#shot1')
   for(const q of await page.locator('summary').all()){await q.click();await q.click()}
   if(width===390)await page.tap('#menu')
   await page.click('nav [href="#download"]')
   await page.waitForURL(/#download$/)
   assert.equal(await page.locator('a[data-asset]').count(),4)
   const tag=await page.locator('.compat [data-version]').textContent()
   const release='https://github.com/wondersus/PluginShelf/releases'
   assert.equal(await page.locator('[data-release]').getAttribute('href'),release+'/tag/'+tag)
   assert.equal(await page.locator('.primary').getAttribute('href'),await page.locator('.action.zip').getAttribute('href'))
   for(const a of await page.locator('a[data-asset]').all()){
     const href=await a.getAttribute('href')
     assert.ok(href.startsWith('https://github.com/wondersus/PluginShelf/releases/download/'))
     const type=await a.getAttribute('data-asset')
     const name=type==='sums'?'SHA256SUMS.txt':'PluginShelf-'+tag.slice(1)+'-universal.'+type
     assert.equal(href,release+'/download/'+tag+'/'+name)
   }
   assert.deepEqual(errors,[])
   console.log(width,'导航、主题、截图、键盘、FAQ、下载入口通过')
   await page.close()
 }
}finally{await browser.close()}
