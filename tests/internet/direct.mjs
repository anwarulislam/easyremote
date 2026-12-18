// Only runs against the generated-pattern debug host. It has no input or capture adapter.
import {chromium,firefox} from '../../signaling/node_modules/playwright-core/index.mjs'
import {execFileSync,spawn} from 'node:child_process'
import {mkdirSync} from 'node:fs'
import {resolve} from 'node:path'
import {strict as assert} from 'node:assert'
import {createInterface} from 'node:readline'
import {setTimeout as delay} from 'node:timers/promises'

const blocked=!!process.env.EASYREMOTE_TEST_BLOCKED
const useFirefox=process.env.EASYREMOTE_BROWSER==='firefox'
const home=resolve('.build/firefox-test')
mkdirSync('.build',{recursive:true})
if(useFirefox){
  for(const folder of ['Library/Application Support/Firefox','Library/Caches/Firefox','tmp'])
    mkdirSync(resolve(home,folder),{recursive:true})
}
const origin=process.argv[2]||'http://127.0.0.1:5173'
const bin=execFileSync('swift',['build','--package-path','macos','--show-bin-path'],{encoding:'utf8'}).trim()+'/EasyRemote'
const host=spawn(bin,['--test-pattern',origin])
let id,request,prompts=0,onlineCount=0
createInterface({input:host.stdout}).on('line',line=>{
  if(line.startsWith('Online')){id=line.split(' ')[1];onlineCount++}
  if(line.startsWith('Request ')){request=line.split(' ')[1];prompts++}
  console.log('host',line.replace(/\d{6,}/g,'***'))
})
host.stderr.on('data',()=>{})
let browser
try {
  if(useFirefox){
    // Firefox on a Mac with no existing profiles needs an application support directory.
    const env={...process.env,HOME:home,CFFIXED_USER_HOME:home,TMPDIR:resolve(home,'tmp')}
    browser=await firefox.launch({headless:true,env})
  }else browser=await chromium.launch({channel:'chrome',headless:true})
  const ctx=await browser.newContext({viewport:{width:1200,height:840}})
  // Simulate an ICE gatherer with no viable addresses, without modifying the OS network.
  if(blocked)await ctx.addInitScript(()=>{
    window.RTCPeerConnection=class NoCandidates extends RTCPeerConnection{
      get localDescription(){
        const d=super.localDescription
        return d&&{type:d.type,sdp:d.sdp.replace(/^a=candidate:.*$/gm,'')}
      }
    }
  })
  const page=await ctx.newPage()
  page.on('pageerror',e=>console.log('Page error',e.message))
  page.on('websocket',ws=>{
    function frame(direction,payload){
      const m=JSON.parse(payload)
      if(m.type==='access.request'){
        assert.equal(m.control,true)
        assert.equal(m.name,'')
      }
      const candidates=m.sdp?[...new Set([...m.sdp.matchAll(/ typ (srflx|relay|prflx|host)/g)].map(match=>match[1]))]:[]
      console.log(direction,m.type,payload.length,'bytes',...candidates)
      assert.ok(!candidates.includes('relay'))
    }
    ws.on('framereceived',({payload})=>frame('received',payload))
    ws.on('framesent',({payload})=>frame('sent',payload))
  })
  const homeURL=origin+'/?test'
  await page.goto(homeURL)
  await page.screenshot({path:'.build/desktop.png'})
  await page.setViewportSize({width:390,height:844})
  await page.screenshot({path:'.build/mobile.png'})
  for(let i=0;i<100&&!id;i++)await delay(100)
  assert.ok(id,'host did not enroll')
  assert.equal(await page.locator('input[type=checkbox],#name,#request').count(),0)
  await page.goto(origin+'/connect?id='+id)
  assert.equal((await page.inputValue('#id')).replaceAll(' ',''),id)
  await delay(450)
  assert.equal(prompts,0,'link preview triggered a request')
  await page.goto(homeURL)
  for(let n=1;n<=(blocked?1:2);n++){
    request=null
    assert.equal(prompts,n-1,'auto request without a click')
    if(n===1){
      await page.fill('#id',id.slice(0,3)+'-'+id.slice(3,6)+' '+id.slice(6))
      await page.click('#requestButton')
    }else{
      await page.click('#computers a')
    }
    assert.equal(page.url(),homeURL,'Connect should stay on the homepage')
    await page.waitForSelector('#ref',{timeout:6000})
    for(let i=0;i<30&&!request;i++)await delay(100)
    assert.equal(await page.innerText('#ref'),'Request '+request)
    assert.equal(await page.isVisible('#session'),false)
    if(n===1){
      const other=await ctx.newPage()
      await other.goto(origin+'/connect?id='+id)
      await other.click('#requestButton')
      await other.getByText(/Mac is unavailable/).waitFor({timeout:5000})
      await other.close()
      assert.equal(prompts,1)
      assert.equal(await page.evaluate(()=>localStorage.getItem('easyremote.recents.v1')),null)
    }
    const t=Date.now()
    host.stdin.write(request+'\n')
    if(blocked){
      await page.getByText(/direct connection could not be established/).waitFor({timeout:24000})
      assert.equal(await page.isVisible('#session'),false)
      assert.equal(await page.evaluate(()=>localStorage.getItem('easyremote.recents.v1')),null)
      console.log('PASS · no direct path, no desktop and no saved grant')
      break
    }
    await page.waitForFunction(()=>document.querySelector('video').videoWidth===640 && document.querySelector('#direct').dataset.echo==='ok',null,{timeout:23000}).catch(async e=>{
      console.log('Status',await page.innerText('#feedback'),await page.getAttribute('#direct','title'))
      throw e
    })
    const route=await page.innerText('#direct')
    console.log('video + echo',n,Date.now()-t,'ms',route,await page.getAttribute('#direct','title'))
    if(process.env.EASYREMOTE_EXPECT_LOCAL)assert.equal(route,'Local')
    assert.equal(await page.innerText('#permission'),'View only')
    if(n===1){
      await page.click('#quality')
      await page.waitForFunction(()=>document.querySelector('video').videoWidth===320,null,{timeout:4000})
      await page.click('#quality')
      await page.waitForFunction(()=>document.querySelector('video').videoWidth===640,null,{timeout:4000})
      console.log('PASS · direct quality switching')
    }
    if(n===1&&process.env.EASYREMOTE_TEST_OUTAGE){
      const before=await page.evaluate(()=>document.querySelector('video').currentTime)
      await delay(7200)
      const after=await page.evaluate(()=>document.querySelector('video').currentTime)
      assert.ok(after-before>5)
      assert.ok(await page.isVisible('#session'))
      console.log('PASS · video while signaling disconnected')
    }
    await delay(600)
    assert.equal(await page.evaluate(()=>JSON.parse(localStorage.getItem('easyremote.recents.v1')).length),1)
    await page.click('#end')
    await page.getByText(/Session ended/).waitFor()
    if(n===1){
      for(let i=0;i<160&&onlineCount<2;i++)await delay(100)
      assert.ok(onlineCount>=2,'availability did not return')
    }
    await page.goto(homeURL)
    if(n===1){
      page.once('dialog',d=>d.accept('Studio'))
      await page.click('#computers button')
    }
    await page.getByText('Studio',{exact:true}).waitFor({timeout:2000})
  }
  if(!blocked){assert.equal(prompts,2);console.log('PASS · two grants for two direct sessions')}
}finally{
  host.kill()
  await browser?.close()
}
