import {normalize,display,recents,replace,remember,fingerprint,selected,applyDirectAnswer} from './identity.mjs'
import {setViewerOffer} from '../web/codec.js'
import {inputSender,installInput} from '../web/input.js'
import {createZoom,createDesktopView} from '../web/zoom.js'
import {createMagnifier} from '../web/magnifier.js'
const $=id=>document.getElementById(id)
const params=new URL(location.href).searchParams
let id=normalize(params.get('id'))
const text=(name,s)=>$(name).textContent=s
const decode=s=>Uint8Array.from(atob(s),x=>x.charCodeAt(0))
const encode=s=>new TextEncoder().encode(s)
const hash=async data=>btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest('SHA-256',data))))
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms))
// A background page may throttle each individual timer to a second or longer.
// Use one deadline for gathering, and finish as soon as the browser reports completion.
function waitForCandidates(pc){
  if(pc.iceGatheringState==='complete')return Promise.resolve()
  return new Promise(resolve=>{
    function finish(){
      clearTimeout(timeout)
      pc.removeEventListener('icegatheringstatechange',check)
      resolve()
    }
    function check(){if(pc.iceGatheringState==='complete')finish()}
    const timeout=setTimeout(finish,6000)
    pc.addEventListener('icegatheringstatechange',check)
    check()
  })
}
const icon='<svg aria-hidden="true" viewBox="0 0 24 24" stroke="#386854" fill="none" stroke-width="1.6" stroke-linecap="round"><rect x="2" y="3.5" width="20" height="14" rx="2"/><path d="M12 18v3m-5 0h10"/></svg>'
function render(){
  const root=$('computers'),rows=recents()
  root.replaceChildren()
  $('clear').hidden=!rows.length
  if(!rows.length)root.innerHTML='<div class="empty">'+icon+'<div><strong>No recent computers</strong><p>After you connect, this browser will remember the Mac’s ID.</p></div></div>'
  for(const row of rows){
    const div=document.createElement('div')
    div.className='computer'
    div.innerHTML=icon+'<a><strong></strong><p></p></a><button>Rename</button><button>Forget</button>'
    const link=div.querySelector('a')
    link.href='/connect?id='+row.id
    link.onclick=e=>{
      if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey)return
      e.preventDefault()
      if(current)return
      $('id').value=display(row.id)
      $('connect').requestSubmit()
    }
    div.querySelector('strong').textContent=row.nickname||display(row.id)
    div.querySelector('p').textContent=(row.nickname?display(row.id)+' · ':'')+new Date(row.time).toLocaleString()
    const [rename,forget]=div.querySelectorAll('button')
    rename.onclick=()=>{
      const v=prompt('Computer nickname',row.nickname)
      if(v!==null){row.nickname=v.trim().slice(0,56);replace(rows);render()}
    }
    forget.onclick=()=>{replace(rows.filter(r=>r!==row));render()}
    root.append(div)
  }
}
$('clear').onclick=()=>{if(confirm('Forget all computers saved in this browser?')){replace([]);render()}}
render()
// A pasted link or QR scan pre-fills the ID. Only Connect or a recent computer sends a request.
if(id)$('id').value=display(id)
$('connect').onsubmit=e=>{
  e.preventDefault()
  if(current)return
  id=normalize($('id').value)
  if(!id){text('feedback','Enter the nine digits shown on the Mac.');return}
  $('id').value=display(id)
  const attempt=current=new Attempt()
  attempt.start().catch(()=>attempt.end('failed'))
}
function waiting(active){
  $('id').disabled=$('requestButton').hidden=active
  $('waiting').hidden=$('cancel').hidden=!active
  $('ref').hidden=true
  $('recent').inert=active
}
const errors={
  unavailable:'This Mac is unavailable. Check the ID and ask the host to turn on Internet sharing.',
  limited:'Too many requests. Wait a minute before trying again.',
  'access.reject':'The host declined this request.',
  'access.expired':'This request expired. A new request needs approval.',
  'access.cancel':'Request canceled.',
  failed:'A direct connection could not be established. Retry on a different network, or ask the host for a Tailscale or LAN link.',
  video:'Connected to the Mac, but no screen video arrived. Update EasyRemote on the Mac and check its Screen Recording permission, then reconnect.',
  ended:'Session ended. A new session needs fresh approval.',
  changed:'The device key has changed. Confirm the Mac’s identity with its owner and forget the saved computer before requesting again.'
}
if(params.has('result')){
  const result=params.get('result')
  if(['ended','failed','video'].includes(result))text('feedback',errors[result])
  history.replaceState(null,'','/')
}
let current
class Attempt {
  active=true
  ready=false
  approved=false
  remoteReady=false
  localReady=false
  async start(){
    waiting(true)
    text('feedback','')
    text('progress','Requesting access…')
    this.deadline=setTimeout(()=>this.end('access.expired'),55000)
    const pc=this.pc=new RTCPeerConnection({iceServers:[{urls:'stun:stun.cloudflare.com:3478'}],bundlePolicy:'max-bundle'})
    const receiver=pc.addTransceiver('video',{direction:'recvonly'})
    const codecs=RTCRtpReceiver.getCapabilities('video').codecs
    if(!codecs.some(c=>/^video\/h264$/i.test(c.mimeType))||!receiver.setCodecPreferences)throw Error('H.264 unavailable')
    receiver.setCodecPreferences(codecs.filter(c=>/^video\/(h264|rtx)$/i.test(c.mimeType)))
    const dc=this.dc=pc.createDataChannel('control',{ordered:true})
    this.mouse=pc.createDataChannel('pointer',{ordered:false,maxRetransmits:0})
    pc.ontrack=e=>{if(this.active&&e.track.kind==='video')$('screen').srcObject=new MediaStream([e.track])}
    pc.oniceconnectionstatechange=pc.onconnectionstatechange=()=>{
      if([pc.connectionState,pc.iceConnectionState].some(s=>['failed','closed','disconnected'].includes(s)))this.end(this.ready?'ended':'failed')
    }
    dc.onclose=dc.onerror=()=>this.end(this.ready?'ended':'failed')
    dc.onopen=()=>this.open().catch(()=>this.end('failed'))
    dc.onmessage=e=>{
      try{
        if(typeof e.data!=='string'||e.data.length>1024)throw Error()
        const m=JSON.parse(e.data)
        if(m.requestId!==this.requestId)throw Error()
        if(m.type==='session.ready'||m.type==='session.ping'){
          this.local=m.local===true
          text('direct',this.local?'Local':'Direct')
        }
        if(m.type==='session.end')this.end('ended')
        else if(m.type==='session.ping')this.pong=performance.now()
        else if(m.type==='session.ready'){this.remoteReady=true;this.join()}
        else if(m.type==='test.echo')$('direct').dataset.echo='ok'
      }catch(e){this.end('failed')}
    }
    this.offer=await pc.createOffer()
    this.fp=fingerprint(this.offer.sdp)
    if(!this.active)return
    const url=new URL('/v1/view?id='+id,location.href)
    url.protocol=location.protocol==='https:'?'wss:':'ws:'
    const ws=this.ws=new WebSocket(url)
    ws.onopen=()=>this.signal('access.request',{name:'',control:true,fingerprint:this.fp})
    ws.onmessage=e=>{this.message(e.data).catch(()=>this.end('failed'))}
    ws.onclose=ws.onerror=()=>{if(!this.ready&&!this.answered)this.end(this.approved?'failed':'unavailable')}
  }
  signal(type,fields={}){
    if(this.ws?.readyState===1)this.ws.send(JSON.stringify({version:1,type,requestId:this.requestId,...fields}))
  }
  direct(type,fields={}){
    if(this.dc?.readyState==='open')this.dc.send(JSON.stringify({type,requestId:this.requestId,...fields}))
  }
  async message(data){
    if(!this.active||data.length>49152)return
    const m=JSON.parse(data)
    if(m.version!==1)throw Error()
    if(m.type==='rtc.complete'&&this.answered&&m.requestId===this.requestId)return
    if(Object.hasOwn(errors,m.type))return this.end(m.type)
    if(m.type==='access.pending'&&!this.requestId){
      this.requestId=m.requestId
      this.key=decode(m.key)
      this.keyHash=await hash(this.key)
      if(!this.active)return
      const old=recents().find(r=>r.id===id)
      if(old&&old.fingerprint!==this.keyHash)return this.end('changed')
      $('ref').hidden=false
      text('ref','Request '+m.reference)
      text('progress','Waiting for approval on the Mac…')
      return
    }
    if(!this.requestId||this.requestId!==m.requestId)throw Error()
    if(m.type==='access.accept'&&!this.approved){
      this.approved=true
      this.control=m.control===true
      clearTimeout(this.deadline)
      this.deadline=setTimeout(()=>this.end('failed'),20000)
      text('progress','Approved. Checking local and Internet connections…')
      // Probe the largest Internet capture before gathering. Reuse the exact
      // offer whose DTLS fingerprint was sent with the approval request.
      await setViewerOffer(this.pc,{pixelWidth:1920,pixelHeight:1920},30,'H264',false,this.offer)
      if(!this.active)return
      await waitForCandidates(this.pc)
      if(!this.active)return
      const sdp=this.pc.localDescription.sdp
      if(fingerprint(sdp)!==this.fp||!sdp.includes('a=candidate:'))throw Error()
      this.signal('rtc.offer',{sdp})
      return
    }
    if(m.type!=='rtc.answer'||!this.approved||this.answered)throw Error()
    fingerprint(m.sdp)
    const key=await crypto.subtle.importKey('raw',this.key,{name:'ECDSA',namedCurve:'P-256'},false,['verify'])
    const fields=['easyremote-v1',location.origin,'answer',id,this.requestId,this.fp,this.control?'control':'view',await hash(encode(m.sdp))]
    if(!await crypto.subtle.verify({name:'ECDSA',hash:'SHA-256'},key,decode(m.signature),encode(fields.join('\n'))))throw Error()
    if(!this.active)return
    this.answered=true
    this.fallback=await applyDirectAnswer(this.pc,m.sdp,()=>this.active&&!this.ready)
  }
  async open(){
    for(let i=0;i<25&&this.active&&!this.pair;i++){
      this.pair=selected(await this.pc.getStats())
      if(!this.pair)await delay(100)
    }
    if(!this.pair||!this.answered||!this.active)throw Error()
    this.localReady=true
    this.direct('session.ready')
    this.join()
  }
  join(){
    if(this.ready||!this.active||!this.localReady||!this.remoteReady)return
    this.ready=true
    this.pong=performance.now()
    clearTimeout(this.deadline)
    this.pulse=setInterval(async()=>{
      try{
        if(performance.now()-this.pong>=6000||!selected(await this.pc.getStats()))return this.end('ended')
        this.direct('session.ping')
      }catch{this.end('ended')}
    },2000)
    $('session').hidden=false
    $('home').hidden=true
    $('direct').title=this.pair
    text('permission',this.control?'View & control':'View only')
    if(location.hostname==='127.0.0.1'||location.hostname==='localhost'||new URL(location.href).searchParams.has('test'))this.direct('test.echo')
    const quality=low=>{
      $('quality').setAttribute('aria-pressed',String(low))
      text('quality',low?'SD':'HD')
      this.direct('video.quality',{low})
    }
    $('quality').onclick=()=>{
      clearTimeout(this.retrySD)
      quality($('quality').getAttribute('aria-pressed')!=='true')
    }
    const video=$('screen')
    const seen=()=>{
      if(!this.active||this.hasPicture||!video.videoWidth||video.readyState<2)return
      this.hasPicture=true
      this.clearStartup()
      remember(id,this.keyHash)
      render()
    }
    video.onplaying=video.onloadeddata=seen
    // A static Mac may have no new capture to send after a lost keyframe.
    // Older hosts understand the SD request and will rebuild their encoder.
    this.refresh=setInterval(()=>{
      seen()
      if(this.active&&!this.hasPicture)this.direct('video.keyframe')
    },1500)
    this.retrySD=setTimeout(()=>{
      seen()
      if(this.active&&!this.hasPicture)quality(true)
    },4000)
    this.videoTimeout=setTimeout(()=>{
      seen()
      if(!this.hasPicture)this.end('video')
    },12000)
    seen()
    video.muted=true
    video.play().catch(()=>{})
    const stage=$('stage'),touch=matchMedia('(pointer: coarse)').matches||navigator.maxTouchPoints>0
    const zoom=touch?createZoom(stage,video):createDesktopView(stage,video,$('desktopExtent'),()=>1)
    if(!touch)zoom.setViewMode('fit')
    let mode='trackpad'
    const sender=inputSender(this.dc,this.mouse)
    this.input=installInput({stage,zoom,touchViewer:touch,touchCursor:$('touchCursor'),
      magnifier:touch?createMagnifier($('cursorMagnifier'),video,zoom):null,softKeyboard:$('softKeyboard'),
      mode:()=>mode,getHost:()=>({platform:'macos'}),cancelPending:()=>sender.cancelPending(),
      send:event=>{
        if(!this.active||!this.hasPicture||!this.control||this.dc.bufferedAmount>65536)return false
        if(event.type==='text'){
          for(const character of event.text)this.dc.send(JSON.stringify({type:'input.text',requestId:this.requestId,text:character}))
          return true
        }
        if(['key','pointer','wheel'].includes(event.type))return sender(event)
        return false
      }})
    if(touch&&this.control){
      $('keyboard').hidden=$('mode').hidden=false
      $('keyboard').onclick=()=>this.input.openSoftKeyboard()
      $('mode').onclick=()=>{mode=mode==='trackpad'?'direct':'trackpad';text('mode',mode==='trackpad'?'Trackpad':'Touch');this.input.showCursor()}
      video.addEventListener('resize',()=>this.input.showCursor())
    }
    stage.focus()
  }
  clearStartup(){
    clearInterval(this.refresh)
    clearTimeout(this.retrySD)
    clearTimeout(this.videoTimeout)
  }
  end(reason){
    if(!this.active)return
    this.active=false
    this.clearStartup()
    $('screen').onplaying=$('screen').onloadeddata=null
    clearTimeout(this.deadline);clearTimeout(this.fallback);clearInterval(this.pulse)
    this.input?.releaseAll(false)
    this.direct('session.end')
    this.signal('access.cancel')
    this.ws?.close()
    this.pc?.close()
    $('screen').srcObject=null
    $('session').hidden=true
    $('home').hidden=false
    waiting(false)
    text('feedback',errors[reason]||errors.failed)
    current=null
    // Dispose of the private viewer's global input listeners after a session.
    if(this.ready&&!this.leaving)location.replace('/?result='+(['ended','video'].includes(reason)?reason:'failed'))
  }
}
$('requestButton').disabled=false
$('cancel').onclick=()=>current?.end('access.cancel')
$('end').onclick=()=>current?.end('ended')
addEventListener('pagehide',()=>{
  if(current){current.leaving=true;current.end('ended')}
})
addEventListener('pageshow',e=>{if(e.persisted)location.reload()})
