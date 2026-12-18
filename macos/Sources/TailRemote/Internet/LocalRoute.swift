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

    // Preserve native IPv6, but do not signal link-local scope IDs, loopback
    // or virtual interfaces as addresses of the physical LAN.
    var hostIPs: [String] {
        var ips = [String]()
        for network in networks {
            let bytes = network.address
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(bytes.count == 4 ? AF_INET : AF_INET6, bytes, &buffer, socklen_t(buffer.count)) != nil else { continue }
            let ip = String(cString: buffer)
            guard !ip.hasPrefix("127."), ip != "::1", ip != "::", ip != "0.0.0.0",
                  !ip.hasPrefix("fe80:"), !ips.contains(ip) else { continue }
            ips.append(ip)
        }
        return ips.sorted { !$0.contains(":") && $1.contains(":") }
    }

    func hasLocalCandidate(_ offer: String) -> Bool {
        offer.components(separatedBy: "\r\n").contains { line in
            guard line.hasPrefix("a=candidate:") else { return false }
            let fields = line.split(separator: " ")
            guard fields.count >= 8, fields[7] == "host", fields[2].lowercased() == "udp" else { return false }
            let address = String(fields[4]).lowercased()
            return address.hasSuffix(".local") || onLink(address)
        }
    }

    // Resolve only our configured STUN service. No viewer-supplied hostname
    // is resolved. A slow resolver must not prevent an on-link connection.
    static func stunServers() async -> [String] {
        let stream = AsyncStream<[String]> { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { continuation.finish() }
            DispatchQueue.global().async {
                defer { continuation.finish() }
                var head: UnsafeMutablePointer<addrinfo>?
                var hints = addrinfo()
                hints.ai_socktype = SOCK_DGRAM
                hints.ai_family = AF_UNSPEC
                hints.ai_flags = AI_ADDRCONFIG
                guard getaddrinfo("stun.cloudflare.com", nil, &hints, &head) == 0 else { return }
                defer { freeaddrinfo(head) }
                var next = head
                var resolved = [Int32: String]()
                while let item = next?.pointee {
                    next = item.ai_next
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    guard resolved[item.ai_family] == nil,
                          getnameinfo(item.ai_addr, item.ai_addrlen, &host, socklen_t(host.count),
                                      nil, 0, NI_NUMERICHOST) == 0 else { continue }
                    resolved[item.ai_family] = String(cString: host)
                }
                continuation.yield(Array(resolved.values))
            }
        }
        for await result in stream { return result }
        return []
    }
}
