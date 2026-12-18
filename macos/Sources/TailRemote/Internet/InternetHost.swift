import AppKit
import CryptoKit

@MainActor
final class InternetHost: NSObject {
    static let origin = "https://remote.anwar.bd"
    static var unlocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String:Any],
              d[kCGSessionOnConsoleKey as String] as? Bool == true,
              d["kCGSessionLoginDoneKey"] as? Bool == true else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) != true
    }
    var changed: (() -> Void)?
    var privateBusy: () -> Bool = { true }
    private(set) var enabled = false
    private(set) var online = false
    private(set) var id = UserDefaults.standard.string(forKey: "InternetID") ?? ""
    private(set) var status = "Offline"
    private(set) var muted = false
    private(set) var sharing = false
    private(set) var resetting = false
    private var request: String?
    private var endAt = 0.0
    private var fingerprint = ""
    private var canControl = false
    private var displayID = CGMainDisplayID()
    private var approved = false
    private var socket: URLSessionWebSocketTask?
    private var key: DeviceKey?
    private var prompt: ApprovalPanel?
    private var timer: Timer?
    private var reconnect: Task<Void,Never>?
    private var service = origin
    private var pattern = false
    private var socketAction = ""
    private var proposedID = ""
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var reserved: Bool { request != nil }
    var link: String { Self.origin + "/connect?id=" + id }
    #if canImport(WebRTC)
    private var peer: DirectPeer?
    #endif

    func start() {
        DistributedNotificationCenter.default().addObserver(self, selector:#selector(suspend), name: .init("com.apple.screenIsLocked"), object:nil)
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(suspend),name:event,object:nil)
        }
        muted = UserDefaults.standard.bool(forKey:"MuteInternet")
        if UserDefaults.standard.bool(forKey:"InternetEnabled") { toggle(true) }
    }

    #if DEBUG
    func testPattern(service: String) {
        guard [Self.origin,"http://127.0.0.1:5173","http://localhost:5173"].contains(service) else { exit(2) }
        self.service = service
        pattern = true
        id = ""
        key = DeviceKey(key: DeviceKey.Key())
        enabled = true
        connect()
    }
    #endif

    private func update(_ text: String) {
        status = text
        if pattern { print(text, id); fflush(stdout) }
        changed?()
        NotificationCenter.default.post(name:.init("InternetChanged"), object:self)
    }
    func toggle(_ on: Bool) {
        guard !resetting else { return }
        enabled = on
        UserDefaults.standard.set(on,forKey:"InternetEnabled")
        if on { connect() } else { stop() }
    }
    func stop() {
        end()
        reconnect?.cancel(); reconnect = nil
        socket?.cancel(with:.goingAway,reason:nil); socket = nil
        online = false
        update("Offline")
    }
    func mute(_ value: Bool) {
        muted = value
        UserDefaults.standard.set(value,forKey:"MuteInternet")
        if value && !sharing { end() }
        advertise()
        if !sharing { update(online ? (value ? "Requests muted" : "Online") : "Offline") }
    }
    private func advertise() {
        if online { send("host.mute",["muted": muted || sharing]) }
    }
    func reset() {
        guard !id.isEmpty, !resetting, !pattern else { return }
        stop()
        resetting = true
        connect()
    }
    private func connect() {
        guard socket == nil, enabled || resetting else { return }
        do {
            if !pattern {
                key = try DeviceKey.load()
                id = UserDefaults.standard.string(forKey:"InternetID") ?? ""
            }
            if id.isEmpty { resetting = false }
            socketAction = resetting ? "revoke" : (id.isEmpty ? "enroll" : "host")
            proposedID = ""
            let url = "ws" + service.dropFirst(4) + "/v1/" + socketAction + (id.isEmpty ? "" : "?id=" + id)
            guard let endpoint = URL(string:String(url)) else { throw InternetError.invalid }
            let ws = URLSession.shared.webSocketTask(with:endpoint)
            ws.maximumMessageSize = 49152
            socket = ws
            ws.resume()
            if !sharing { update(resetting ? "Revoking ID…" : "Connecting…") }
            Task { [weak self] in
                do {
                    while self?.socket === ws {
                        let result = try await ws.receive()
                        guard let self, socket === ws else { return }
                        guard case .string(let text) = result,
                              let data = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any],
                              data["version"] as? Int == 1 else { throw InternetError.invalid }
                        try receive(data)
                    }
                } catch { self?.lost(ws) }
            }
            Task { [weak self] in
                while self?.socket === ws {
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    guard self?.socket === ws else { return }
                    ws.sendPing { [weak self] error in if error != nil { Task { @MainActor in self?.lost(ws) } } }
                }
            }
        } catch { resetting = false; update("Keychain unavailable") }
    }
    private func lost(_ ws: URLSessionWebSocketTask) {
        guard ws === socket else { return }
        socket = nil; online = false
        ws.cancel(with:.goingAway,reason:nil)
        if !sharing { end(); update(resetting ? "Reset failed. Try again." : "Offline") }
        resetting = false
        if enabled {
            reconnect?.cancel()
            reconnect = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
                self?.connect()
            }
        }
    }
    private func send(_ type: String,_ fields: [String:Any] = [:]) {
        guard let ws = socket, online || type == "host.prove" else { return }
        var m = fields
        m["type"] = type; m["version"] = 1
        if let request, !type.hasPrefix("host."), m["requestId"] == nil { m["requestId"] = request }
        guard let bytes = try? JSONSerialization.data(withJSONObject:m), let text = String(data:bytes,encoding:.utf8) else { return }
        ws.send(.string(text)) { [weak self] error in
            if error != nil { Task { @MainActor in self?.lost(ws) } }
        }
    }
    private func receive(_ m: [String:Any]) throws {
        guard let type = m["type"] as? String, let key else { throw InternetError.invalid }
        if type == "host.challenge" {
            guard !online, proposedID.isEmpty, let nonce = m["nonce"] as? String, UUID(uuidString:nonce) != nil,
                  let proposed = m["id"] as? String, proposed.range(of:"^[0-9]{9}$",options:.regularExpression) != nil,
                  id.isEmpty || proposed == id, m["action"] as? String == socketAction else { throw InternetError.invalid }
            proposedID = proposed
            let sig = try key.sign(service,socketAction,proposed,nonce,key.publicKey)
            send("host.prove",["key":key.publicKey,"signature":sig])
            return
        }
        if type == "host.revoked" && resetting && proposedID == id {
            try DeviceKey.erase()
            id = ""; resetting = false
            stop()
            if enabled { connect() }
            return
        }
        if type == "host.ready" {
            guard !resetting, !online, !proposedID.isEmpty, m["id"] as? String == proposedID else { throw InternetError.invalid }
            id = proposedID
            if !pattern { UserDefaults.standard.set(id,forKey:"InternetID") }
            online = true
            advertise()
            if !sharing { update(muted ? "Requests muted" : "Online") }
            return
        }
        guard online, let rid = m["requestId"] as? String, UUID(uuidString:rid) != nil else { throw InternetError.invalid }
        if type == "access.pending" {
            guard !reserved, !muted, permitted, let reference = m["reference"] as? String, reference.range(of:"^[0-9]{6}$",options:.regularExpression) != nil,
                  let name = m["name"] as? String, name.utf8.count <= 160, let fp = m["fingerprint"] as? String,
                  fp.range(of:"^([0-9A-F]{2}:){31}[0-9A-F]{2}$",options:.regularExpression) != nil else {
                send("access.reject",["requestId":rid]); return
            }
            request = rid; fingerprint = fp
            canControl = m["control"] as? Bool == true && !pattern && AXIsProcessTrusted()
            endAt = now + 45
            update("Request " + reference)
            let clock = Timer(timeInterval:0.25,repeats:true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            RunLoop.main.add(clock, forMode:.common); timer = clock
            #if DEBUG
            if pattern {
                print("Type the reference to approve the test pattern."); fflush(stdout)
                Task.detached { [weak self] in
                    let line = readLine()
                    await self?.decide(rid, allow:line == reference, control:false)
                }
                return
            }
            #endif
            let panel = ApprovalPanel(name:name, reference:reference, requested:m["control"] as? Bool == true, available:canControl)
            prompt = panel
            panel.result = { [weak self] granted, control in self?.decide(rid,allow:granted,control:control) }
            panel.show()
            return
        }
        guard request == rid, !sharing else { return }
        if ["access.expired","access.cancel","access.reject","unavailable"].contains(type) { end(); return }
        #if canImport(WebRTC)
        guard type == "rtc.offer", approved, peer == nil, now < endAt, permitted,
              let sdp = m["sdp"] as? String else { end(); return }
        let current = DirectPeer(request:rid,control:canControl,pattern:pattern,displayID:displayID,connected:{ [weak self] pair in
            guard let self, request == rid else { return }
            guard now < endAt && permitted && online else { end(); return }
            sharing = true
            send("rtc.complete")
            #if DEBUG
            if pattern, ProcessInfo.processInfo.environment["EASYREMOTE_TEST_OUTAGE"] == "1", let ws = socket {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    if self?.request == rid { self?.lost(ws) }
                }
            }
            #endif
            advertise()
            update("Sharing · " + pair)
        }, ended:{ [weak self] in
            if self?.request == rid { self?.end() }
        })
        peer = current
        Task {
            do {
                let answer = try await current.answer(sdp,fingerprint:fingerprint)
                guard peer === current, now < endAt, permitted else { throw InternetError.invalid }
                let hash = Data(SHA256.hash(data:Data(answer.utf8))).base64EncodedString()
                let sig = try key.sign(service,"answer",id,rid,fingerprint,canControl ? "control" : "view",hash)
                send("rtc.answer",["sdp":answer,"signature":sig])
            } catch { if peer === current { end() } }
        }
        #else
        end()
        #endif
    }

    private var permitted: Bool { enabled && (pattern || (Self.unlocked && !privateBusy() && CGPreflightScreenCaptureAccess())) }
    private func decide(_ rid: String, allow: Bool, control: Bool) {
        guard request == rid, !approved else { return }
        guard allow, now < endAt, permitted, online, !muted else { end(); return }
        if let chosen = prompt?.display.selectedItem?.representedObject as? NSNumber {
            displayID = chosen.uint32Value
        }
        approved = true
        canControl = control && canControl && AXIsProcessTrusted()
        prompt?.dismiss(); prompt = nil
        if !pattern { NSApp.hide(nil) }
        endAt = now + 20
        send("access.accept",["control":canControl])
        update("Connecting directly…")
    }
    private func tick() {
        guard permitted, sharing || now < endAt, !canControl || !approved || AXIsProcessTrusted() else { end(); return }
        prompt?.countdown.stringValue = "Expires in \(Int(ceil(endAt - now))) seconds"
    }
    @objc private func suspend() { end() }
    func end() {
        guard reserved else { return }
        send(approved ? "session.end" : "access.reject")
        request = nil; approved = false; sharing = false
        timer?.invalidate(); timer = nil
        prompt?.dismiss(); prompt = nil
        #if canImport(WebRTC)
        peer?.close(); peer = nil
        #endif
        advertise()
        update(online ? (muted ? "Requests muted" : "Online") : "Offline")
    }
}

@MainActor
private final class ApprovalPanel: NSObject, NSWindowDelegate {
    let window = NSPanel(contentRect:NSRect(x:0,y:0,width:410,height:305),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let display = NSPopUpButton(frame:.zero,pullsDown:false)
    let countdown = NSTextField(labelWithString:"Expires in 45 seconds")
    let control = NSButton(checkboxWithTitle:"Control keyboard and mouse",target:nil,action:nil)
    var result: ((Bool,Bool) -> Void)?
    init(name:String,reference:String,requested:Bool,available:Bool) {
        super.init()
        window.title = "EasyRemote · Access request"
        window.isReleasedWhenClosed = false
        window.delegate = self; window.level = .floating; window.hidesOnDeactivate = false
        let ref = NSTextField(labelWithString:"Request  " + reference)
        ref.font = .monospacedDigitSystemFont(ofSize:23,weight:.semibold)
        let from = NSTextField(labelWithString:"Unverified name · " + (name.isEmpty ? "Guest" : name))
        from.lineBreakMode = .byTruncatingTail
        from.widthAnchor.constraint(lessThanOrEqualToConstant:356).isActive = true
        control.isEnabled = available; control.state = .off
        if !available { control.title += requested ? " (unavailable)" : " (not requested)" }
        let reject = NSButton(title:"Reject",target:self,action:#selector(deny))
        reject.keyEquivalent = "\r"
        let accept = NSButton(title:"Allow once",target:self,action:#selector(allow))
        let actions = NSStackView(views:[reject,accept])
        for screen in NSScreen.screens {
            guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            display.menu?.addItem(withTitle:"View " + screen.localizedName,action:nil,keyEquivalent:"")
            display.lastItem?.representedObject = n
            if n.uint32Value == CGMainDisplayID() { display.selectItem(at:display.numberOfItems-1) }
        }
        display.widthAnchor.constraint(lessThanOrEqualToConstant:355).isActive = true
        let stack = NSStackView(views:[ref,from,display,NSTextField(labelWithString:"View screen · Ask the caller to confirm the reference."),control,countdown,actions])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.frame = NSRect(x:22,y:20,width:366,height:265)
        window.contentView?.addSubview(stack)
    }
    func show(){ window.center(); NSApp.activate(ignoringOtherApps:true); window.makeKeyAndOrderFront(nil) }
    func dismiss(){ result = nil; window.orderOut(nil) }
    func windowWillClose(_ notification:Notification){ deny() }
    @objc func deny(){ result?(false,false) }
    @objc func allow(){ result?(true,control.state == .on) }
}
