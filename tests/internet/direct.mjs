// Only runs against the generated-pattern debug host. It has no input or capture adapter.
import {chromium} from '../../signaling/node_modules/playwright-core/index.mjs'
import {execFileSync,spawn} from 'node:child_process'
import {strict as assert} from 'node:assert'
import {createInterface} from 'node:readline'
import {setTimeout as delay} from 'node:timers/promises'

const origin=process.argv[2]||'http://127.0.0.1:5173'
const bin=execFileSync('swift',['build','--package-path','macos','--show-bin-path'],{encoding:'utf8'}).trim()+'/EasyRemote'
const host=spawn(bin,['--test-pattern',origin])
let id,request,prompts=0
createInterface({input:host.stdout}).on('line',line=>{
  if(line.startsWith('Online'))id=line.split(' ')[1]
  if(line.startsWith('Request ')){request=line.split(' ')[1];prompts++}
  console.log('host',line.replace(/\d{6,}/g,'***'))
})
host.stderr.on('data',()=>{})
let browser
try {
  browser=await chromium.launch({channel:'chrome',headless:true})
  const ctx=await browser.newContext({viewport:{width:1200,height:840}})
  const page=await ctx.newPage()
  page.on('pageerror',e=>console.log('Page error',e.message))
  page.on('websocket',ws=>{
    ws.on('framereceived',({payload})=>console.log('received',JSON.parse(payload).type))
    ws.on('framesent',({payload})=>console.log('sent',JSON.parse(payload).type))
  })
  await page.goto(origin)
  await page.screenshot({path:'.build/desktop.png'})
  await page.setViewportSize({width:390,height:844})
  await page.screenshot({path:'.build/mobile.png'})
  for(let i=0;i<100&&!id;i++)await delay(100)
  assert.ok(id,'host did not enroll')
  await page.fill('#id',id)
  await page.click('#connect button')
  await page.waitForSelector('#requestButton')
  for(let n=1;n<=2;n++){
    request=null
    await delay(400)
    assert.equal(prompts,n-1,'link preview triggered a request')
    await page.click('#requestButton')
    await page.waitForSelector('#ref',{timeout:6000})
    for(let i=0;i<30&&!request;i++)await delay(100)
    assert.equal(await page.innerText('#ref'),'Request '+request)
    assert.equal(await page.isVisible('#session'),false)
    if(n===1){
      const other=await ctx.newPage()
      await other.goto(page.url())
      await other.click('#requestButton')
      await other.getByText(/Mac is unavailable/).waitFor({timeout:5000})
      await other.close()
      assert.equal(prompts,1)
      assert.equal(await page.evaluate(()=>localStorage.getItem('easyremote.recents.v1')),null)
    }
    const t=Date.now()
    host.stdin.write(request+'\n')
    await page.waitForFunction(()=>document.querySelector('video').videoWidth===640 && document.querySelector('#direct').dataset.echo==='ok',null,{timeout:23000}).catch(async e=>{
      console.log('Status',await page.innerText('#feedback'),await page.getAttribute('#direct','title'))
      throw e
    })
    console.log('video + echo',n,Date.now()-t,'ms',await page.getAttribute('#direct','title'))
    assert.equal(await page.innerText('#permission'),'View only')
    if(n===2&&process.env.EASYREMOTE_TEST_OUTAGE){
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
    await page.goto(origin)
    await page.click('#computers a')
    await page.waitForSelector('#requestButton')
  }
  assert.equal(prompts,2)
  console.log('PASS · two grants for two direct sessions')
}finally{
  host.kill()
  await browser?.close()
}
