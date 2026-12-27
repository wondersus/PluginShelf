import {createServer} from 'node:http'
import {readFile} from 'node:fs/promises'
import {extname} from 'node:path'
const types={'.js':'text/javascript','.css':'text/css','.html':'text/html','.svg':'image/svg+xml','.txt':'text/plain','.png':'image/png','.webp':'image/webp','.woff2':'font/woff2'}
createServer(async(req,res)=>{
 const path=req.url.split('?')[0].replace(/^\/$/,'/index.html')
 if(!/^\/(assets\/)?[\w-]+\.[a-z0-9]+$/.test(path)||!types[extname(path)])return res.writeHead(404).end()
 try{
 const file=await readFile(new URL('../dist'+path,import.meta.url))
 res.writeHead(200,{'Content-Type':types[extname(path)],'Cache-Control':'public, max-age=60'})
 res.end(file)
 }catch{res.writeHead(404).end()}
}).listen(4173,'127.0.0.1',()=>console.log('http://127.0.0.1:4173'))
