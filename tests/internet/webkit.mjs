import {execFileSync,spawn} from 'node:child_process'
import {createInterface} from 'node:readline'
import {once} from 'node:events'
import {mkdirSync} from 'node:fs'

const origin=process.argv[2]||'http://127.0.0.1:5173'
mkdirSync('.build',{recursive:true})
execFileSync('swiftc',['tests/internet/WebKitViewer.swift','-o','.build/website-test'])
const host=spawn(process.env.EASYREMOTE_TEST_BIN||execFileSync('swift',['build','--package-path','macos','--show-bin-path'],{encoding:'utf8'}).trim()+'/EasyRemote',['--test-pattern',origin])
let expected,actual,browser,n=0
// Approve only the disposable generated-pattern process and only matching references.
const done=setTimeout(()=>{host.kill();browser?.kill();process.exit(1)},85000)
function go(){
 if(actual && actual===expected){
   n++;host.stdin.write(actual+'\n');actual=expected=null
 }
}
function lines(child,cb){
 child.stderr.on('data',()=>{})
 createInterface({input:child.stdout}).on('line',line=>{
   console.log(line.replace(/\d{6,}/g,'***'))
   cb(line)
 })
}
lines(host,async s=>{
  if(s.startsWith('Online')&&!browser){
    browser=spawn('.build/website-test',[s.split(' ')[1],origin])
    lines(browser,t=>{if(t.startsWith('Request ')){actual=t.split(' ')[1];go()}})
    const [exit]=await once(browser,'exit')
    host.kill();clearTimeout(done)
    process.exitCode=exit===0&&n===2?0:1
  }
  if(s.startsWith('Request ')){expected=s.split(' ')[1];go()}
})
