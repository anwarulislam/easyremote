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

### Forwarding keyboard shortcuts

Install this build on both Macs, refresh older viewer tabs, and quit any
standalone shortcut helper. On the controlling Mac, enable **Viewer → Forward
All Shortcuts** and grant TailRemote Accessibility access when prompted.
Use **Connect** and click the remote desktop. The menu bar icon turns green
when forwarding is active. Press **⌃⇧⌘.** to turn it off locally.

The single switch starts off, including after an upgrade from Command-only
capture. Command, Control and Option combinations, including app switching
and quit, go to the remote Mac. Ordinary typing and Shift alone continue
through the browser. Shortcuts reserved by macOS may stay local.

Connect records the viewer origin and selected browser in memory. The Mac
app checks the frontmost browser, focused desktop and enclosing web address
for every shortcut. Changing browsers or quitting clears those registrations.
A manually opened URL needs a matching Connect registration in this session.
There is no separate browser setting or trust prompt.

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
