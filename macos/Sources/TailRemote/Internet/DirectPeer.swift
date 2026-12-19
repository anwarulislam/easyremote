import AppKit
import Carbon
import ScreenCaptureKit

// Internet mode shares the private viewer's H.264 block and frame-rate budgets.
// Keep the approved display's aspect ratio and the existing 1920-pixel cap.
struct InternetVideoSize {
    let width: Int
    let height: Int

    init(width: Int, height: Int, limits: CaptureLimits) {
        (self.width, self.height) = MediaCapture.fittedPixelSize(
            width: width, height: height, fps: 30, limits: limits, maxSize: (1920, 1920))
    }

    func dimensions(low: Bool) -> (width: Int, height: Int) {
        if !low { return (width, height) }
        return (max(2, width / 4 * 2), max(2, height / 4 * 2))
    }
}

private final class ScreenSource: NSObject, SCStreamOutput, SCStreamDelegate {
    let session: TailRTCSession
    let failed: () -> Void
    let queue = DispatchQueue(label: "bd.anwar.easyremote.capture", qos: .userInteractive)
    // Accessed on the capture queue. Static desktops may produce no new frame
    // after the first keyframe, even when the receiver requests another one.
    private var latest: CVPixelBuffer?
    private var lastRefresh = 0.0
    init(_ session: TailRTCSession, failed: @escaping () -> Void) {
        self.session = session
        self.failed = failed
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { failed() }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]], let value = info.first?[.status] as? Int else { return }
        switch SCFrameStatus(rawValue: value) {
        case .started, .complete:
            if let image = sample.imageBuffer { push(image) }
        case .idle: break
        default: latest = nil
        }
    }

    private func push(_ image: CVPixelBuffer, keyframe: Bool = false) {
        latest = image
        session.pushVideoFrame(image, timestampNs: Int64(DispatchTime.now().uptimeNanoseconds), forceKeyFrame: keyframe)
    }

    func refresh() {
        queue.async { [weak self] in
            guard let self, let image = self.latest else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastRefresh >= 0.5 else { return }
            self.lastRefresh = now
            self.push(image, keyframe: true)
        }
    }

    #if DEBUG
    private let still = ProcessInfo.processInfo.environment["EASYREMOTE_TEST_STATIC"] == "1"

    func testFrame(width: Int, height: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            if self.still, let last = self.latest, CVPixelBufferGetWidth(last) == width { return }
            // Use the same bi-planar video format as ScreenCaptureKit.
            var output: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &output)
            guard let output, CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return }
            let luma = CVPixelBufferGetBaseAddressOfPlane(output, 0)!
            let stride = CVPixelBufferGetBytesPerRowOfPlane(output, 0)
            let phase = Int(ProcessInfo.processInfo.systemUptime * 5)
            for y in 0..<height {
                let row = luma.advanced(by: y * stride)
                for x in Swift.stride(from: 0, to: width, by: 80) {
                    memset(row.advanced(by: x), (x / 80 + y / 60 + phase) % 2 == 0 ? 36 : 200, min(80, width - x))
                }
            }
            memset(CVPixelBufferGetBaseAddressOfPlane(output, 1)!, 128,
                   CVPixelBufferGetBytesPerRowOfPlane(output, 1) * CVPixelBufferGetHeightOfPlane(output, 1))
            CVPixelBufferUnlockBaseAddress(output, [])
            self.push(output)
        }
    }
    #endif
}

@MainActor
final class DirectPeer: NSObject {
    let request: String
    private let control: Bool
    private let pattern: Bool
    private let ended: () -> Void
    private let connected: (String) -> Void
    private var session: TailRTCSession?
    private var channelOpen = false
    private var gate: InternetInputGate {
        InternetInputGate(granted: control && !pattern, ready: ready && !closed,
                          unlocked: InternetHost.unlocked, accessible: AXIsProcessTrusted(), secure: IsSecureEventInputEnabled())
    }
    private let displayID: CGDirectDisplayID
    private var capture: SCStream?
    private var input: PlatformInputSession?
    private var frames: ScreenSource!
    private var captureLimits: CaptureLimits?
    private var size: InternetVideoSize?
    private var lowBandwidth = false
    private var qualityTask: Task<Void, Never>?
    private func configuration(_ size: InternetVideoSize) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let dimensions = size.dimensions(low: lowBandwidth)
        config.width = dimensions.width
        config.height = dimensions.height
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.minimumFrameInterval = CMTime(value: 1, timescale: lowBandwidth ? 15 : 30)
        config.queueDepth = 3
        return config
    }

    private func applyQuality() {
        _ = session?.updateStream(maxBitrateMbps: lowBandwidth ? 4 : 25, updateBitrate: true,
                                  fps: lowBandwidth ? 15 : 30)
        session?.armKeyFrame()
        guard let capture, let size else { return }
        let previous = qualityTask
        qualityTask = Task { [weak self] in
            await previous?.value
            guard let self, !closed else { return }
            do {
                try await capture.updateConfiguration(configuration(size))
                session?.armKeyFrame()
            } catch { fail() }
        }
    }

    private var task: Task<Void, Never>?
    private let route = LocalRoute()
    private var onLAN = false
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
        guard !sdp.utf8.contains(0),
              !lines.contains(where: { $0.contains("\n") || $0.contains("\r") }) else { return false }
        let media = lines.filter { $0.hasPrefix("m=") }.map { $0.components(separatedBy: " ")[0] }
        let prints = lines.filter { $0.hasPrefix("a=fingerprint:") }
        return media.sorted() == ["m=application", "m=video"] && !prints.isEmpty
            && Set(prints).count == 1 && prints[0].hasPrefix("a=fingerprint:sha-256 ")
            && (fingerprint == nil || prints[0] == "a=fingerprint:sha-256 " + fingerprint!.lowercased())
            && lines.contains { $0.hasPrefix("a=candidate:") }
            && lines.contains { $0.hasPrefix("a=rtpmap:") && $0.contains(" h264/90000") }
    }

    func answer(_ offer: String, fingerprint: String) async throws -> String {
        guard session == nil, !closed, Self.valid(offer, fingerprint: fingerprint) else { throw InternetError.invalid }
        let transport = try TailRTCSession(useSystemAudioCapture: false, internetRoute: route,
                                           preferLAN: route.hasLocalCandidate(offer))
        session = transport
        transport.onDisconnected = { [weak self] in self?.fail() }
        transport.onDataChannelOpen = { [weak self] label in
            guard let self, !closed, label == "control" else { return }
            channelOpen = true
            start()
        }
        transport.onInternetMessage = { [weak self] data, pointer, binary in
            self?.receive(data, pointer: pointer, binary: binary)
        }
        frames = ScreenSource(transport) { [weak self] in Task { @MainActor in self?.fail() } }
        transport.onKeyframeRequest = { [weak frames] in frames?.refresh() }
        #if DEBUG
        if pattern, let raw = ProcessInfo.processInfo.environment["EASYREMOTE_TEST_STUN_PORT"],
           let port = UInt16(raw), port > 1024 {
            try await transport.gatherInternetCandidates(servers: ["127.0.0.1"], port: port)
        } else {
            try await gather(transport)
        }
        #else
        try await gather(transport)
        #endif
        let options = MediaTransportOfferOptions(sdp: offer, fps: 30, codec: "H264",
                                                 hostIPs: route.hostIPs, direct: true)
        let answer = try await transport.negotiateOffer(options, onNegotiated: nil)
        guard !closed, Self.valid(answer.sdp) else { throw InternetError.invalid }
        captureLimits = answer.captureLimits
        return answer.sdp
    }

    private func gather(_ transport: TailRTCSession) async throws {
        let servers = await LocalRoute.stunServers()
        guard !closed else { throw InternetError.invalid }
        try await transport.gatherInternetCandidates(servers: servers)
    }

    private func pair() -> String? {
        guard let peer = session?.selectedPeer() else { return nil }
        onLAN = peer.kind != "srflx" && route.onLink(peer.address)
        return "UDP / " + peer.kind
    }

    private func start() {
        guard !closed, task == nil, channelOpen else { return }
        task = Task { [weak self] in
            guard let self else { return }
            do {
                var selected: String?
                for _ in 0..<25 {
                    if closed { return }
                    selected = pair()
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
                var nextPing = ProcessInfo.processInfo.systemUptime + 2
                while !closed {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    if ProcessInfo.processInfo.systemUptime - lastPing >= 6 { return fail() }
                    #if DEBUG
                    if pattern, let size {
                        let dimensions = size.dimensions(low: lowBandwidth)
                        frames.testFrame(width: dimensions.width, height: dimensions.height)
                    }
                    #endif
                    if ProcessInfo.processInfo.systemUptime >= nextPing {
                        nextPing = ProcessInfo.processInfo.systemUptime + 2
                        guard pair() != nil else { return fail() }
                        send("session.ping")
                    }
                }
            } catch { fail() }
        }
    }

    private func startCapture() async throws {
        guard let captureLimits else { throw InternetError.invalid }
        #if DEBUG
        if pattern {
            let large = ProcessInfo.processInfo.environment["EASYREMOTE_TEST_LARGE"] == "1"
            size = InternetVideoSize(width: large ? 1920 : 640, height: large ? 1200 : 360, limits: captureLimits)
            return
        }
        #endif
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard !closed, CGPreflightScreenCaptureAccess(), InternetHost.unlocked,
              let display = content.displays.first(where: { $0.displayID == displayID }) else { throw InternetError.invalid }
        let excluded = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let size = InternetVideoSize(width: display.width, height: display.height, limits: captureLimits)
        self.size = size
        let config = configuration(size)
        let stream = SCStream(filter: filter, configuration: config, delegate: frames)
        try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: frames.queue)
        capture = stream
        try await stream.startCapture()
        guard !closed else { try? await stream.stopCapture(); return }
        if control && AXIsProcessTrusted() { input = PlatformInputSession(display: display.displayID) }
    }

    private func send(_ type: String) {
        guard channelOpen,
              let bytes = try? JSONSerialization.data(withJSONObject: ["type": type, "requestId": request, "local": onLAN])
        else { return }
        _ = session?.sendDataChannelText(String(decoding: bytes, as: UTF8.self))
    }

    private func receive(_ data: Data, pointer: Bool, binary: Bool) {
        guard !closed else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now - budgetStart >= 1 { budget = 1000; budgetStart = now }
        budget -= 1
        guard budget >= 0 else { return fail() }
        if binary {
            #if DEBUG
            if pattern {
                // Generated frames only. Decode known fixtures without touching macOS input.
                if ready, pointer, data == Data([1,0,1,0,2,0,3,0,0,0]) { send("test.motion") }
                if ready, !pointer, data == Data([5,0,0,4] + Array("KeyA".utf8)) { send("test.key") }
                return
            }
            #endif
            guard let input, let command = gate.decode(data, reliable: !pointer) else { return }
            if InternetInputGate.targetsHost(command, display: displayID) { input.releaseHeld(); return }
            // Internet traffic never uses the privileged input daemon.
            input.handleDirect(data)
            return
        }
        guard !pointer, let m = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
              m["requestId"] as? String == request else { return }
        switch m["type"] as? String {
        case "video.keyframe" where ready: frames.refresh()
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
        qualityTask?.cancel(); qualityTask = nil
        task?.cancel(); task = nil
        send("session.end")
        input?.releaseHeld(); input = nil
        capture?.stopCapture(completionHandler: { _ in }); capture = nil
        channelOpen = false
        frames = nil
        session?.close()
        session = nil
    }
}
