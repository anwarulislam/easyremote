# Development, Packaging & Testing

This document covers building TailRemote from source, signing/notarizing macOS releases, and running end-to-end tests.

---

## Build from Source

### macOS
Requires Xcode Command Line Tools (Swift 5.10+) on Apple Silicon (macOS 13.0+):

```sh
./macos/install.sh
open ~/Applications/TailRemote.app
```

This builds `TailRemote.app`, installs it to `~/Applications/TailRemote.app`, and symlinks the CLI to `/opt/homebrew/bin/tailremote`.

Settings are persisted in `~/Library/Application Support/TailRemote/settings.json`.

### Windows
Requires CMake 3.24+ and Visual Studio 2022 Build Tools. See [windows/README.md](../windows/README.md) for full Windows setup and build instructions:

```powershell
.\windows\build.ps1 -Architecture x64
```

### Omarchy / Arch Linux
Requires CMake, Ninja, GCC, `wayland`, `wayland-protocols`, `libpipewire`, `wl-clipboard`, and `curl`:

```sh
./tailrtc/scripts/build_mbedtls_min.sh
cmake -S linux -B linux/build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build linux/build
ctest --test-dir linux/build --output-on-failure
```

### Slim WebRTC Source Build (macOS Benchmark / Receiver Harness Only)
Production macOS, Windows, and Linux builds use the in-tree C `tailrtc/` engine. If you want to run the macOS head-to-head `MediaTransport` benchmark against libwebrtc M158 as a reference receiver:

```sh
# macOS: build slim WebRTC.xcframework for the reference receiver / benchmark harness
./scripts/webrtc/build-macos.sh
TAILREMOTE_WEBRTC_LOCAL_PATH=/path/to/WebRTC.xcframework swift test --package-path macos
```

---

## Packaging & Notarization (macOS Release)

To build a signed `.dmg` and `.zip` for distribution (requires a `Developer ID Application` certificate):

```sh
# One-time setup for Apple notarization credentials
xcrun notarytool store-credentials tailremote \
  --apple-id <your-apple-id> \
  --team-id <YOUR_TEAM_ID> \
  --password <app-specific-password>

# Build, sign with hardened runtime, notarize, and staple
NOTARY_PROFILE=tailremote ./macos/release.sh
```

Output artifacts are written to `macos/dist/`.

---

## Choosing a viewer on macOS

On the controlling Mac, open the TailRemote menu bar icon → **Viewer**.
**Automatic** preserves the Chrome preference. **System Default** follows macOS.
**Choose Browser…** saves the path to an application anywhere on disk.
Select the app again if it moves. Supported Chromium browsers offer **Browser Tab**
and **Standalone Window**. Yab receives a normal link and controls window
placement through its own Small Window settings.

**Command Forwarding** starts off. Install the updated app on both Macs and
reload any pre-update viewer tabs once. Subsequent native setting changes apply
to already-open trusted desktops without reconnecting, including tabs opened
before capture was enabled.

## Capturing system shortcuts on the controlling Mac

1. Quit the standalone TailRemote Shortcut helper and disable its browser extension.
2. In the TailRemote menu bar, choose **Viewer → Choose Browser…**.
3. Under **Viewer → Shortcut Settings**, enable **Capture System Shortcuts**.
   This is the same switch as **Viewer → Command Forwarding**. Grant
   Accessibility to TailRemote if prompted.
4. Connect and click the remote desktop. Green means ready, orange indicates a
   pause or access problem. Hover over the icon for status. Press **⌃⇧⌘.** to
   pause from the remote desktop and use **Resume** in Shortcut Settings.
5. To limit forwarding, choose **Forward Only ⌘Space**, or keep app/window
   switching and ⌘Q local independently. Space never auto-repeats.

By default, Connect trusts the selected browser and the exact scheme, host and
port until TailRemote quits, even when capture is initially off. Disabling
capture immediately stops forwarding without clearing trust. Turn off **Trust Viewers Opened by Connect** to
clear the list and require manual approval. **Add Trusted Viewer…** accepts a
direct link, including a LAN URL. Trust applies to all displays on that origin.
Only approve servers you control. Use HTTPS whenever possible. To remove a
viewer, choose **Forget Trusted Viewer**. Changing browsers also clears trust.
After restarting TailRemote, use Connect or add the address again.

The app checks the frontmost browser, focused Accessibility element and web
area URL. It passes shortcuts through locally when it cannot verify the viewer.
Some browsers may not expose the required Accessibility information.
The standalone helper and the built-in tap should never run together.

## Forwarding Command shortcuts in the browser viewer

For a macOS host, open **Stream → Advanced & diagnostics → Command forwarding**
on a desktop viewer. Each display has three modes.

- **Automatic** (default) follows the native app on the controlling Mac.
- **Off** opts this display out, even when native capture is enabled.
- **On** supports older keyboard helpers and the native app.

Disable any extension that already decodes shortcuts. The viewer advertises
decoder support by appending ` (Command forwarding: automatic)` or
` (Command forwarding)` to the focused desktop's localized accessibility label.
Off removes both labels. Only the native app can intercept system shortcuts.
It checks trust and focus before sending each shortcut. No polling from the
page, injected scripts or navigation are needed to change capture state.

Automatic reserves Ctrl+Shift+F13 through Ctrl+Shift+F20. On uses the previous
Shift+F13 through Shift+F20 protocol. Each marker consists of a key down and up,
followed by the plain physical key event within 250 ms. The function key
number is 13 plus the modifier bits (Shift 1, Control 2, Option 4). Command
is implied. For example, Ctrl+Shift+F13 followed by Space forwards ⌘ Space.
Normal modifier transitions still go through the viewer. Focus loss and
input resets discard incomplete sequences. No host protocol changes are required.

## End-to-End Tests

With a virtual display active on macOS, run the visual input fixture on the host:

```sh
swift tests/e2e/input-fixture.swift
```

On the viewer machine (Chrome + Node.js 22+):

```sh
HEADED=1 node tests/e2e/viewer.mjs "$HOST_URL/display/virtual" --fixture
```

## Releases in anwarulislam/tailremote

Each push to main builds the newest stable upstream version whose commit
is in main. The Release workflow refreshes the same GitHub release, including
its tag, packages and checksums. Use the commit linked in the release notes
to identify an exact build. The macOS app is ad hoc signed without Apple
notarization and the Windows binaries are unsigned. Automatic publishing
only targets GitHub. The upstream manual signing workflow stays available.

Review upstream releases runs every six hours and can also be run manually
from Actions. It opens a PR for the latest stable tag, with no approval or
merge step. Review workflow changes and resolve conflicts on the proposed
branch. Choose **Create a merge commit** to keep the upstream commit in
main's history. Squashing or rebasing loses the ancestry used to select the
version. A closed PR stays closed until you reopen it.

Run `tests/fork-release.sh` to exercise version selection, PR deduplication,
first publish, superseded builds and asset replacement using local Git remotes.
