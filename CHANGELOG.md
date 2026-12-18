# EasyRemote changes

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
