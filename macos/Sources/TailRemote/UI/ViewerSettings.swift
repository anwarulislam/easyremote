import AppKit
import UniformTypeIdentifiers

extension AppDelegate {
    private enum ViewerKey {
        static let browser = "viewer.browser"
        static let system = "viewer.systemDefault"
        static let tab = "viewer.openInTab"
        static let capture = "viewer.forwardAllShortcuts"
    }

    private var chosenBrowser: URL? { UserDefaults.standard.url(forKey: ViewerKey.browser) }
    private var useSystemBrowser: Bool { UserDefaults.standard.bool(forKey: ViewerKey.system) }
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
        option("Automatic (prefer Chromium browsers)", #selector(useAutomaticBrowser), checked: chosenBrowser == nil && !useSystemBrowser)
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
        if let id, Self.isRecognizedChromiumAppModeBundleID(id) {
            option("Browser Tab", #selector(openInTab), checked: !useAppMode)
            option("Standalone Window", #selector(openInWindow), checked: useAppMode)
        } else {
            menu.addItem(withTitle: id == "dev.serafim.fast" ? "Window managed by Yab" : "Browser handles window placement", action: nil, keyEquivalent: "")
        }
        menu.addItem(.separator())
        option("Forward All Shortcuts", #selector(toggleShortcuts), checked: captureEnabled)
        if captureEnabled {
            menu.addItem(withTitle: shortcuts.status, action: nil, keyEquivalent: "")
            menu.addItem(withTitle: "⌃⇧⌘. turns forwarding off", action: nil, keyEquivalent: "")
            if !AXIsProcessTrusted() {
                option("Open Accessibility Settings…", #selector(openShortcutPermissions))
            }
        }
        return menu
    }

    @objc private func useAutomaticBrowser() {
        shortcuts.clearViewers()
        UserDefaults.standard.removeObject(forKey: ViewerKey.browser)
        UserDefaults.standard.removeObject(forKey: ViewerKey.system)
    }

    @objc private func selectSystemBrowser() {
        shortcuts.clearViewers()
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
        shortcuts.clearViewers()
        UserDefaults.standard.set(url, forKey: ViewerKey.browser)
        UserDefaults.standard.removeObject(forKey: ViewerKey.system)
    }

    @objc private func openInTab() { UserDefaults.standard.set(true, forKey: ViewerKey.tab) }
    @objc private func openInWindow() { UserDefaults.standard.set(false, forKey: ViewerKey.tab) }

    private var captureEnabled: Bool { UserDefaults.standard.bool(forKey: ViewerKey.capture) }

    func applyShortcutSettings() {
        shortcuts.configure(enabled: captureEnabled)
    }

    func disableShortcuts() {
        UserDefaults.standard.set(false, forKey: ViewerKey.capture)
        applyShortcutSettings()
    }

    @objc private func toggleShortcuts() {
        if captureEnabled { return disableShortcuts() }
        let alert = NSAlert()
        alert.messageText = "Forward all shortcuts to the remote Mac?"
        alert.informativeText = """
        TailRemote uses Accessibility to capture shortcuts while a desktop opened through Connect has focus. This includes app switching and quitting. Press ⌃⇧⌘. to turn forwarding off.
        """
        alert.addButton(withTitle: "Enable")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if !AXIsProcessTrusted() { _ = PlatformPermissions.request("control") }
        UserDefaults.standard.set(true, forKey: ViewerKey.capture)
        applyShortcutSettings()
    }

    @objc private func openShortcutPermissions() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
