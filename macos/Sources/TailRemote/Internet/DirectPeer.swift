import AppKit
import Carbon
import ScreenCaptureKit
#if canImport(WebRTC)
@preconcurrency import WebRTC

private final class ScreenSource: NSObject, SCStreamOutput, SCStreamDelegate {
    let source: RTCVideoSource
    let capturer: RTCVideoCapturer
    let failed: () -> Void
    init(_ source: RTCVideoSource, failed: @escaping () -> Void) {
        self.source = source
        self.capturer = RTCVideoCapturer(delegate: source)
        self.failed = failed
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { failed() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let image = sample.imageBuffer else { return }
        push(image)
    }
    func push(_ image: CVPixelBuffer) {
        let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: image), rotation: ._0,
                                  timeStampNs: Int64(DispatchTime.now().uptimeNanoseconds))
        source.capturer(capturer, didCapture: frame)
    }

    #if DEBUG
    func testFrame() {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let phase = Int(ProcessInfo.processInfo.systemUptime * 5)
        for y in 0..<360 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer)).assumingMemoryBound(to: UInt32.self)
            for x in 0..<640 { row[x] = ((x / 80 + y / 60 + phase) % 2 == 0) ? 0xff102e2d : 0xff64e9ae }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        push(buffer)
    }
    #endif
}

@MainActor
final class DirectPeer: NSObject {
    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    let request: String
    private let control: Bool
    private let pattern: Bool
    private let ended: () -> Void
    private let connected: (String) -> Void
    private var pc: RTCPeerConnection!
    private var channel: RTCDataChannel?
    private var pointer: RTCDataChannel?
    private var gate: InternetInputGate {
        InternetInputGate(granted: control && !pattern, ready: ready && !closed,
                          unlocked: InternetHost.unlocked, accessible: AXIsProcessTrusted(), secure: IsSecureEventInputEnabled())
    }
    private let displayID: CGDirectDisplayID
    private var capture: SCStream?
    private var input: PlatformInputSession?
    private var frames: ScreenSource!
    private var fullSize = (width: Int32(640), height: Int32(360))
    private var lowBandwidth = false
    private func applyQuality() {
        let factor: Int32 = lowBandwidth ? 2 : 1
        frames.source.adaptOutputFormat(toWidth: fullSize.width / factor, height: fullSize.height / factor,
                                       fps: lowBandwidth ? 15 : 30)
    }
    private var task: Task<Void, Never>?
    private let route = LocalRoute()
    private var onLAN = false
    private var localHostsOnly = false
    private var fallback: Task<Void, Never>?
    private var closed = false
    private var ready = false
    private var remoteReady = false
    private var lastPing = ProcessInfo.processInfo.systemUptime
    private var budget = 1000
    private var budgetStart = ProcessInfo.processInfo.systemUptime

    init(request: String, control: Bool, pattern: Bool, displayID: CGDirectDisplayID, connected: @escaping (String) -> Void, ended: @escaping () -> Void) {
        self.displayID = displayID
        self.request = request
        self.control = control
        self.pattern = pattern
        self.connected = connected
        self.ended = ended
        super.init()
    }

    static func valid(_ sdp: String, fingerprint: String? = nil) -> Bool {
        guard sdp.utf8.count <= 40000, !sdp.lowercased().contains("typ relay") else { return false }
        let lines = sdp.lowercased().components(separatedBy: "\r\n")
        let media = lines.filter { $0.hasPrefix("m=") }.map { $0.components(separatedBy: " ")[0] }
        let prints = lines.filter { $0.hasPrefix("a=fingerprint:") }
        return media.sorted() == ["m=application", "m=video"] && !prints.isEmpty
            && Set(prints).count == 1 && prints[0].hasPrefix("a=fingerprint:sha-256 ")
            && (fingerprint == nil || prints[0] == "a=fingerprint:sha-256 " + fingerprint!.lowercased())
            && lines.contains { $0.hasPrefix("a=candidate:") }
            && lines.contains { $0.hasPrefix("a=rtpmap:") && $0.contains(" h264/90000") }
    }

    func answer(_ offer: String, fingerprint: String) async throws -> String {
        guard pc == nil, !closed, Self.valid(offer, fingerprint: fingerprint) else { throw InternetError.invalid }
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.tcpCandidatePolicy = .disabled
        config.iceServers = [RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:3478"])]
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let connection = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self)
        else { throw InternetError.invalid }
        pc = connection
        let source = Self.factory.videoSource()
        frames = ScreenSource(source) { [weak self] in Task { @MainActor in self?.fail() } }
        let track = Self.factory.videoTrack(with: source, trackId: "screen")
        guard connection.add(track, streamIds: ["desktop"]) != nil else { throw InternetError.invalid }
        let candidates = route.stage(offer)
        localHostsOnly = candidates.localHostsOnly
        try await connection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: candidates.first))
        guard !closed else { throw InternetError.invalid }
        let response = try await connection.answer(for: constraints)
        try await connection.setLocalDescription(response)
        for _ in 0..<60 {
            if closed || connection.iceGatheringState == .complete { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard !closed, let sdp = connection.localDescription?.sdp, Self.valid(sdp) else { throw InternetError.invalid }
        // Give the on-link candidates first chance to connect. Keep the same
        // DTLS identity, single approval, negotiation deadline and ICE generation.
        if !candidates.later.isEmpty {
            fallback = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
                guard let self, !closed, !ready, ![.connected, .completed].contains(connection.iceConnectionState) else { return }
                for candidate in candidates.later {
                    guard !closed, !ready else { return }
                    let ice = RTCIceCandidate(sdp: candidate.sdp, sdpMLineIndex: candidate.index, sdpMid: nil)
                    try? await connection.add(ice)
                }
            }
        }
        return sdp
    }

    private func pair() async -> String? {
        let report = await pc.statistics()
        let stats = report.statistics
        let selected = stats.values.compactMap { $0.values["selectedCandidatePairId"] as? String }.first
        guard let id = selected, let pair = stats[id], pair.values["state"] as? String == "succeeded" else { return nil }
        var kinds = [String]()
        var addresses = [String]()
        for side in ["localCandidateId","remoteCandidateId"] {
            guard let candidate = pair.values[side] as? String,
                  let kind = stats[candidate]?.values["candidateType"] as? String,
                  ["host","srflx","prflx"].contains(kind) else { return nil }
            kinds.append(kind)
            let values = stats[candidate]?.values
            addresses.append((values?["address"] ?? values?["ip"]) as? String ?? "")
        }
        // WebRTC can redact a remote mDNS host's address in the statistics.
        // Infer locality only when all signaled host candidates were on-link.
        let redactedLAN = addresses[1].isEmpty && kinds[1] == "host" && localHostsOnly
        onLAN = kinds[0] == "host" && kinds[1] != "srflx" && route.onLink(addresses[0])
            && (redactedLAN || route.onLink(addresses[1]) || addresses[1].hasSuffix(".local"))
        return kinds.joined(separator: " / ")
    }

    private func start() {
        guard !closed, task == nil, channel?.readyState == .open else { return }
        task = Task { [weak self] in
            guard let self else { return }
            do {
                var selected: String?
                for _ in 0..<25 {
                    if closed { return }
                    selected = await pair()
                    if selected != nil { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                guard !closed, let selected else { return fail() }
                send("session.ready")
                while !remoteReady && !closed { try await Task.sleep(nanoseconds: 50_000_000) }
                guard !closed else { return }
                lastPing = ProcessInfo.processInfo.systemUptime
                ready = true
                connected((onLAN ? "Local · " : "") + selected)
                guard !closed else { return }
                try await startCapture()
                var tick = 0
                while !closed {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    if ProcessInfo.processInfo.systemUptime - lastPing >= 6 { return fail() }
                    #if DEBUG
                    if pattern { frames.testFrame() }
                    #endif
                    tick += 1
                    if tick % 20 == 0 {
                        guard await pair() != nil else { return fail() }
                        send("session.ping")
                    }
                }
            } catch { fail() }
        }
    }

    private func startCapture() async throws {
        #if DEBUG
        if pattern { return }
        #endif
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard !closed, CGPreflightScreenCaptureAccess(), InternetHost.unlocked,
              let display = content.displays.first(where: { $0.displayID == displayID }) else { throw InternetError.invalid }
        let excluded = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let scale = min(1.0, 1920.0 / Double(max(display.width, display.height)))
        config.width = max(2, Int(Double(display.width) * scale) / 2 * 2)
        config.height = max(2, Int(Double(display.height) * scale) / 2 * 2)
        fullSize = (Int32(config.width),Int32(config.height))
        applyQuality()
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 3
        let stream = SCStream(filter: filter, configuration: config, delegate: frames)
        try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: DispatchQueue(label:"bd.anwar.easyremote.capture"))
        capture = stream
        try await stream.startCapture()
        guard !closed else { try? await stream.stopCapture(); return }
        if control && AXIsProcessTrusted() { input = PlatformInputSession(display: display.displayID) }
    }

    private func send(_ type: String) {
        guard let channel, channel.readyState == .open, channel.bufferedAmount < 65536,
              let bytes = try? JSONSerialization.data(withJSONObject: ["type": type, "requestId": request, "local": onLAN])
        else { return }
        _ = channel.sendData(RTCDataBuffer(data: bytes, isBinary: false))
    }

    private func receive(_ dc: RTCDataChannel, _ data: Data, _ binary: Bool) {
        guard !closed, dc === channel || dc === pointer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - budgetStart >= 1 { budget = 1000; budgetStart = now }
        budget -= 1
        guard budget >= 0 else { return fail() }
        if binary {
            guard let input, let command = gate.decode(data, reliable: dc === channel) else { return }
            if InternetInputGate.targetsHost(command, display: displayID) { input.releaseHeld(); return }
            // Internet traffic never uses the privileged input daemon.
            input.handleDirect(data)
            return
        }
        guard dc === channel, let m = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              m["requestId"] as? String == request else { return }
        switch m["type"] as? String {
        case "video.quality" where ready:
            guard let low = m["low"] as? Bool, low != lowBandwidth else { return }
            lowBandwidth = low
            applyQuality()
        case "input.text":
            guard let input, gate.enabled, !NSApp.isActive,
                  let text = m["text"] as? String, text.utf8.count <= 128, text.count == 1,
                  let bytes = try? JSONSerialization.data(withJSONObject:["type":"text","text":text]) else { return }
            input.handleDirect(bytes)
        case "session.ready": remoteReady = true
        case "session.ping": lastPing = now
        case "session.end": fail()
        case "test.echo" where pattern: send("test.echo")
        default: break
        }
    }
    private func fail() { if !closed { close(); ended() } }
    func close() {
        guard !closed else { return }
        closed = true
        fallback?.cancel(); fallback = nil
        task?.cancel(); task = nil
        send("session.end")
        input?.releaseHeld(); input = nil
        capture?.stopCapture(completionHandler: { _ in }); capture = nil
        channel?.delegate = nil; channel?.close()
        pointer?.delegate = nil; pointer?.close()
        pc?.delegate = nil; pc?.close()
    }
}

extension DirectPeer: RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didOpen dc: RTCDataChannel) {
        Task { @MainActor in
            guard !closed else { dc.close(); return }
            if dc.label == "control" && dc.isOrdered && channel == nil { channel = dc }
            else if dc.label == "pointer" && pointer == nil { pointer = dc }
            else { dc.close(); return }
            dc.delegate = self
            start()
        }
    }
    nonisolated func dataChannelDidChangeState(_ dc: RTCDataChannel) {
        Task { @MainActor in
            if dc === channel {
                if dc.readyState == .open { start() }
                else if dc.readyState == .closed || dc.readyState == .closing { fail() }
            }
        }
    }
    nonisolated func dataChannel(_ dc: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard buffer.data.count <= 512 else { Task { @MainActor in fail() }; return }
        let bytes = buffer.data, binary = buffer.isBinary
        Task { @MainActor in receive(dc, bytes, binary) }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCPeerConnectionState) {
        if [.disconnected,.failed,.closed].contains(state) { Task { @MainActor in fail() } }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        if [.disconnected,.failed,.closed].contains(state) { Task { @MainActor in fail() } }
    }
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCSignalingState) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didChange state: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
}
#endif
