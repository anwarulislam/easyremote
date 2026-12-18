import XCTest
import CryptoKit
@testable import EasyRemote

final class InternetTests: XCTestCase {
    func testOnlyAuthorizedInputAndOnlyMotionOnUnreliableChannel() {
        let key = Data([5,0,0,4] + Array("KeyA".utf8))
        for bits in 0..<32 {
            let gate = InternetInputGate(granted:bits&1 != 0, ready:bits&2 != 0, unlocked:bits&4 != 0,
                                         accessible:bits&8 != 0, secure:bits&16 != 0)
            XCTAssertEqual(gate.decode(key,reliable:true) != nil, bits == 15)
            XCTAssertNil(gate.decode(key,reliable:false))
            XCTAssertNil(gate.decode(Data("{\"type\":\"key\"}".utf8),reliable:true))
        }
    }
    func testLocalCandidatesHaveAHeadStartWithinOneSession() {
        let route = LocalRoute()
        let local = "a=candidate:1 1 UDP 50 device.local 1234 typ host"
        let other = "a=candidate:2 1 UDP 20 192.0.2.42 1234 typ srflx"
        let end = "a=end-of-candidates"
        let sdp = ["v=0", "m=video 9 UDP/TLS/RTP/SAVPF 96", local, "m=application 9 UDP/DTLS/SCTP webrtc-datachannel", other, end, ""].joined(separator: "\r\n")
        let candidates = route.stage(sdp)
        XCTAssertTrue(candidates.localHostsOnly)
        XCTAssertTrue(candidates.first.contains(local))
        XCTAssertFalse(candidates.first.contains(other))
        XCTAssertFalse(candidates.first.contains(end))
        XCTAssertEqual(candidates.later.first?.index, 1)
        XCTAssertEqual(candidates.later.first?.sdp, String(other.dropFirst(2)))
        let publicOnly = sdp.replacingOccurrences(of: local, with: "")
        XCTAssertEqual(route.stage(publicOnly).first, publicOnly)
        XCTAssertTrue(route.stage(publicOnly).later.isEmpty)
        XCTAssertFalse(route.stage(publicOnly).localHostsOnly)
        XCTAssertFalse(route.onLink("device.invalid"))
    }
    func testHostBinding() throws {
        let device = DeviceKey(key:DeviceKey.Key())
        let proof = try device.sign("https://remote.anwar.bd","host","012345678","44c5c56e-6422-4efc-916e-8d664c781f87","PUBLIC")
        let signature = try P256.Signing.ECDSASignature(rawRepresentation:XCTUnwrap(Data(base64Encoded:proof)))
        let url = URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("../../../shared/protocol/vectors.json")
        let fixture = try JSONDecoder().decode([String:String].self,from:Data(contentsOf:url))
        let bytes = Data(try XCTUnwrap(fixture["challenge"]).utf8)
        XCTAssertTrue(device.key.publicKey.isValidSignature(signature,for:bytes))
        XCTAssertFalse(device.key.publicKey.isValidSignature(signature,for:bytes + Data([0])))
    }
}
