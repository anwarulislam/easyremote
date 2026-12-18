// Private, temporary browser session for tests/internet/webkit.mjs.
import WebKit
import AppKit
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
let cfg=WKWebViewConfiguration()
cfg.websiteDataStore = .nonPersistent()
let page=WKWebView(frame:NSRect(x:0,y:0,width:390,height:706),configuration:cfg)
let window=NSWindow(contentRect:NSRect(x:30,y:50,width:390,height:706),styleMask:.borderless,backing:.buffered,defer:false)

window.contentView=page
// Intentionally keep the window hidden to exercise WebKit timer throttling.
guard CommandLine.arguments.count == 3,
      CommandLine.arguments[1].range(of: "^[0-9]{9}$", options: .regularExpression) != nil,
      ["https://remote.anwar.bd", "http://127.0.0.1:5173"].contains(CommandLine.arguments[2])
else { exit(2) }
let origin = CommandLine.arguments[2]
let url=URL(string:origin+"/connect?id="+CommandLine.arguments[1]+"&test")!
@MainActor
func check(_ s:String) async -> String {
    (try? await page.evaluateJavaScript(s)) as? String ?? ""
}
func out(_ text:String){print(text);fflush(stdout)}
@MainActor
func run() async {
    for attempt in 1...2 {
        page.load(URLRequest(url:url))
        var submitted=false,approved=false,got=false,last=""
        for _ in 0..<130 {
            try? await Task.sleep(nanoseconds:250_000_000)
            if !submitted {
                let sent=await check("document.querySelector('#connect')?.onsubmit && document.querySelector('#id')?.value ? (document.querySelector('#requestButton').click(), 'yes') : ''")
                submitted = sent=="yes"
                continue
            }
            let ref=await check("document.querySelector('#ref')?.textContent")
            if !approved && ref.hasPrefix("Request ") {
                 approved=true
                 out(ref)
            }
            let status=await check("document.querySelector('#feedback')?.innerText || document.querySelector('#progress')?.innerText")
            if last != status {
                out("Viewer "+status)
                last=status
            }
            let direct=await check("document.querySelector('#direct')?.title")
            let result=await check("String(document.querySelector('video')?.videoWidth)+'/'+document.querySelector('#direct')?.dataset.echo")
            if result=="640/ok" && !direct.isEmpty {
                out("PASS session \(attempt) · "+direct+" · "+result)
                _=await check("document.querySelector('#end').click()")
                try? await Task.sleep(nanoseconds:900_000_000)
                got=true
                break
            }
            if status.contains("could not") || status.contains("unavailable") || status.contains("expired") {break}
        }
        if !got {out("Fail"); exit(1)}
    }
    exit(0)
}
Task { @MainActor in await run() }
DispatchQueue.main.asyncAfter(deadline:.now()+72){exit(2)}
app.run()
