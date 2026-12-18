import Foundation
import Darwin

// Only inspect interface addresses on this Mac and candidates from the approved
// peer. Never probe another machine's private HTTP service or enumerate hosts.
struct LocalRoute {
    struct Network {
        let address: [UInt8]
        let mask: [UInt8]
        func contains(_ target: [UInt8]) -> Bool {
            guard target.count == address.count, mask.count == address.count,
                  mask.contains(where: { $0 != 0 }) else { return false }
            return address.indices.allSatisfy { (address[$0] & mask[$0]) == (target[$0] & mask[$0]) }
        }
    }
    let networks: [Network]

    init() {
        var list: UnsafeMutablePointer<ifaddrs>?
        var result: [Network] = []
        if getifaddrs(&list) == 0 {
            defer { freeifaddrs(list) }
            var node = list
            while let item = node?.pointee {
                node = item.ifa_next
                let name = String(cString: item.ifa_name)
                guard name.hasPrefix("en") || name.hasPrefix("bridge") || name == "lo0",
                      item.ifa_flags & UInt32(IFF_UP) != 0,
                      let address = item.ifa_addr, let mask = item.ifa_netmask else { continue }
                let family = Int32(address.pointee.sa_family)
                guard family == AF_INET || family == AF_INET6 else { continue }
                func bytes(_ ptr: UnsafeMutablePointer<sockaddr>) -> [UInt8] {
                    if family == AF_INET {
                        let v4 = UnsafeRawPointer(ptr).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                        return withUnsafeBytes(of: v4) { Array($0) }
                    }
                    let v6 = UnsafeRawPointer(ptr).assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
                    return withUnsafeBytes(of: v6) { Array($0) }
                }
                result.append(Network(address: bytes(address), mask: bytes(mask)))
            }
        }
        networks = result
    }

    func onLink(_ address: String) -> Bool {
        var raw = [UInt8](repeating: 0, count: 16)
        let ip = String(address.prefix { $0 != "%" })
        if inet_pton(AF_INET, ip, &raw) == 1 { raw = Array(raw.prefix(4)) }
        else if inet_pton(AF_INET6, ip, &raw) != 1 { return false }
        return networks.contains { $0.contains(raw) }
    }

    struct Candidate {
        let sdp: String
        let index: Int32
    }
    func stage(_ offer: String) -> (first: String, later: [Candidate], localHostsOnly: Bool) {
        var index: Int32 = -1
        var pending: [Candidate] = []
        var local = false
        var offLinkHost = false
        let lines = offer.components(separatedBy: "\r\n").filter { line in
            if line.hasPrefix("m=") { index += 1 }
            if line == "a=end-of-candidates" { return false }
            guard line.hasPrefix("a=candidate:") else { return true }
            let fields = line.split(separator: " ")
            guard fields.count >= 8, index >= 0 else { return true }
            let address = String(fields[4]).lowercased()
            if fields[7] == "host", address.hasSuffix(".local") || onLink(address) {
                local = true
                return true
            }
            if fields[7] == "host" { offLinkHost = true }
            pending.append(Candidate(sdp: String(line.dropFirst(2)), index: index))
            return false
        }
        guard local, !pending.isEmpty else { return (offer, [], local && !offLinkHost) }
        return (lines.joined(separator: "\r\n"), pending, !offLinkHost)
    }
}
