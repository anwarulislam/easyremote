# EasyRemote changes

## 1.0.3 · 2026-12-20

* Fixed a connection timeout on large Mac displays. The browser checks its H.264 capabilities and the Mac fits the picture to the negotiated video limits on both local and Internet routes.
* The viewer requests a fresh frame if the first one goes missing and retries in SD if necessary. It waits for a picture before sending input and distinguishes a missing picture from a failed network connection.

## 1.0.2 · 2026-12-19

* Integrated [TailRemote 2.3.1](https://github.com/LewisOrton/tailremote/compare/ad11d54aa2bdca07dc7a1bf3186b5a1128c199a8...fcf31442351744d04ca732b5cd0fa0e9da79eb20), including the macOS Tailscale Serve fix for App Store installations and restricted socket lookups.
* Private sessions now support multiple viewer windows on one device, Display P3 capture, stereo Opus and an optional Ctrl/Command swap on supported desktops. The Mac app also supports Command-Q.
* Tightened private session ownership, local management authentication, upload handling, privileged input checks and TailRTC packet handling. Internet sessions retain one-time Mac approval, local route preference and separate control and pointer channels.
* Updated the inherited Linux and Windows sources. This release ships the Apple Silicon Mac build.

## 1.0.1 · 2026-12-18

* TailRTC now handles Internet sharing as well as LAN and Tailscale. The Mac uses VideoToolbox for H.264. The Google WebRTC framework and its Swift package dependency have been removed.
* The Mac discovers its public UDP mapping on the media socket and gives local addresses priority. Remote sessions still require explicit approval, a signed answer, encrypted direct media and separate control and pointer channels.
* Mac DMG, ZIP and tar.xz downloads are each checked against a 1,000,000-byte limit. The installed app uses more space. This version remains ad hoc signed and unnotarized.

## 1.0.0 · 2026-12-18

* Connect and Recents request access immediately on the homepage. Rename saved computers there at any time.
* The Mac shows the requesting browser, device, code and countdown. Approve is the primary action. Keyboard and mouse control defaults on when Accessibility permits it.
* WebRTC checks local routes first, then uses the remaining direct candidates when needed.
* Version tags publish Mac packages, checksums and matching source. The first release is ad hoc signed and unnotarized.

## Initial development

* Derived from TailRemote fork commit 33eebd2. Retained the mobile magnifier, private viewer and platform source history.
* Added separate macOS identity, Internet sharing, native approval, protected signing key, ScreenCaptureKit video, optional authorized input, direct WebRTC, browser Recents, Cloudflare signaling and regression tests.
* Disabled the inherited updater, cross-platform publishing and release mirroring. Added EasyRemote preview builds and an independent upstream tracking branch.

[Earlier TailRemote changes](docs/upstream/TailRemote-changelog.md) are preserved for attribution.
