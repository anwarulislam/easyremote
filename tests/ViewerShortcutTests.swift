import AppKit
import Carbon

// Runs without Accessibility, a live tap or sending events to any application.
@main
enum ViewerShortcutTests {
    static func main() {
        func viewer(_ text: String) -> ViewerOrigin? {
            URL(string: text).flatMap(ViewerOrigin.viewer)
        }
        let allowed = viewer("https://mac.example")!
        precondition(viewer("https://MAC.example:443/display/1?test=1#fragment") == allowed)
        for url in ["https://mac.example.fake", "https://mac.example:7443", "http://mac.example",
                    "https://user@mac.example", "file:///display/1", "https://mac.example/other",
                    "https://mac.example/display/1/nested", "https://mac.example/display/../admin"] {
            precondition(viewer(url) != allowed, url)
        }
        let relay = ViewerShortcuts()
        relay.allow(allowed, in: URL(fileURLWithPath: "/Applications/Example.app"))
        precondition(relay.trusted.count == 1)
        // Connect can register a viewer before the capture preference changes.
        relay.configure(enabled: true, paused: true)
        relay.configure(enabled: false, paused: false)
        precondition(relay.trusted[allowed] != nil)
        precondition(ViewerShortcuts.Decoder(label: "Remote desktop") == nil)
        precondition(ViewerShortcuts.Decoder(label: "Remote desktop (Command forwarding)") == .legacy)
        precondition(ViewerShortcuts.Decoder(label: "Bureau à distance (Command forwarding: automatic)") == .automatic)
        relay.forget(allowed)
        precondition(relay.trusted.isEmpty)

        var policy = ShortcutPolicy()
        precondition(policy.forwards(kVK_Space, .maskCommand, repeating: false))
        precondition(!policy.forwards(kVK_Space, .maskCommand, repeating: true))
        precondition(!policy.forwards(kVK_ANSI_A, .maskControl, repeating: false))
        precondition(policy.forwards(kVK_ANSI_T, .maskCommand, repeating: true))
        precondition(!policy.forwards(kVK_ANSI_Period, [.maskControl, .maskShift, .maskCommand], repeating: false))
        policy.localSwitching = true
        policy.localQuit = true
        policy.repeatKeys = false
        for key in [kVK_Tab, kVK_ANSI_Grave, kVK_ANSI_Q] {
            precondition(!policy.forwards(key, .maskCommand, repeating: false))
        }
        precondition(!policy.forwards(kVK_ANSI_T, .maskCommand, repeating: true))
        policy.spaceOnly = true
        precondition(policy.forwards(kVK_Space, .maskCommand, repeating: false))
        precondition(!policy.forwards(kVK_Space, [.maskCommand, .maskShift], repeating: false))
        precondition(!policy.forwards(kVK_ANSI_W, .maskCommand, repeating: false))

        let codes = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (bits, marker) in codes.enumerated() {
            var flags: CGEventFlags = [.maskCommand, .maskAlphaShift]
            if bits & 1 != 0 { flags.insert(.maskShift) }
            if bits & 2 != 0 { flags.insert(.maskControl) }
            if bits & 4 != 0 { flags.insert(.maskAlternate) }
            for down in [true, false] {
                let key = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_T), keyDown: down)!
                key.flags = flags
                let output = ViewerShortcuts.encoded(key, decoder: .legacy)!
                precondition(output.map(\.type) == [.keyDown, .keyUp, key.type])
                for prefix in output.prefix(2) {
                    precondition(prefix.getIntegerValueField(.keyboardEventKeycode) == marker)
                    precondition(prefix.flags == [.maskSecondaryFn, .maskShift])
                }
                precondition(output[2].flags == .maskAlphaShift && key.flags == flags)
                precondition(output[2].getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_T)
                let automatic = ViewerShortcuts.encoded(key, decoder: .automatic)!
                precondition(automatic.map(\.type) == [.keyDown, .keyUp, key.type])
                for prefix in automatic.prefix(2) {
                    precondition(prefix.getIntegerValueField(.keyboardEventKeycode) == marker)
                    precondition(prefix.flags == [.maskSecondaryFn, .maskShift, .maskControl])
                }
                precondition(automatic[2].flags == .maskAlphaShift)
                key.flags = []
                precondition(ViewerShortcuts.encoded(key, decoder: .legacy)?.count == 1)
            }
        }
        print("PASS: viewer trust, shortcut policy, eight modifier combinations and key releases")
    }
}
