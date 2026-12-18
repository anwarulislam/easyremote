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
