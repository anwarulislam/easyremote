import XCTest
import CryptoKit
@testable import EasyRemote

final class InternetTests: XCTestCase {
    func testLargeDisplayFitsNegotiatedH264Level() {
        let (_, limited) = TailRTCSession.resolveH264ProfileAndLimits("64001f")
        let size = InternetVideoSize(width: 1920, height: 1200, limits: limited)
        XCTAssertEqual(size.width, 1200)
        XCTAssertEqual(size.height, 750)
        XCTAssertEqual(size.dimensions(low: true).width, 600)
        XCTAssertEqual(size.dimensions(low: true).height, 374)
        let (_, capable) = TailRTCSession.resolveH264ProfileAndLimits("640032")
        let full = InternetVideoSize(width: 1920, height: 1200, limits: capable)
        XCTAssertEqual(full.width, 1920)
        XCTAssertEqual(full.height, 1200)
    }

    func testInternetQualityModesStayInsideFrameAndRateLimits() {
        for level in H264HighLevel.formats.values {
            for (width, height) in [(1080, 1920), (1920, 1200), (5120, 2880), (640, 360)] {
                let size = InternetVideoSize(width: width, height: height, limits: level.captureLimits)
                for low in [false, true] {
                    let (w, h) = size.dimensions(low: low)
                    XCTAssertEqual(w % 2, 0)
                    XCTAssertEqual(h % 2, 0)
                    XCTAssertLessThanOrEqual(w, min(width, 1920))
                    XCTAssertLessThanOrEqual(h, min(height, 1920))
                    let blocks = ((w + 15) / 16) * ((h + 15) / 16)
                    XCTAssertLessThanOrEqual(blocks, level.maxBlocks)
                    XCTAssertLessThanOrEqual(blocks * (low ? 15 : 30), level.maxBlocksPerSecond)
                }
            }
        }
    }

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
        XCTAssertTrue(route.hasLocalCandidate(sdp))
        XCTAssertFalse(route.hasLocalCandidate(sdp.replacingOccurrences(of: local, with: "")))
        XCTAssertFalse(route.hasLocalCandidate(sdp.replacingOccurrences(of: "UDP 50", with: "TCP 50")))
        XCTAssertFalse(route.hasLocalCandidate(sdp.replacingOccurrences(of: "typ host", with: "typ srflx")))
        XCTAssertFalse(route.hostIPs.contains("127.0.0.1"))
        XCTAssertFalse(route.hostIPs.contains("::1"))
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
