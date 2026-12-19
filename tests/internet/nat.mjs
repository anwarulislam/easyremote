// Test two independent address translators on this Mac. A browser can gather
// one socket per media section, so each source port needs its own mapping.
// Only paired local test endpoints can exchange packets. No external service.
import {createSocket} from 'node:dgram'
import {networkInterfaces} from 'node:os'
import {once} from 'node:events'
import assert from 'node:assert/strict'

export async function testNetwork(){
  const ip=Object.entries(networkInterfaces())
    .filter(([name])=>/^en\d+$/.test(name))
    .flatMap(([,addresses])=>addresses)
    .find(i=>i.family==='IPv4'&&!i.internal)?.address
  assert.ok(ip,'A live network interface is required for browser ICE')
  const sockets=[]
  // Drop only the first video timestamp on each test Mac socket. STUN,
  // DTLS, RTCP and the SCTP control channel must remain available.
  const dropFirst=process.env.EASYREMOTE_TEST_STATIC==='1'
  let dropped=0
  async function socket(address){
    const s=createSocket('udp4')
    sockets.push(s)
    s.bind(0,address)
    await once(s,'listening')
    return s
  }

  const mac={mappings:new Map(),packets:0},viewer={mappings:new Map(),packets:0}
  async function mapPort(src,port){
    const external=await socket(ip)
    let lostTimestamp
    external.on('message',async(data,source)=>{
      const outgoing=src.mappings.get(source.port)
      if(source.address!==ip||!outgoing)return
      if(dropFirst&&src===mac&&data.length>=12&&(data[0]>>6)===2&&(data[1]<192||data[1]>=224)){
        const timestamp=data.readUInt32BE(4)
        lostTimestamp??=timestamp
        if(timestamp===lostTimestamp){dropped++;return}
      }
      src.packets++
      const mapped=await outgoing
      mapped.send(data,port,ip)
    })
    return external
  }
  async function discovery(address,dst,src){
    const service=await socket(address)
    service.on('message',async(data,source)=>{
      if(source.address!==address||data.length<20||data.readUInt16BE(0)!==1||
        data.readUInt32BE(4)!==0x2112a442)return
      if(!dst.mappings.has(source.port))dst.mappings.set(source.port,mapPort(src,source.port))
      const external=await dst.mappings.get(source.port)
      const reply=Buffer.alloc(32)
      reply.writeUInt16BE(0x101)
      reply.writeUInt16BE(12,2)
      data.copy(reply,4,4,20)
      reply.writeUInt16BE(0x20,20)
      reply.writeUInt16BE(8,22)
      reply[25]=1
      reply.writeUInt16BE(external.address().port^0x2112,26)
      ip.split('.').forEach((octet,i)=>reply[28+i]=Number(octet)^data[4+i])
      service.send(reply,source.port,address)
    })
    return service.address().port
  }

  return {
    port:await discovery('127.0.0.1',mac,viewer),
    viewerURL:'stun:'+ip+':'+await discovery(ip,viewer,mac),
    verify(){
      if(dropFirst){
        assert.ok(dropped>0,'Expected to withhold the first video frame')
        console.log('PASS · static picture recovered after losing first frame',dropped)
        dropped=0
      }
      assert.ok(mac.packets>10&&viewer.packets>10,'Both mapped endpoints must carry traffic')
      console.log('PASS · bidirectional translated UDP',mac.packets,viewer.packets)
      mac.packets=viewer.packets=0
    },
    close(){for(const socket of sockets)socket.close()}
  }
}
