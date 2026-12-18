import AppKit

@MainActor
final class ApprovalPanel: NSObject, NSWindowDelegate {
    let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 436, height: 320),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let display = NSPopUpButton(frame: .zero, pullsDown: false)
    let control = NSButton(checkboxWithTitle: "Allow keyboard and mouse control", target: nil, action: nil)
    let reject = ModernButton(variant: .secondary, title: "Reject")
    let approve = ModernButton(variant: .primary, title: "Approve", leadingSymbol: "checkmark")
    let countdown = HubTheme.makeLabel(size: 12, weight: .medium, monospaced: true, color: .secondaryLabelColor)
    var result: ((Bool, Bool) -> Void)?

    init(browser: String?, reference: String, requested: Bool, available: Bool) {
        super.init()
        window.title = "EasyRemote · Access request"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true

        let label: String
        if let browser, browser.range(of: #"^(Chrome|Edge|Safari|Firefox|Opera|Samsung Internet|Browser)( on (Mac|Windows|Linux|iPad|iPhone|Android|ChromeOS))?$"#, options: .regularExpression) != nil {
            label = browser
        } else { label = "Web browser" }
        let badge = ThemedView(style: .fill(.controlAccentColor, alpha: 0.11))
        badge.layer?.cornerRadius = 11
        badge.pinSize(width: 42, height: 42)
        let symbol = HubTheme.makeSymbolView("rectangle.connected.to.line.below", size: 21, weight: .medium, tint: .controlAccentColor)
        badge.addSubview(symbol)
        symbol.pinCenter(in: badge)
        let title = HubTheme.makeStack([
            HubTheme.makeLabel(label, size: 17, weight: .semibold),
            HubTheme.makeLabel("Unverified browser · One session", size: 12, color: .secondaryLabelColor)
        ], orientation: .vertical, alignment: .leading, spacing: 3)
        updateCountdown(45)
        countdown.setContentCompressionResistancePriority(.required, for: .horizontal)
        let timer = HubTheme.makeStack([
            HubTheme.makeSymbolView("timer", size: 13, tint: .secondaryLabelColor), countdown
        ], orientation: .horizontal, alignment: .centerY, spacing: 4)
        let header = HubTheme.makeStack([badge, title, HubTheme.makeSpacer(), timer],
                                        orientation: .horizontal, alignment: .centerY, spacing: 10)

        let code = HubTheme.makeLabel(reference, size: 20, weight: .semibold, monospaced: true)
        code.setContentCompressionResistancePriority(.required, for: .horizontal)
        let codeRow = HubTheme.makeStack([HubTheme.makeLabel("Request code", size: 13, weight: .medium),
                                          HubTheme.makeSpacer(), code],
                                         orientation: .horizontal, alignment: .centerY, spacing: 8)
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let item = NSMenuItem(title: screen.localizedName, action: nil, keyEquivalent: "")
            item.representedObject = id
            display.menu?.addItem(item)
            if id.uint32Value == CGMainDisplayID() { display.select(item) }
        }
        display.translatesAutoresizingMaskIntoConstraints = false
        display.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        display.widthAnchor.constraint(lessThanOrEqualToConstant: 230).isActive = true
        display.setAccessibilityLabel("Screen to share")
        let screenTitle = HubTheme.makeLabel("Share screen", size: 13, weight: .medium)
        screenTitle.setContentCompressionResistancePriority(.required, for: .horizontal)
        let screenRow = HubTheme.makeStack([screenTitle, HubTheme.makeSpacer(), display],
                                           orientation: .horizontal, alignment: .centerY, spacing: 8)
        control.isEnabled = requested && available
        control.state = control.isEnabled ? .on : .off
        control.translatesAutoresizingMaskIntoConstraints = false
        var rows = [codeRow, HubTheme.makeDivider(), screenRow, HubTheme.makeDivider(),
                    HubTheme.makeStack([control, HubTheme.makeSpacer()], orientation: .horizontal, alignment: .centerY)]
        if !control.isEnabled {
            let reason = requested ? "View only. Enable Accessibility to allow control." : "The browser requested view-only access."
            rows.append(HubTheme.makeLabel(reason, size: 12, color: .secondaryLabelColor))
        }
        let card = HubTheme.makeCard(hasShadow: false)
        let settings = HubTheme.makeStack(rows, orientation: .vertical, alignment: .width, spacing: 11)
        card.addSubview(settings)
        settings.pinEdges(to: card, horizontal: 14, vertical: 12)
        let note = HubTheme.makeLabel("Confirm the code with someone you trust before approving.", size: 12,
                                      color: .secondaryLabelColor, singleLine: false)
        reject.onClick = { [weak self] in self?.finish(false) }
        approve.onClick = { [weak self] in self?.finish(true) }
        approve.isEnabled = display.selectedItem != nil
        let actions = HubTheme.makeStack([reject, approve], orientation: .horizontal, alignment: .centerY, spacing: 12)
        actions.distribution = .fillEqually
        let stack = HubTheme.makeStack([header, card, note, actions], orientation: .vertical, alignment: .width, spacing: 16)
        let root = ThemedView(translatesMask: true, style: .windowBackground)
        window.contentView = root
        root.addSubview(stack)
        stack.widthAnchor.constraint(equalToConstant: 392).isActive = true
        stack.pinEdges(to: root, horizontal: 22, vertical: 20)
        window.setContentSize(NSSize(width: 436, height: ceil(stack.fittingSize.height) + 40))
        window.initialFirstResponder = display
    }

    func updateCountdown(_ remaining: Int) {
        countdown.stringValue = String(format: "0:%02d", remaining)
        countdown.textColor = remaining <= 10 ? .systemOrange : .secondaryLabelColor
    }
    func show() {
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func dismiss() {
        result = nil
        window.orderOut(nil)
    }
    private func finish(_ grant: Bool) {
        let callback = result
        result = nil
        callback?(grant, grant && control.isEnabled && control.state == .on)
    }
    func windowWillClose(_ notification: Notification) { finish(false) }
}
