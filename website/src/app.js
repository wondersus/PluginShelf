import {parseRelease} from './release.js'
const $=query=>document.querySelector(query)
const $$=query=>[...document.querySelectorAll(query)]
const root=document.documentElement, prefersDark=matchMedia('(prefers-color-scheme: dark)')
const reduced=matchMedia('(prefers-reduced-motion: reduce)')
let chosen=root.dataset.initialMode||'system'
let transition
function theme(){
  const dark=chosen==='dark'||chosen==='system'&&prefersDark.matches
  const next=dark?'dark':'light'
  transition?.skipTransition()
  const apply=()=>{
    root.dataset.theme=next
    $('#mode span').textContent=dark?'light_mode':'dark_mode'
    $('meta[name="theme-color"]').content=getComputedStyle(root).getPropertyValue('--surface').trim()
    for(const b of $$('#modes [data-mode]')) b.setAttribute('aria-pressed',b.dataset.mode===chosen)
  }
  if(root.dataset.theme===next||reduced.matches||document.hidden)return apply()
  if(document.startViewTransition){
    const job=document.startViewTransition(apply)
    transition=job
    job.finished.then(()=>{if(transition===job)transition=null})
  }else{
    root.classList.add('blend')
    apply()
  }
}
theme()
prefersDark.addEventListener('change',theme)
reduced.addEventListener('change',()=>{if(reduced.matches)transition?.skipTransition()})
function popup(which){
  $('#nav').classList.toggle('open',which==='menu')
  $('#menu').setAttribute('aria-expanded',which==='menu')
  $('#menu').setAttribute('aria-label',which==='menu'?'关闭导航':'打开导航')
  $('#menu span').textContent=which==='menu'?'close':'menu'
  $('#modes').hidden=which!=='mode'
  $('#mode').setAttribute('aria-expanded',which==='mode')
}
document.addEventListener('click',e=>{
  const button=e.target.closest('#mode,#menu')
  const item=e.target.closest('#modes [data-mode]')
  if(item){
    popup(null)
    chosen=item.dataset.mode; theme()
    try{localStorage.setItem('ps-theme',chosen)}catch{}
    $('#mode').focus()
  }
  popup(button?.getAttribute('aria-expanded')==='false'?button.id:null)
  if(button?.id==='menu'&&$('#nav').classList.contains('open')) $('#nav a').focus()
})
document.addEventListener('keydown',e=>{
  if(e.key==='Escape'){
    $('header [aria-expanded=true]')?.focus()
    popup(null)
  }
})
document.addEventListener('focusin',e=>{if(!e.target.closest('header'))popup(null)})
matchMedia('(max-width:680px)').addEventListener('change',()=>popup(null))
const preview=$('.window'),shot=$('.window img')
const rail=$('.switch'),views=$$('[data-view]')
function markView(name){
  for(const b of views)b.setAttribute('aria-pressed',b.dataset.view===name)
}
let request=0
for(const b of views)b.onclick=async()=>{
  const id=++request,name=b.dataset.view
  markView(name)
  if(preview.dataset.image===name)return
  const next=new Image()
  next.src='./assets/'+name+'.webp'
  try{await next.decode()}catch{
    if(id===request)markView(preview.dataset.image)
    return
  }
  if(id!==request)return
  preview.querySelector('.outgoing')?.remove()
  if(!reduced.matches){
    const previous=shot.cloneNode()
    previous.className='outgoing'
    previous.alt=''
    previous.removeAttribute('srcset')
    previous.src=shot.currentSrc
    preview.append(previous)
    const fade=previous.animate([{opacity:1},{opacity:0}],{duration:300,easing:'cubic-bezier(.22,.65,.25,1)',fill:'forwards'})
    fade.finished.then(()=>previous.remove(),()=>previous.remove())
  }
  preview.dataset.image=name
  shot.removeAttribute('srcset')
  shot.src=next.src
}
function activateView(view){
  view.focus({preventScroll:true})
  view.click()
}
rail.onpointerdown=e=>{
  if(!e.isPrimary||e.button!==0)return
  const bounds=rail.getBoundingClientRect()
  const position=x=>(x-bounds.left)/bounds.width
  rail.setPointerCapture(e.pointerId)
  rail.onpointermove=move=>{
    if(move.pointerId!==e.pointerId)return
    if(!rail.classList.contains('dragging')&&Math.abs(move.clientX-e.clientX)<3)return
    const fraction=Math.max(0,Math.min(1,position(move.clientX)*2-.5))
    rail.classList.add('dragging')
    rail.style.setProperty('--drag',fraction*100+'%')
  }
  rail.onpointerup=up=>{
    if(up.pointerId!==e.pointerId)return
    if(up.clientY>=bounds.top-12&&up.clientY<=bounds.bottom+12)
      activateView(views[position(up.clientX)<.5?0:1])
  }
  rail.onlostpointercapture=()=>{
    rail.onpointermove=rail.onpointerup=null
    rail.classList.remove('dragging')
    rail.style.removeProperty('--drag')
  }
}
rail.onkeydown=e=>{
  if(!['ArrowRight','ArrowLeft'].includes(e.key))return
  e.preventDefault()
  activateView(views[e.key==='ArrowLeft'?0:1])
}
const topics=$$('.topic button')
topics.forEach((button,i)=>{
 button.onclick=()=>{
  if(button.getAttribute('aria-expanded')==='true')return
  topics.forEach((b,j)=>{
    b.setAttribute('aria-expanded',i===j)
    $('#desc'+j).hidden=$('#shot'+j).hidden=i!==j
  })
  if(matchMedia('(max-width:940px)').matches&&$('.stage').getBoundingClientRect().bottom<100)
    $('.stage').scrollIntoView({block:'start'})
 }
 button.onkeydown=e=>{
  if(!['ArrowUp','ArrowDown'].includes(e.key))return
  e.preventDefault()
  const next=topics[(i+(e.key==='ArrowUp'?-1:1)+topics.length)%topics.length]
  next.focus();next.click()
 }
})
const dialog=$('dialog')
for(const b of $$('.zoom')) b.onclick=()=>{
  const img=$('dialog img')
  img.alt=b.querySelector('img').alt
  img.src='./assets/'+b.dataset.image+'.webp'
  dialog.showModal()
  dialog.scrollLeft=0
}
dialog.onclick=e=>{if(e.target===dialog||e.target.closest('button'))dialog.close()}
async function sync(){
 if (Date.now()-Number(root.dataset.checked)<6*3600_000) return
 const tag=$('[data-version]').textContent
 const key='release-'+tag
 let value
 try{
   const cached=JSON.parse(localStorage.getItem(key))
   if(Date.now()-cached?.when<3600000)value=cached.data
 }catch{}
 if(!value){
   const response=await fetch('https://api.github.com/repos/wondersus/PluginShelf/releases/latest',{credentials:'omit',referrerPolicy:'no-referrer',signal:AbortSignal.timeout(4500)})
   if(!response.ok)return
   value=await response.json()
   if(parseRelease(value)){
     try{localStorage.setItem(key,JSON.stringify({when:Date.now(),data:value}))}catch{}
   }
 }
 const r=parseRelease(value)
 if(!r||r.tag.localeCompare(tag,'en',{numeric:true})<=0)return
 for(const b of $$('[data-version]'))b.textContent=r.tag
 for(const note of $$('[data-release]'))note.href=r.url
 for(const a of $$('[data-asset]'))a.href=a.dataset.asset==='sums'?r.sums:r[a.dataset.asset].href
 for(const el of $$('[data-bytes]'))el.textContent=(r[el.dataset.bytes].size/1e6).toFixed(2)+' MB'
}
window.addEventListener('load',()=>sync().catch(()=>{}))
