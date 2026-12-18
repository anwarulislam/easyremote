import {fileURLToPath} from 'node:url'
import {copyFileSync, readFileSync,writeFileSync,mkdirSync} from 'node:fs'
import {execFileSync} from 'node:child_process'
import {build} from '../signaling/node_modules/esbuild/lib/main.js'
process.chdir(fileURLToPath(new URL('../',import.meta.url)))
const target='signaling/public/'
mkdirSync(target,{recursive:true})
const revision=execFileSync('git',['rev-parse','HEAD'],{encoding:'utf8'}).trim()
const html=readFileSync('site/index.html','utf8').replaceAll('REVISION',revision)
for(const name of ['index.html','connect.html'])writeFileSync(target+name,html)
for(const file of ['site/site.css','site/devices.svg','site/_headers','web/icon.svg'])copyFileSync(file,target+file.split('/')[1])
const style=readFileSync('web/style.css','utf8')
const shared=[['#stage {','#screen.kb-pan {'],['#softKeyboard {','dialog {'],['#cursorMagnifier {','@media (prefers-reduced-motion: reduce)']].map(([start,end])=>{
 const from=style.indexOf(start),to=style.indexOf(end,from)
 if(from<0||to<0)throw Error('Viewer CSS changed')
 return style.slice(from,to)
})
writeFileSync(target+'shared.css',shared.join('\n'))
await build({absWorkingDir:process.cwd(),entryPoints:['site/viewer.js'],bundle:true,format:'esm',outfile:target+'viewer.js',minify:true})
