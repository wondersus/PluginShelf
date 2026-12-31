const $=query=>document.querySelector(query)
const $$=query=>[...document.querySelectorAll(query)]
const root=document.documentElement, prefersDark=matchMedia('(prefers-color-scheme: dark)')
const reduced=matchMedia('(prefers-reduced-motion: reduce)')
let chosen=['dark','light'].includes(root.dataset.initialMode)?root.dataset.initialMode:'system'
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
document.addEventListener('focusin',e=>{
  if(!$('#modes').hidden&&!e.target.closest('.appearance'))popup(null)
  if($('#nav').classList.contains('open')&&!e.target.closest('#menu,#nav'))popup(null)
})
matchMedia('(max-width:680px)').addEventListener('change',()=>popup(null))
const preview=$('.window')
let shot=$('.window img')
const rail=$('.switch'),views=$$('[data-view]')
function markView(name){
  for(const b of views)b.setAttribute('aria-pressed',b.dataset.view===name)
}
let request=0
for(const b of views)b.onclick=async()=>{
  const id=++request,name=b.dataset.view
  markView(name)
  if(preview.dataset.image===name)return
  const next=new Image(Number(shot.getAttribute('width')),Number(shot.getAttribute('height')))
  next.alt=shot.alt
  next.sizes=shot.sizes
  next.srcset=b.dataset.srcset
  next.src='./assets/'+name+'.webp'
  try{await next.decode()}catch{
    if(id===request)markView(preview.dataset.image)
    return
  }
  if(id!==request)return
  preview.querySelector('.outgoing')?.remove()
  const previous=shot
  preview.insertBefore(next,previous)
  shot=next
  preview.href=next.src
  preview.dataset.image=name
  if(reduced.matches)previous.remove()
  else{
    previous.className='outgoing'
    previous.alt=''
    const fade=previous.animate([{opacity:1},{opacity:0}],{duration:300,easing:'cubic-bezier(.22,.65,.25,1)',fill:'forwards'})
    fade.finished.then(()=>previous.remove(),()=>previous.remove())
  }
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
const compact=matchMedia('(max-width:940px)')
let active=0
function selectTopic(index){
  active=index
  topics.forEach((b,j)=>{
    b.setAttribute('aria-expanded',active===j)
    if(!compact.matches&&active===j)b.setAttribute('aria-disabled','true')
    else b.removeAttribute('aria-disabled')
    $('#desc'+j).hidden=$('#shot'+j).hidden=active!==j
  })
}
compact.addEventListener('change',()=>selectTopic(active<0?0:active))
topics.forEach((button,i)=>{
  button.disabled=false
  button.onclick=()=>{
    if(active===i&&!compact.matches)return
    selectTopic(active===i?-1:i)
    if(!compact.matches||active<0)return
    const box=button.closest('.topic').getBoundingClientRect()
    if(box.top<0||box.bottom>innerHeight)button.scrollIntoView({block:'start'})
  }
  button.onkeydown=e=>{
    if(!['ArrowUp','ArrowDown','Home','End'].includes(e.key))return
    e.preventDefault()
    const index=e.key==='Home'?0:e.key==='End'?topics.length-1:
      (i+(e.key==='ArrowUp'?-1:1)+topics.length)%topics.length
    topics[index].focus({preventScroll:true})
    if(active!==index)topics[index].click()
    if(!compact.matches)topics[index].scrollIntoView({block:'nearest'})
  }
})
selectTopic(0)

const dialog=$('dialog'),viewer=$('.viewer'),canvas=$('.canvas'),photo=$('.canvas img')
const magnify=$('.magnify')
function setScale(large,event){
  const rect=photo.getBoundingClientRect()
  const point=event?.detail && event.target===photo
  const x=point?(event.clientX-rect.left)/rect.width:.5
  const y=point?(event.clientY-rect.top)/rect.height:.5
  viewer.classList.toggle('large',large)
  canvas.setAttribute('aria-label',large?'适应窗口':'放大截图')
  magnify.setAttribute('aria-pressed',large)
  $('.magnify span:last-child').textContent=large?'适应窗口':'放大'
  $('.magnify .symbol').textContent=large?'expand_content':'add'
  viewer.scrollLeft=large?x*photo.offsetWidth-viewer.clientWidth/2:0
  viewer.scrollTop=large?y*photo.offsetHeight-viewer.clientHeight/2:0
}
for(const link of $$('.zoom')) link.onclick=e=>{
  if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey||!dialog.showModal)return
  e.preventDefault()
  const img=link.querySelector('img')
  $('#caption').textContent=link===preview?'插件库 · '+(preview.dataset.image==='library'?'深色':'浅色'):
    link.closest('.topic').querySelector('.label').textContent
  photo.alt=img.alt
  photo.width=Number(img.getAttribute('width'))
  photo.height=Number(img.getAttribute('height'))
  photo.src=link.href
  dialog.showModal()
  setScale(false)
}
// 触屏与触控板使用系统滚动，鼠标放大后也可以拖动画面。
let dragged=false
canvas.onpointerdown=e=>{
  dragged=false
  if(e.button!==0||e.pointerType!=='mouse'||!viewer.classList.contains('large'))return
  const left=viewer.scrollLeft,top=viewer.scrollTop
  canvas.setPointerCapture(e.pointerId)
  canvas.onpointermove=move=>{
    if(move.pointerId!==e.pointerId)return
    const dx=move.clientX-e.clientX,dy=move.clientY-e.clientY
    if(!dragged&&Math.hypot(dx,dy)<4)return
    dragged=true
    viewer.classList.add('panning')
    viewer.scrollTo(left-dx,top-dy)
  }
  canvas.onlostpointercapture=()=>{
    viewer.classList.remove('panning')
    canvas.onpointermove=null
  }
}
magnify.onclick=canvas.onclick=e=>{
  if(dragged&&e.detail&&e.currentTarget===canvas)return
  setScale(!viewer.classList.contains('large'),e)
}
dialog.onclose=()=>{
  if(!dialog.open)photo.src=$('.brand img').src
}
dialog.onclick=e=>{
  if(e.target===dialog||e.target===viewer||e.target.closest('.close'))dialog.close()
}
root.classList.add('ready')
