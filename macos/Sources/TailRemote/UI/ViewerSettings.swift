import AppKit
import UniformTypeIdentifiers

extension AppDelegate {
    private enum ViewerKey {
        static let browser = "viewer.browser"
        static let system = "viewer.systemDefault"
        static let tab = "viewer.openInTab"
        static let forwarding = "viewer.commandForwarding"
        static let capture = "viewer.capture"
        static let paused = "viewer.paused"
        static let space = "viewer.spaceOnly"
        static let switching = "viewer.localSwitching"
        static let quit = "viewer.localQuit"
        static let noRepeat = "viewer.noRepeat"
        static let manual = "viewer.manualTrust"
    }

    private var chosenBrowser: URL? { UserDefaults.standard.url(forKey: ViewerKey.browser) }
    private var useSystemBrowser: Bool { UserDefaults.standard.bool(forKey: ViewerKey.system) }
    var forwardCommands: Bool { UserDefaults.standard.bool(forKey: ViewerKey.forwarding) }
    var useAppMode: Bool { !UserDefaults.standard.bool(forKey: ViewerKey.tab) }

    func viewerBrowser(for url: URL) -> URL? {
        if let chosenBrowser { return chosenBrowser }
        if !useSystemBrowser, let target = Self.resolveViewerAppModeTarget(for: url) {
            return target.appURL
        }
        return NSWorkspace.shared.urlForApplication(toOpen: url)
    }

    func viewerSettingsMenu() -> NSMenu {
        let menu = NSMenu()
        func option(_ title: String, _ action: Selector, checked: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        option("Automatic (prefer Chrome)", #selector(useAutomaticBrowser), checked: chosenBrowser == nil && !useSystemBrowser)
        option("System Default", #selector(selectSystemBrowser), checked: useSystemBrowser)
        if let chosenBrowser {
            let name = FileManager.default.displayName(atPath: chosenBrowser.path)
            option(name, #selector(chooseBrowser), checked: true)
            menu.items.last?.toolTip = chosenBrowser.path
        }
        option("Choose Browser…", #selector(chooseBrowser))
        menu.addItem(.separator())
        let browser = viewerBrowser(for: URL(string: "https://example.com")!)
        let id = browser.flatMap { Bundle(url: $0)?.bundleIdentifier }
        if let id, Self.chromiumAppModeBundleIDs.contains(id) {
            option("Browser Tab", #selector(openInTab), checked: !useAppMode)
            option("Standalone Window", #selector(openInWindow), checked: useAppMode)
        } else {
            menu.addItem(withTitle: id == "dev.serafim.fast" ? "Window managed by Yab" : "Browser handles window placement", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        option("Command Forwarding", #selector(toggleCommandForwarding), checked: forwardCommands)
        menu.items.last?.toolTip = "Enable the viewer decoder on Connect. Turn on system capture under Shortcut Settings to use this Mac."
        menu.addItem(withTitle: "Shortcut Settings", action: nil, keyEquivalent: "").submenu = shortcutMenu()
        return menu
    }

    @objc private func useAutomaticBrowser() {
        shortcuts.forget()
        UserDefaults.standard.removeObject(forKey: ViewerKey.browser)
        UserDefaults.standard.removeObject(forKey: ViewerKey.system)
    }

    @objc private func selectSystemBrowser() {
        shortcuts.forget()
        UserDefaults.standard.removeObject(forKey: ViewerKey.browser)
        UserDefaults.standard.set(true, forKey: ViewerKey.system)
    }

    @objc private func chooseBrowser() {
        let panel = NSOpenPanel()
        panel.title = "Choose Browser"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = chosenBrowser?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        shortcuts.forget()
        UserDefaults.standard.set(url, forKey: ViewerKey.browser)
        UserDefaults.standard.removeObject(forKey: ViewerKey.system)
    }

    @objc private func openInTab() { UserDefaults.standard.set(true, forKey: ViewerKey.tab) }
    @objc private func openInWindow() { UserDefaults.standard.set(false, forKey: ViewerKey.tab) }
    @objc private func toggleCommandForwarding() {
        UserDefaults.standard.set(!forwardCommands, forKey: ViewerKey.forwarding)
        if !forwardCommands {
            UserDefaults.standard.set(false, forKey: ViewerKey.capture)
            shortcuts.forget()
        }
        applyShortcutSettings()
    }
}

extension AppDelegate {
    private var captureEnabled: Bool {
        forwardCommands && UserDefaults.standard.bool(forKey: ViewerKey.capture)
    }

    func trustConnectedViewer(_ url: URL, _ browser: URL) {
        guard captureEnabled, !UserDefaults.standard.bool(forKey: ViewerKey.manual),
              let origin = ViewerOrigin.viewer(url) else { return }
        shortcuts.allow(origin, in: browser)
    }

    func applyShortcutSettings() {
        let defaults = UserDefaults.standard
        shortcuts.policy = ShortcutPolicy(
            spaceOnly: defaults.bool(forKey: ViewerKey.space),
            localSwitching: defaults.bool(forKey: ViewerKey.switching),
            localQuit: defaults.bool(forKey: ViewerKey.quit),
            repeatKeys: !defaults.bool(forKey: ViewerKey.noRepeat)
        )
        shortcuts.configure(enabled: captureEnabled, paused: defaults.bool(forKey: ViewerKey.paused))
    }

    @objc func pauseShortcuts() {
        UserDefaults.standard.set(true, forKey: ViewerKey.paused)
        applyShortcutSettings()
    }

    private func shortcutMenu() -> NSMenu {
        let menu = NSMenu()
        let defaults = UserDefaults.standard
        func toggle(_ title: String, _ key: String, inverted: Bool = false) {
            let item = menu.addItem(withTitle: title, action: #selector(changeShortcutSetting(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = key
            item.state = defaults.bool(forKey: key) != inverted ? .on : .off
        }
        menu.addItem(withTitle: shortcuts.status, action: nil, keyEquivalent: "")
        toggle("Capture System Shortcuts", ViewerKey.capture)
        if captureEnabled {
            let paused = defaults.bool(forKey: ViewerKey.paused)
            toggle(paused ? "Resume" : "Pause (⌃⇧⌘.)", ViewerKey.paused)
        }
        menu.addItem(withTitle: "Open Accessibility Settings…", action: #selector(openShortcutPermissions), keyEquivalent: "").target = self
        menu.addItem(.separator())
        toggle("Forward Only ⌘Space", ViewerKey.space)
        if !defaults.bool(forKey: ViewerKey.space) {
            toggle("Keep App and Window Switching Local", ViewerKey.switching)
            toggle("Keep ⌘Q Local", ViewerKey.quit)
            toggle("Allow Key Repeat (except Space)", ViewerKey.noRepeat, inverted: true)
        }
        menu.addItem(.separator())
        toggle("Trust Viewers Opened by Connect", ViewerKey.manual, inverted: true)
        menu.addItem(withTitle: "Add Trusted Viewer…", action: #selector(addTrustedViewer), keyEquivalent: "").target = self
        if !shortcuts.trusted.isEmpty {
            let forget = NSMenu()
            for origin in shortcuts.trusted.keys.sorted(by: { $0.address < $1.address }) {
                let item = forget.addItem(withTitle: origin.address, action: #selector(forgetViewer(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = origin
            }
            forget.addItem(.separator())
            forget.addItem(withTitle: "Forget All", action: #selector(forgetViewer(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Forget Trusted Viewer", action: nil, keyEquivalent: "").submenu = forget
        }
        return menu
    }

    @objc private func changeShortcutSetting(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let defaults = UserDefaults.standard
        let enable = !defaults.bool(forKey: key)
        if key == ViewerKey.capture {
            if enable {
                let alert = NSAlert()
                alert.messageText = "Forward system shortcuts from this Mac?"
                alert.informativeText = """
                Accessibility lets TailRemote intercept keyboard events system-wide. It forwards Command shortcuts only while a trusted remote desktop has focus in your chosen browser.

                Quit the separate TailRemote Shortcut app and disable its extension first. Press ⌃⇧⌘. to pause. Reconnect to activate the viewer.
                """
                alert.addButton(withTitle: "Enable")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                defaults.set(true, forKey: ViewerKey.forwarding)
                if !AXIsProcessTrusted() { _ = PlatformPermissions.request("control") }
            } else {
                shortcuts.forget()
            }
            defaults.set(false, forKey: ViewerKey.paused)
        }
        if key == ViewerKey.manual && enable { shortcuts.forget() }
        defaults.set(enable, forKey: key)
        applyShortcutSettings()
    }

    @objc private func openShortcutPermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func addTrustedViewer() {
        let alert = NSAlert()
        alert.messageText = "Trust a viewer in the selected browser"
        alert.informativeText = "Enter a TailRemote URL. All displays at this address and port will be trusted until TailRemote quits. Enable Command forwarding in the viewer’s Stream settings."
        let field = ViewerAddressField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "https://your-mac:7443"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Review")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), let origin = ViewerOrigin.viewer(url),
              let browser = viewerBrowser(for: url) else {
            let error = NSAlert()
            error.messageText = "Enter a valid HTTP or HTTPS TailRemote address and choose a browser."
            error.runModal()
            return
        }
        let review = NSAlert()
        review.messageText = "Trust " + origin.address + "?"
        review.informativeText = "Browser: " + browser.path + (url.scheme?.lowercased() == "http" ? "\nThis connection is unencrypted. Only use HTTP on a trusted network." : "")
        review.addButton(withTitle: "Trust Until Quit")
        review.addButton(withTitle: "Cancel")
        if review.runModal() == .alertFirstButtonReturn { shortcuts.allow(origin, in: browser) }
    }

    @objc private func forgetViewer(_ item: NSMenuItem) {
        shortcuts.forget(item.representedObject as? ViewerOrigin)
    }
}

// The menu-bar app has no standard Edit menu for the field editor.
private final class ViewerAddressField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let editor = currentEditor() {
            switch event.charactersIgnoringModifiers {
            case "v": editor.paste(nil)
            case "c": editor.copy(nil)
            case "x": editor.cut(nil)
            case "a": editor.selectAll(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
