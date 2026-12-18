import AppKit

@MainActor
final class InternetCard: NSObject {
    let view = NSView()
    let tailscaleSwitch = NSButton(checkboxWithTitle:"Accept Tailscale connections",target:nil,action:nil)
    private let host: HostController
    private var internet: InternetHost { host.internet }
    private let toggle = NSSwitch()
    private let state = HubTheme.makeLabel("",size:12,weight:.medium,color:.secondaryLabelColor)
    private let number = HubTheme.makeLabel("",size:26,weight:.semibold,monospaced:true)
    private let mute = NSButton(checkboxWithTitle:"Mute requests",target:nil,action:nil)
    private let remote = NSTextField()
    private lazy var reset = button("Reset ID",#selector(resetID))
    private lazy var end = button("End Session",#selector(endSession))
    private lazy var copyID = button("Copy ID",#selector(copyNumber))
    private lazy var copyLink = button("Copy Link",#selector(copyURL))
    private lazy var qr = button("QR",#selector(showQR))
    private let popover = NSPopover()
    private func button(_ title:String, _ action:Selector) -> NSButton {
        let result = NSButton(title:title,target:self,action:action)
        result.controlSize = .regular
        return result
    }
    init(host:HostController) {
        self.host = host
        super.init()
        view.translatesAutoresizingMaskIntoConstraints = false
        tailscaleSwitch.target = self; tailscaleSwitch.action = #selector(setTailscale)
        toggle.target = self; toggle.action = #selector(setEnabled)
        mute.target = self; mute.action = #selector(setMuted)
        end.contentTintColor = .systemRed
        remote.placeholderString = "Enter Remote ID"
        remote.target = self; remote.action = #selector(connect)
        remote.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        let line = NSBox(); line.boxType = .separator
        let description = HubTheme.makeLabel("Anyone with your ID can ask. Each session needs your approval.",size:12,color:.secondaryLabelColor)
        let stack = HubTheme.makeStack([
            NSStackView(views:[HubTheme.makeLabel("Internet sharing",size:14,weight:.semibold),toggle,HubTheme.makeSpacer(),state]),
            NSStackView(views:[number,HubTheme.makeSpacer(),end]),
            NSStackView(views:[copyID,copyLink,qr,HubTheme.makeSpacer(),reset]),
            description, mute, line,
            NSStackView(views:[remote,button("Connect",#selector(connect))])
        ],orientation:.vertical,alignment:.width,spacing:9)
        view.addSubview(stack); stack.pinEdges(to:view)
        refresh()
    }
    func refresh() {
        let id = internet.id
        number.stringValue = id.isEmpty ? "— — —" : [id.prefix(3),id.dropFirst(3).prefix(3),id.suffix(3)].joined(separator:" ")
        state.stringValue = internet.status
        state.textColor = internet.online ? .systemGreen : .secondaryLabelColor
        toggle.state = internet.enabled ? .on : .off
        toggle.isEnabled = !internet.resetting
        mute.state = internet.muted ? .on : .off
        tailscaleSwitch.state = host.acceptTailscale ? .on : .off
        end.isHidden = !internet.sharing
        for b in [copyID,copyLink,qr,reset] { b.isEnabled = !id.isEmpty && !internet.resetting }
        if internet.reserved { popover.close() }
    }
    @objc private func setTailscale() { host.acceptTailscale = tailscaleSwitch.state == .on }
    @objc private func setEnabled() {
        if toggle.state == .on && !CGPreflightScreenCaptureAccess() {
            _ = PlatformPermissions.request("screen")
            if !CGPreflightScreenCaptureAccess() { toggle.state = .off; return }
        }
        internet.toggle(toggle.state == .on)
    }
    @objc private func setMuted() { internet.mute(mute.state == .on) }
    @objc private func endSession() { internet.end() }
    private func copy(_ value:String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value,forType:.string) }
    @objc private func copyNumber(){ copy(internet.id) }
    @objc private func copyURL(){ copy(internet.link) }
    @objc private func showQR() {
        let controller = NSViewController()
        let frame = NSView(frame:NSRect(x:0,y:0,width:230,height:230))
        frame.wantsLayer = true; frame.layer?.backgroundColor = NSColor.white.cgColor
        let code = QRCodeImage.makeCrispView(image:QRCodeImage.make(from:internet.link))
        frame.addSubview(code); code.pinEdges(to:frame,inset:20)
        controller.view = frame
        popover.contentViewController = controller; popover.behavior = .transient
        popover.show(relativeTo:qr.bounds,of:qr,preferredEdge:.maxY)
    }
    @objc private func resetID() {
        popover.close()
        let alert = NSAlert()
        alert.messageText = "Reset your EasyRemote ID?"
        alert.informativeText = "This ends sharing and revokes the current ID. Old links will stop working."
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:"Reset ID")
        if alert.runModal() == .alertSecondButtonReturn { internet.reset() }
    }
    @objc private func connect() {
        let id = remote.stringValue.filter { $0 != " " && $0 != "-" }
        guard id.range(of:"^[0-9]{9}$",options:.regularExpression) != nil,
              let url = URL(string:InternetHost.origin+"/connect?id="+id) else {
            remote.placeholderString = "Enter all nine digits"; remote.selectText(nil); NSSound.beep(); return
        }
        NSWorkspace.shared.open(url)
    }
}
