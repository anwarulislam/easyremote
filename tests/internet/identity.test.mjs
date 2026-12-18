import test from 'node:test'
import assert from 'node:assert/strict'
import { normalize, display, selected, fingerprint, recents, remember, replace } from '../../site/identity.mjs'

test('IDs keep leading zeros and reject invalid input',()=>{
  assert.equal(normalize('012 345-678'),'012345678')
  assert.equal(display('012345678'),'012 345 678')
  for(const id of ['abcdefghi','12345678','0123456789','012345678\n'])assert.equal(normalize(id),'')
})
test('recents store only a device pin and user metadata, deduplicate, rename and clear',()=>{
  const m=new Map()
  globalThis.localStorage={getItem:k=>m.get(k),setItem:(k,v)=>m.set(k,v)}
  const id='012345678'
  remember(id,'pin')
  replace([{...recents()[0],nickname:'Studio'}])
  remember(id,'pin')
  const [row]=recents()
  assert.equal(row.nickname,'Studio')
  assert.deepEqual(Object.keys(row).sort(),['fingerprint','id','nickname','time'])
  assert.equal(recents().length,1)
  replace([])
  assert.deepEqual(recents(),[])
  delete globalThis.localStorage
})
test('no different fingerprint, missing pair or relay can be accepted',()=>{
  const fp=Array(32).fill('00').join(':')
  const sdp='a=fingerprint:sha-256 '+fp
  assert.equal(fingerprint(sdp),fp)
  assert.throws(()=>fingerprint(sdp+'\na=candidate:foo typ relay'))
  assert.throws(()=>fingerprint(sdp+'\n'+sdp.replace('00','01')))
  const stats=new Map()
  assert.equal(selected(stats),null)
  stats.set('t',{type:'transport',selectedCandidatePairId:'pair'})
  stats.set('pair',{state:'succeeded',localCandidateId:'a',remoteCandidateId:'b'})
  stats.set('a',{candidateType:'srflx'})
  stats.set('b',{candidateType:'relay'})
  assert.equal(selected(stats),null)
  stats.set('b',{candidateType:'prflx'})
  assert.equal(selected(stats),'srflx / prflx')
})
