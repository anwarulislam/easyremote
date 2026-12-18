import test from 'node:test'
import assert from 'node:assert/strict'
import {localFirst,applyDirectAnswer} from '../../site/identity.mjs'

const lan='a=candidate:1 1 UDP 70 192.168.1.42 3333 typ host'
const overlay='a=candidate:2 1 UDP 60 100.75.1.40 5555 typ host'
const wan='a=candidate:3 1 UDP 10 192.0.2.42 3333 typ srflx raddr 0.0.0.0 rport 0'
const sdp=(...lines)=>['v=0','m=video 9 UDP/TLS/RTP/SAVPF 96',...lines,'a=end-of-candidates',''].join('\r\n')
test('the signed LAN route is tried before the public address and VPN',()=>{
  const {first,later}=localFirst(sdp(lan,overlay,'m=application 9 UDP/DTLS/SCTP webrtc-datachannel',wan))
  assert.ok(first.includes(lan))
  assert.ok(!first.includes(wan)&&!first.includes(overlay)&&!first.includes('end-of-candidates'))
  assert.deepEqual(later,[{candidate:overlay.slice(2),sdpMLineIndex:0},{candidate:wan.slice(2),sdpMLineIndex:1}])
})
test('do not delay direct ICE when no alternative exists',()=>{
  for(const original of [sdp(lan),sdp(wan),sdp(overlay,wan)])assert.deepEqual(localFirst(original),{first:original,later:[]})
})

test('only add the deferred candidates when the LAN check fails within an active request',async()=>{
  for(const result of ['checking','connected','completed','ended']){
    let fallback,active=true
    const added=[]
    const pc={
      iceConnectionState:'checking',
      async setRemoteDescription(description){
        assert.ok(description.sdp.includes(lan))
        assert.ok(!description.sdp.includes(wan))
      },
      async addIceCandidate(candidate){added.push(candidate.candidate)}
    }
    await applyDirectAnswer(pc,sdp(lan,wan),()=>active,(fn,ms)=>{
      assert.equal(ms,900)
      fallback=fn
    })
    assert.deepEqual(added,[])
    if(result==='ended')active=false
    else pc.iceConnectionState=result
    await fallback()
    assert.deepEqual(added,result==='checking'?[wan.slice(2)]:[])
  }
})
