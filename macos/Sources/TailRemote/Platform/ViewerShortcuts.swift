import AppKit
import Carbon

struct ViewerOrigin: Hashable {
    let address: String

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty, host.trimmingCharacters(in: CharacterSet(charactersIn: ".")) != "remote.anwar.bd", !host.contains("%"),
              url.user == nil, url.password == nil else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { return nil }
        address = "\(scheme)://\(host):\(port)"
    }

    static func viewer(_ url: URL) -> ViewerOrigin? {
        let path = url.standardized.path.split(separator: "/")
        guard path.isEmpty || (path.count == 2 && path.first == "display") else { return nil }
        return ViewerOrigin(url)
    }
}

enum ShortcutPolicy {
    static let shortcutModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
    static let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate]
    static let markers: [CGKeyCode] = [105, 107, 113, 106, 64, 79, 80, 90]

    static func marker(_ flags: CGEventFlags) -> CGKeyCode {
        let bits = (flags.contains(.maskShift) ? 1 : 0)
            | (flags.contains(.maskControl) ? 2 : 0)
            | (flags.contains(.maskAlternate) ? 4 : 0)
        return markers[bits]
    }

    static func isDisable(_ key: Int, _ flags: CGEventFlags) -> Bool {
        key == kVK_ANSI_Period && flags.intersection(modifiers) == [.maskControl, .maskCommand, .maskShift]
    }

    static func forwards(_ key: Int, _ flags: CGEventFlags) -> Bool {
        // Ordinary typing, including Shift alone, stays on the browser's input path.
        !flags.intersection(shortcutModifiers).isEmpty && !isDisable(key, flags)
    }
}

// Owned by AppDelegate. Both the tap and the timer run on the main run loop.
final class ViewerShortcuts {
    struct Route: Equatable {
        let pid: pid_t
        let url: URL
    }

    var onStatus: ((String, NSColor?) -> Void)?
    var onDisable: (() -> Void)?
    private(set) var status = "Shortcut forwarding is off"
    private var viewers: [ViewerOrigin: URL] = [:]
    private var timer: Timer?
    private var tap: CFMachPort?
    private var held: [Int: Route] = [:]
    private var preparedPID: pid_t?
    private var enabled = false

    // Only Connect registers destinations. A web page can copy the stage label.
    func registerViewer(_ url: URL, in browser: URL) {
        guard let origin = ViewerOrigin.viewer(url) else { return }
        viewers[origin] = browser.standardizedFileURL
        configure(enabled: enabled)
    }

    func clearViewers() {
        viewers.removeAll()
        configure(enabled: enabled)
    }

    func matchesViewer(_ url: URL, in browser: URL) -> Bool {
        guard let origin = ViewerOrigin.viewer(url) else { return false }
        return viewers[origin] == browser.standardizedFileURL
    }

    func configure(enabled: Bool) {
        self.enabled = enabled
        timer?.invalidate()
        timer = nil
        if enabled && !viewers.isEmpty {
            let poll = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in self?.refresh() }
            timer = poll
            RunLoop.main.add(poll, forMode: .common)
        }
        refresh()
    }

    private func stopTap() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        held.removeAll()
        preparedPID = nil
    }

    deinit {
        timer?.invalidate()
        stopTap()
    }

    private func state(_ message: String, _ color: NSColor? = nil) {
        guard status != message else { return }
        status = message
        onStatus?(message, color)
    }

    func refresh() {
        guard enabled, !viewers.isEmpty else {
            stopTap()
            return state(enabled ? "Open a desktop with Connect" : "Shortcut forwarding is off")
        }
        guard AXIsProcessTrusted() else {
            stopTap()
            return state("Accessibility permission needed", .systemOrange)
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.easyremote.yabshortcut").isEmpty else {
            stopTap()
            return state("Quit EasyRemote Shortcut to continue", .systemOrange)
        }
        guard let app = activeBrowser() else {
            stopTap()
            return state("Waiting for the selected browser")
        }
        if preparedPID != app.processIdentifier {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.04)
            AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            preparedPID = app.processIdentifier
        }
        if tap == nil { startTap() }
        guard tap != nil else { return state("Keyboard access unavailable", .systemOrange) }
        if focusedRoute(app) != nil { state("Forwarding shortcuts", .systemGreen) }
        else { state("Focus the connected desktop") }
    }

    private func activeBrowser() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.isActive,
              let path = app.bundleURL?.standardizedFileURL, viewers.values.contains(path) else { return nil }
        return app
    }

    private func focusedRoute(_ app: NSRunningApplication) -> Route? {
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, name as CFString, &value)
            return value
        }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.04)
        guard let focus = attribute(root, "AXFocusedUIElement"),
              CFGetTypeID(focus) == AXUIElementGetTypeID() else { return nil }
        var element = focus as! AXUIElement
        guard ["AXDescription", "AXTitle", "AXHelp"].contains(where: {
            (attribute(element, $0) as? String)?.hasSuffix(" (Shortcut forwarding)") == true
        }) else { return nil }

        // A page can choose its own label. Also verify the browser and enclosing web area.
        for _ in 0..<12 {
            guard let parent = attribute(element, "AXParent"),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            element = parent as! AXUIElement
            guard attribute(element, "AXRole") as? String == "AXWebArea" else { continue }
            let address = attribute(element, "AXURL")
            guard let url = (address as? URL) ?? (address as? String).flatMap(URL.init(string:)),
                  let browser = app.bundleURL, matchesViewer(url, in: browser), app.isActive else { return nil }
            return Route(pid: pid, url: url)
        }
        return nil
    }

    private func startTap() {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: { _, type, event, context in
                let relay = Unmanaged<ViewerShortcuts>.fromOpaque(context!).takeUnretainedValue()
                return relay.handle(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held.removeAll()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        }
        // Ignore synthetic input, including this Mac's own remote host events.
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return pass }
        let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if type == .keyUp || repeating {
            guard let route = held[key] else { return pass }
            if type == .keyUp { held.removeValue(forKey: key) }
            else if key == kVK_Space || !ShortcutPolicy.forwards(key, event.flags) { return nil }
            guard let app = activeBrowser(), app.processIdentifier == route.pid,
                  focusedRoute(app) == route else { return nil }
            deliver(event, to: route)
            return nil
        }
        held.removeValue(forKey: key)
        let disable = ShortcutPolicy.isDisable(key, event.flags)
        guard disable || ShortcutPolicy.forwards(key, event.flags),
              let app = activeBrowser(), let route = focusedRoute(app) else { return pass }
        if disable {
            // Disabling capture does not blur the page. Release outstanding forwarded keys first.
            for (code, owner) in held where owner == route {
                if let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false) {
                    up.flags = []
                    deliver(up, to: route)
                }
            }
            onDisable?()
            return nil
        }
        guard deliver(event, to: route) else { return pass }
        held[key] = route
        return nil
    }

    @discardableResult
    private func deliver(_ event: CGEvent, to route: Route) -> Bool {
        guard let events = Self.encoded(event) else { return false }
        for output in events { output.postToPid(route.pid) }
        return true
    }

    static func encoded(_ event: CGEvent) -> [CGEvent]? {
        guard let copy = event.copy() else { return nil }
        if !event.flags.intersection(ShortcutPolicy.shortcutModifiers).isEmpty {
            let marker = ShortcutPolicy.marker(event.flags)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: marker, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: marker, keyDown: false) else { return nil }
            // F13…F20 encode Shift, Control and Option. The prefix's Option bit
            // distinguishes non-Command chords without sending Command to the browser.
            down.flags = [.maskSecondaryFn, .maskShift, .maskControl]
            if !event.flags.contains(.maskCommand) { down.flags.insert(.maskAlternate) }
            up.flags = down.flags
            copy.flags.subtract(ShortcutPolicy.modifiers)
            return [down, up, copy]
        }
        return [copy]
    }
}
