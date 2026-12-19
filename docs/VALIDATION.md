# EasyRemote validation and transport decision

## Actual paths

```text
Mac  ── outbound WSS ──> Cloudflare Worker + SQLite Durable Objects <── HTTPS/WSS ── browser
Mac  ── STUN/UDP 3478 ─> stun.cloudflare.com                        <── STUN/UDP ── browser
Mac  <================== direct WebRTC, DTLS/SRTP and SCTP =======================> browser
```

The site is static. The Worker checks Origin and limits upgrades. One enrolled host socket and a single pending viewer exchange JSON setup frames. The browser creates its offer locally before asking and sets it locally only after approval. The host and browser gather complete descriptions for one exchange. The signed answer covers request, viewer identity, grant and SDP. A successful selected pair and direct ready exchange precede capture. The broker drops the viewer socket on completion. The host keeps availability separate from media. See [wire contract](../shared/protocol/v1.md).

## EasyRemote 1.0.3

The original 640 × 360 pattern fit H.264 Level 3.1 and missed a failure on larger displays. With a 1920 × 1200 source the previous encoder received 9,000 blocks per picture where the negotiated limit was 3,600. This reproduced a session with working data channels and no video on both local and translated UDP routes.

With generated NV12 frames Chrome received 1200 × 750 at Level 3.1 and 1920 × 1200 at Level 5.0. The translated UDP test also dropped the entire first picture from a static display and received a replacement. A separate test kept video running after the signaling socket closed. These scenarios use isolated local sockets and generated content. Physical cellular routing and real desktop capture still require separate checks.

Chrome, Firefox and system WebKit each received two sessions over local routes. A same-router test with all local candidates removed timed out again. Both endpoints obtained public addresses from Cloudflare STUN, but a separate UDP check received no packets through those mappings. Both local control sockets received packets. This network cannot confirm cross-provider connectivity.

## EasyRemote 1.0.2

The TailRemote 2.3.1 integration passed all nine TailRTC suites with and without address and undefined behavior sanitizers, including dual-stack session coverage. All 168 JavaScript tests and nine Worker tests passed. The private viewer smoke test, shortcut checks, five release contract tests, Mac UI smoke test and 240-step fuzzer also passed.

With the local Worker and generated frames, Chrome and Firefox selected local routes on repeat connections. System WebKit received two sessions. Chrome also completed two mapped-only sessions via the local UDP translators, switched resolution, kept receiving video during a signaling outage and failed closed with no candidates. Each new session required a new approval. These tests do not exercise a physical cellular network, a real Tailscale Serve installation, or live desktop input.

## EasyRemote 1.0.1

Internet, LAN and Tailscale use the same TailRTC and VideoToolbox implementation. The browser provides its own WebRTC stack. Internet sharing enables additional checks only after approval. The host asks Cloudflare STUN for an IPv4 or IPv6 mapping on its bound UDP socket. It checks the source, response framing, transaction ID and any fingerprint before adding a server-reflexive candidate. Discovery cannot authorize a peer. The controlling browser must nominate a route using authenticated ICE and present the DTLS identity agreed at approval. Local candidates get a head start. Private sessions do not invoke this discovery service.

The original 1.0.0 DMG was 8,422,834 bytes. A clean local 1.0.1 build produced a roughly 665 KB DMG. Release CI checks each Mac archive and rejects a bundled or linked WebRTC framework. The installed bundle is about 1.9 MB. Download sizes vary by compiler and signature.

The C suites passed normally and with AddressSanitizer and UndefinedBehaviorSanitizer. They include IPv4 and IPv6 STUN discovery, incorrect transaction and sender rejection, retransmission, candidate emission, protected channel roles, private SCTP, audio, DTLS, SRTP, pacing and feedback. Session and channel tests passed 20 repeated runs. Browser tests exercised generated video, control and pointer test frames, HD/SD switching, reconnect with fresh approval, signaling loss and failure with no candidates. The Mac UI smoke test and 240-step fuzzer passed.

A same-router test restricted to real public mappings timed out. An independent UDP check also received no packets through the router's own external mappings. A separate test with two local address translators completed twice in Chrome and Firefox with host candidates excluded. This verifies mapped paths in a controlled network. It does not establish coverage for independent providers, mobile carriers or every NAT type. The earlier Google receiver benchmark and physical checks are separate from these results.

## Original preview record · 2026-12-18

Commands are in [the development guide](DEVELOPMENT.md). The starting point was anwarulislam/tailremote at 33eebd2. Local environment was Apple Silicon, command-line Swift 6.4.2, Python 3.9, CMake 3.31.10, Node 24 and Chrome.

| Check | Evidence |
| --- | --- |
| Inherited baseline | 135 Node tests, minifier and Chrome smoke passed. Minimal Mbed TLS built. The original Python release test needed deferred type annotations on Python 3.9. The local Swift test runner could not import XCTest without full Xcode. |
| Mac | Debug and optimized app bundles built with WebRTC linked. Ad hoc code-sign verification succeeded. GUI smoke, the 240-step deterministic fuzzer and shortcut checks passed. |
| Site and signaling | Three additional Node tests. Eight Worker tests for state transitions, expired and replayed decisions, identity, cancellation, origin, escalation, mute, competing requests, rejection, revocation and SDP rejection. Type-check, build and cf deployment dry run passed. |
| Two direct connections | Swift generated a moving 640×360 test pattern. Chrome decoded it and received an echo. One competing tab was denied. Re-entry via Recents required a second reference and approval. Selected pairs were host / host on each end. The local outage run took 6.77 s and 6.62 s from approval to video and echo. Both offers were 4,397 bytes and answers 2,660 bytes, including the JSON envelopes. |
| Direct-only checks | Quality changed 640×360 → 320×180 → 640×360. Video advanced for over seven seconds with signaling disconnected. Removing all candidates in a test browser produced a failure and no recent entry. A Chrome UDP preference alone did not block connectivity and was discarded as evidence. |
| Issues found | Resolved a viewer teardown on rtc.complete, an incorrect console key, a reconnect race while authenticating and a stale i18n hash. A simulated reconnect test now waits for restored availability before requesting again. |

## Cloudflare preview · 2026-12-18

The deployed site served the viewer and its matching source link over HTTPS. Private API routes returned 404. A temporary P-256 host tested signed registration, idle socket expiry, cancellation, reference matching, rejection and revocation on the public WSS endpoints. The mobile layout test used desktop Chrome with touch emulation. Public DNS returned the new records before the development Mac's system resolver, so these first checks used explicit DNS resolution with the normal domain and TLS validation. The initial response included an analytics script blocked by the site's content security policy. The site now requests unmodified responses.

Once the DNS cache expired, the standard Chrome and native Mac test ran through the public domain twice. Both direct pairs were host / host with video and echo after 7.04 s and 6.83 s. The second visit used Recents and required a fresh reference. Both HTTP responses had the current source link, no third-party script and the intended security policy. GitHub's Mac runner passed 158 XCTest checks after the offline hub fixture was updated.

Firefox 162 with H.264 and the local broker passed two sessions in 6.99 s and 6.90 s. The host reported host / prflx and Firefox reported host / host. A Playwright WebKit build gathered no candidates in 20 seconds and failed closed. The Mac's system WKWebView gathered host and srflx candidates, but it throttled the old polling loop when hidden. With a single gathering deadline and a completion listener, both WKWebView sessions decoded the pattern and echoed a message on host / host pairs. These were same-machine tests without a live desktop, so real phone, Safari app and cross-network results remain open.

## EasyRemote 1.0.0

Connect sent a control request directly from the homepage. A QR-style link caused no prompt until Connect. Recents used the saved nickname and sent a fresh request. The macOS UI smoke test checked the large primary and secondary actions, default control, view-only opt-out, disabled Accessibility and a single decision. Chrome and system WebKit selected local paths in generated-video tests. A separate test exercised delayed non-local candidates and cancellation with a simulated ICE connection. Real routed networks, VLAN isolation and physical keyboard input need separate testing.

## Remaining validation

The first version is ad hoc signed for testing. Complete these checks before broader distribution.

- Follow [the physical two-session test](../README.md#testing) using a real Mac screen, a second device, home Wi-Fi and mobile data with Tailscale off. Repeat on independent providers, IPv6 and a restrictive network. Include real blocked UDP, STUN failure and carrier NAT. Record only candidate kinds and timing.
- Verify actual Screen Recording and Accessibility denials, held-key release, secure fields, local termination, dismissal, mute, sleep, lock, app quit and abrupt browser loss. Verify Keychain persistence through reboot, key loss and ID reset. Confirm no prompt without explicit request and no replay.
- Test desktop Safari, iOS/iPadOS Safari, Android Chrome and Firefox H.264 before claiming support. Desktop Chrome mobile layout emulation does not cover phone hardware.
- Test Tailscale and LAN on active private networks with the broker down. Include shortcut forwarding, mobile gestures, clipboard, transfer and changing displays. Verify side-by-side installation, upgrade and removal on a clean Mac.
- Compare idle and live signaling counters at both ends. Audio, Internet clipboard and file transfers remain disabled until their separate opt-ins, authorization checks and direct channels are implemented and tested. No transfer or audio measurement is claimed.
- Complete independent security review, sustained usage and cost checks, Developer ID signing, notarization and matching public source and checksum verification.
