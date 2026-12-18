# EasyRemote

Help someone on a Mac from a browser. The person at the Mac must approve every Internet session, including return visits. Neither person needs an account.

[Open EasyRemote](https://remote.anwar.bd) · [Mac preview builds](https://github.com/anwarulislam/easyremote/actions/workflows/preview.yml) · [Build from source](docs/DEVELOPMENT.md) · [Test record](docs/VALIDATION.md)

**Testing preview for Apple Silicon on macOS 13 or later.** The Mac build is ad hoc signed for testing. There is no notarized release yet. For a local build follow the development guide. CI downloads require a GitHub login. Browser access to a host needs no login.

## Testing

1. Launch EasyRemote on the Mac. In **Internet**, grant Screen Recording and turn on sharing. Grant Accessibility only if you want to allow remote keyboard and mouse input. Restart the app if macOS asks. Share the ID, link or QR code with the person helping you.
2. On a phone with Wi-Fi off, open the link over cellular. For this test keep Tailscale off at both ends. Opening the link should leave the Mac quiet. Choose whether to request control and press **Request Access**.
3. Compare the six-digit reference over a trusted call. The name is self-reported. On the Mac select the display and press **Allow once**. Leave control off first. Verify the screen appears and the phone cannot type or click. End the session from the menu bar.
4. Open [Recents](https://remote.anwar.bd/) in the same browser. Choose the Mac. Request control again. A new reference and a second approval are required. On the Mac check **Control keyboard and mouse** and allow once. Test a harmless edit in a blank document. Use trackpad mode or tap to switch to direct touch, pinch to zoom, and open the on-screen keyboard. End from the browser.
5. Record the devices, browser versions, elapsed time, outcome and candidate types shown in the app. Do not share the ID, link, SDP, network addresses or private contents. Test rejection, lock, sleep, mobile data loss and resuming from Recents separately. See the [validation checklist](docs/VALIDATION.md).

The HD/SD button changes capture output resolution and frame rate. The host chooses one display at approval. Internet audio, clipboard, file transfers and native shortcut forwarding are unavailable in this preview. The original private viewer retains its own feature set. Windows and Linux directories are preserved TailRemote sources for later ports.

## Troubleshooting

* **Unavailable** can mean offline, muted, busy, invalid ID or disabled sharing. Check the Internet switch, status and local permissions. Reset ID revokes the current ID online. Old links then stop working.
* **Direct connection failed** means the peers could not complete a direct session. Try another network. Carrier NAT, UDP filtering and restrictive firewalls can prevent a connection. Tailscale and LAN are separate options that must be enabled explicitly. EasyRemote never falls back to a relay in Internet mode.
* **Device key changed** means the browser's saved identity differs. Stop and confirm the new identity with the Mac owner before forgetting that entry.
* **Control unavailable** means the owner needs to grant Accessibility and then approve control on a new request. Internet control is disabled on secure input fields and the locked desktop. Use the menu bar to stop sharing at any time.
* **Removing the preview**. Turn off sharing, reset the ID while online if retiring the device, disable login and any private remote unlock helper, quit, then remove EasyRemote.app and its CLI link if installed. Forget saved computers in the browser.

## Source and lineage

EasyRemote is an independent modification of [TailRemote](https://github.com/LewisOrton/tailremote) under [GNU AGPL v3](LICENSE). It starts at [anwarulislam/tailremote 33eebd2](https://github.com/anwarulislam/tailremote/tree/33eebd2a03ff80ebece3227503c1992fbf9e0a36). The original code and notices remain in history. See [changes](CHANGELOG.md), [third-party licenses](THIRD_PARTY_LICENSES.md), [security and data handling](SECURITY.md) and the [original plan](plan.md).

The website's Source link points to the deployed commit. The private viewer also includes its source link in the settings dialog. The branch [tailremote-main](https://github.com/anwarulislam/easyremote/tree/tailremote-main) follows LewisOrton's main every six hours. Review changes in separate PRs before integrating them into EasyRemote. No upstream release tags or publishing destinations are mirrored.
