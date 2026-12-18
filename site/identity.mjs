export function normalize(value) {
  const id=String(value??'').replace(/[ -]/g,'')
  return /^[0-9]{9}$/.test(id)?id:''
}
export const display=id=>id.match(/.{3}/g).join(' ')
const storage='easyremote.recents.v1'
export function recents(){
  try {
    return JSON.parse(localStorage.getItem(storage)||'[]').filter(r=>r&&normalize(r.id)===r.id&&r.id&&typeof r.nickname==='string'&&Number.isFinite(r.time)&&typeof r.fingerprint==='string').slice(0,25)
  }catch{return []}
}
export function replace(entries){
  try { localStorage.setItem(storage, JSON.stringify(entries.slice(0,25))) }catch{}
}
export function remember(id,fingerprint){
  const rows=recents()
  replace([{id,nickname:rows.find(r=>r.id===id)?.nickname||'',time:Date.now(),fingerprint},...rows.filter(r=>r.id!==id)])
}
export function fingerprint(sdp) {
  const prints=sdp.split(/\r?\n/).filter(l=>/^a=fingerprint:/i.test(l)).map(l=>l.replace(/^a=fingerprint:sha-256 /i,'').toUpperCase())
  if(new Set(prints).size!==1||!/^(?:[0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(prints[0])||/\btyp\s+relay\b/i.test(sdp))throw Error('Invalid identity')
  return prints[0]
}
export function selected(stats){
  let pair
  for(const s of stats.values())if(s.type==='transport'&&s.selectedCandidatePairId)pair=stats.get(s.selectedCandidatePairId)
  if(!pair) for(const s of stats.values())if(s.type==='candidate-pair'&&s.selected){pair=s;break}
  if(pair?.state!=='succeeded')return null
  const kinds=[pair.localCandidateId,pair.remoteCandidateId].map(id=>stats.get(id)?.candidateType)
  if(!kinds.every(k=>['host','srflx','prflx'].includes(k)))return null
  return kinds.join(' / ')
}

// Apply only after checking the signature on the complete answer. The candidates
// held back here stay in memory for this ICE generation only.
export function localFirst(sdp){
  let index=-1,hasLocal=false
  const later=[]
  const lines=sdp.split('\r\n').filter(line=>{
    if(line.startsWith('m='))index++
    if(line==='a=end-of-candidates')return false
    if(!line.startsWith('a=candidate:')||index<0)return true
    const fields=line.split(/ +/)
    const address=fields[4]||''
    // IPv6 host addresses may be globally scoped even on the same link.
    const local=/(?:\.local$|:)|^(?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.|169\.254\.|127\.)/i.test(address)
    if(fields[7]==='host'&&local&&!/^fd7a:115c:a1e0:/i.test(address)){hasLocal=true;return true}
    later.push({candidate:line.slice(2),sdpMLineIndex:index})
    return false
  })
  if(!hasLocal||!later.length)return {first:sdp,later:[]}
  return {first:lines.join('\r\n'),later}
}

export async function applyDirectAnswer(pc,sdp,active,schedule=setTimeout){
  const {first,later}=localFirst(sdp)
  await pc.setRemoteDescription({type:'answer',sdp:first})
  if(!active()||!later.length)return
  return schedule(async()=>{
    if(!active()||['connected','completed'].includes(pc.iceConnectionState))return
    for(const candidate of later){
      if(!active())return
      // One unusable interface must not prevent checks on the rest.
      try{await pc.addIceCandidate(candidate)}catch{}
    }
  },900)
}
