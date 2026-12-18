import AppKit
import Carbon

// Runs without Accessibility, a live tap or sending events to any application.
@main
enum ViewerShortcutTests {
    static func main() {
        func viewer(_ text: String) -> ViewerOrigin? {
            URL(string: text).flatMap(ViewerOrigin.viewer)
        }
        precondition(viewer("https://remote.anwar.bd") == nil)
        precondition(viewer("https://REMOTE.anwar.bd./display/1") == nil)
        let allowed = viewer("https://mac.example")!
        precondition(viewer("https://MAC.example:443/display/1?test=1#fragment") == allowed)
        for url in ["https://mac.example.fake", "https://mac.example:7543", "http://mac.example",
                    "https://user@mac.example", "file:///display/1", "https://mac.example/other",
                    "https://mac.example/display/1/nested", "https://mac.example/display/../admin"] {
            precondition(viewer(url) != allowed, url)
        }
        let relay = ViewerShortcuts()
        let browser = URL(fileURLWithPath: "/Applications/Example.app")
        let desktop = URL(string: "https://mac.example/display/1")!
        precondition(!relay.matchesViewer(desktop, in: browser))
        relay.registerViewer(URL(string: "https://mac.example")!, in: browser)
        precondition(relay.matchesViewer(desktop, in: browser))
        precondition(!relay.matchesViewer(desktop, in: URL(fileURLWithPath: "/Applications/Other.app")))
        precondition(!relay.matchesViewer(URL(string: "https://mac.example.fake")!, in: browser))
        precondition(!relay.matchesViewer(URL(string: "https://mac.example/admin")!, in: browser))
        relay.clearViewers()
        precondition(!relay.matchesViewer(desktop, in: browser))

        for flags: CGEventFlags in [[], .maskShift, .maskAlphaShift] {
            precondition(!ShortcutPolicy.forwards(kVK_ANSI_A, flags))
        }
        let escape: CGEventFlags = [.maskControl, .maskShift, .maskCommand]
        precondition(ShortcutPolicy.isDisable(kVK_ANSI_Period, escape))
        precondition(!ShortcutPolicy.forwards(kVK_ANSI_Period, escape))
        for key in [kVK_Tab, kVK_ANSI_Grave, kVK_ANSI_Q, kVK_Space, kVK_ANSI_W] {
            precondition(ShortcutPolicy.forwards(key, .maskCommand))
        }

        let codes = [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for bits in 2...15 {
            var flags: CGEventFlags = [.maskAlphaShift]
            if bits & 1 != 0 { flags.insert(.maskShift) }
            if bits & 2 != 0 { flags.insert(.maskControl) }
            if bits & 4 != 0 { flags.insert(.maskAlternate) }
            if bits & 8 != 0 { flags.insert(.maskCommand) }
            precondition(ShortcutPolicy.forwards(kVK_ANSI_T, flags))
            for down in [true, false] {
                let key = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_T), keyDown: down)!
                key.flags = flags
                let output = ViewerShortcuts.encoded(key)!
                precondition(output.map(\.type) == [.keyDown, .keyUp, key.type])
                for prefix in output.prefix(2) {
                    precondition(prefix.getIntegerValueField(.keyboardEventKeycode) == codes[bits & 7])
                    var expected: CGEventFlags = [.maskSecondaryFn, .maskShift, .maskControl]
                    if bits & 8 == 0 { expected.insert(.maskAlternate) }
                    precondition(prefix.flags == expected)
                }
                precondition(output[2].flags == .maskAlphaShift && key.flags == flags)
                precondition(output[2].getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_T)
                key.flags = []
                precondition(ViewerShortcuts.encoded(key)?.count == 1)
            }
        }
        print("PASS: connected viewer checks, local escape, 14 shortcut combinations and key releases")
    }
}
