import {createServer} from 'node:http'
import {createReadStream} from 'node:fs'
import {stat} from 'node:fs/promises'
import {basename,extname} from 'node:path'
import {files} from './release.mjs'

const types={'.js':'text/javascript','.css':'text/css','.html':'text/html','.svg':'image/svg+xml','.txt':'text/plain','.png':'image/png','.webp':'image/webp','.woff2':'font/woff2','.dmg':'application/x-apple-diskimage','.pkg':'application/octet-stream'}
createServer(async(req,res)=>{
 const path=req.url.split('?')[0].replace(/^\/$/,'/index.html')
 const download=files.includes('.'+path)
 const type=types[extname(path)]
 if(!download && (!/^\/(assets\/)?[\w-]+\.[a-z0-9]+$/.test(path)||!type))return res.writeHead(404).end()
 try{
   const file=new URL('../dist'+path,import.meta.url)
   const {size}=await stat(file)
   if(download)res.setHeader('Content-Disposition',`attachment; filename="${basename(path)}"`)
   res.writeHead(200,{'Content-Type':type,'Content-Length':size,'Cache-Control':'no-cache'})
   if(req.method==='HEAD')return res.end()
   createReadStream(file).on('error',()=>res.destroy()).pipe(res)
 }catch{res.writeHead(404).end()}
}).listen(4173,'127.0.0.1',()=>console.log('http://127.0.0.1:4173'))
