# EasyRemote implementation plan

**Purpose** — Build a standalone remote support product from TailRemote. Install EasyRemote on the computer being shared. The person helping opens a link in a browser, requests access and waits for someone at that computer to approve. Neither person needs an account.

**First deliverable** — A macOS host, a cross-platform browser viewer and a small service at `https://remote.anwar.bd`. Prove that a phone on mobile data can control a Mac on a different network with Tailscale off, no port forwarding and no traffic relay. End the session, choose the same Mac from Recents and demonstrate that access requires a second approval.

## 1. Instructions for the implementing agent

Work in a **new EasyRemote repository**. This document is the handoff. No prior conversation, private checkout, existing service, domain configuration, signing identity or cloud credentials should be assumed.

1. Import the source and history from [anwarulislam/tailremote at 33eebd2](https://github.com/anwarulislam/tailremote/tree/33eebd2a03ff80ebece3227503c1992fbf9e0a36). The full starting SHA is `33eebd2a03ff80ebece3227503c1992fbf9e0a36`. This includes the mobile cursor magnifier and simplified Mac shortcut forwarding. Use the commit because the fork's version tags move on rebuilds.
2. If starting from an empty directory, clone that repository without checking out files, rename the source remote to `tailremote-fork`, and create the local EasyRemote `main` from the pinned SHA. If the destination already contains work, preserve it and import on a separate branch. Keep this plan in the new repository.
3. Before the first push, review inherited workflows, publishing destinations, update URLs and product identity. Point `origin` only at the new EasyRemote repository. Keep [LewisOrton/tailremote](https://github.com/LewisOrton/tailremote) as a reference for reviewed upstream fixes. Leave both TailRemote repositories and their releases untouched.
4. Begin with milestones 0 and 1 below. Record commands, test results, connectivity failures and architectural decisions in the destination repository. Keep changes small enough to review independently. A locally running prototype is the first goal. Production deployment and public releases are separate steps.

### Platform scope

Match the [TailRemote host platforms](https://github.com/LewisOrton/tailremote/releases/tag/v2.2.0) at the chosen baseline.

| Role | Target | What to build now |
| --- | --- | --- |
| Host | macOS 13+ on Apple Silicon | **Only native host to implement, build, test and package in this phase.** Swift, AppKit and the existing native media stack. |
| Host | Windows 10 and 11 x64 | Preserve Win32/C++ sources. Plan a tray UI, secure device key storage, capture and input adapters. Defer builds and installers. |
| Host | Omarchy, Arch Linux x86_64 with Hyprland on Wayland | Preserve the C host and Arch packaging. Plan a visible approval UI for the signed-in desktop, secure key storage and session controls. Defer builds and packages. |
| Viewer | Modern desktop and mobile browsers | Ship now. Test Chromium and Safari on desktop, Safari on iPhone/iPad and Chrome on Android. Test Firefox with H.264 before declaring support. No native viewer required. |

Do not promise native iOS or Android hosting, Intel Mac support or support for every Linux desktop. A Windows or Linux user can still control a Mac through the browser in the first release.

## 2. Product decisions

- The host has three tabs in this order — **Internet**, **Tailscale**, **LAN**. Selecting a tab changes the visible settings. A separate switch controls whether that mode accepts connections. Preserve existing private-network behavior.
- Internet sharing starts off. Anyone with the ID can **request** access when enabled. Only a person at the host can grant it. No passwords, accounts, permanent approvals, unattended access or remote unlock in Internet mode.
- Each installation gets a stable public ID. The browser remembers recent computers locally. A saved ID, QR code, old link or previous approval grants no access.
- The service handles device registration, presence, abuse limits, requests, approval messages and WebRTC setup. All screen, audio, input, clipboard and file content travels directly between peers. **No TURN, media proxy, WebSocket data tunnel or server-side recording.**
- If a direct connection is impossible, explain the failure. Offer Retry, a different network or an explicit switch to Tailscale or LAN. Never silently switch modes or reuse an approval.
- Aim for zero incremental hosting cost at small scale. Static hosting, signaling, database operations, STUN, domain registration and signing can still cost money. No operating cost guarantee.

The exact ID format, limits, timeout values, infrastructure choices and implementation sequence below are proposed defaults. The product decisions above take priority.

## 3. User experience

### Host app

The Internet card shows an availability switch, online or offline state, the permanent ID, **Copy ID**, **Copy Link**, **QR** and an option to reset the ID. For example, display `482 917 635` and copy `https://remote.anwar.bd/connect?id=482917635`. Encode that same HTTPS link in the QR code. Keep the ID stable through restarts, updates, network changes and temporary sharing pauses.

Include an **Enter Remote ID** field and **Connect** button that open the system browser. Keep Recents on the website so there is just one history per browser profile. Keep Tailscale discovery and LAN links available without Internet service.

### Browser

1. At `/`, show an ID field, **Connect**, recent computers, a Mac download link and a source link. A direct link pre-fills the target. Opening or previewing a link must never trigger a prompt on the host.
2. At `/connect?id=482917635`, accept an optional display name and require a deliberate **Request Access** click. Normalize spaces and hyphens. Show waiting, cancellation, rejection, expiry, unavailable, rate-limited and direct-connection-failed states.
3. While waiting, show the same short random request reference as the host. It helps people confirm the right request over a call. A name or matching reference alone does not verify identity.
4. After approval and successful connection, open the existing responsive viewer. Include **End Session**, a direct-connection indicator and the granted permissions. Preserve pinch zoom, trackpad mode, the mobile magnifier and the browser's normal keyboard behavior.
5. Save only successful connections in `easyremote.recents.v1` in browser-local storage. Suggested fields are ID, user-chosen nickname, last successful time and public device-key fingerprint. Support rename, forget and clear all. Never persist session grants, SDP, ICE credentials or private keys in Recents. Clearing browser data removes history.

### Host approval and session controls

Show a native prompt on the unlocked desktop with the request reference, an explicitly unverified name, requested permissions and a countdown. Default to **View screen**. Offer **Control keyboard and mouse** when Accessibility is available. Add audio, clipboard and files as separate opt-ins only when implemented. Reject by default on timeout, lock or dismissal. A missing permission must never expand access.

Show a persistent menu bar indicator and visible **End Session** action throughout sharing. Keep the approval window and termination controls outside the remote input path. Do not let another remote session click Accept. For the first release, refuse Internet approval while any other remote controller is active and prevent concurrent control through private modes during Internet sharing. Block approval on a locked Mac.

Browser-only users must be able to control the desktop without a helper. The optional native **Forward All Shortcuts** feature requires a controller app and Accessibility. Preserve its existing checks for private viewers. Keep native system shortcut capture disabled for the shared Internet origin until it can verify the exact approved tab/session. A matching page label or domain is insufficient.

## 4. Architecture and traffic boundaries

```text
Connection setup
  Mac host ── outbound WSS ──► remote.anwar.bd ◄── HTTPS / WSS ── Browser
                                     │
                          Device registry and broker
  Mac host ─────────► STUN discovery ◄───────── Browser

Approved session
  Mac host ◄══════ direct encrypted WebRTC ══════► Browser
           video • audio • input • session controls
                   optional clipboard and files
```

The host can keep a lightweight socket open for availability. The viewer can close its signaling socket once the direct channel is ready. A signaling outage must not terminate a healthy established session or authorize a replacement. Send end-session, liveness and display-control messages over the direct channel. No public listener or router changes should be required on the host.

### Proposed service layout

| Component | Responsibilities |
| --- | --- |
| Static site and a small TypeScript API | Serve the landing page, viewer assets, protocol version and HTTPS/WSS endpoints. Bundle required assets before the connection starts. |
| Per-device signaling broker | Authenticate the host, route requests to its active socket, enforce one pending request and one active Internet session, expire temporary state and bound message sizes. |
| Persistent registry | Map unique ID to host public key, key version, registration date and revoked status. Avoid session history and viewer profiles. |
| STUN | Let peers discover public addresses for ICE connectivity checks. Use configurable, permitted endpoints. Test IPv4, IPv6 and STUN failure. |
| Native host | Own approval, screen capture, permission checks, input injection, transport, local revocation and cleanup. |
| Browser viewer | Render the stream, capture input, show permissions, store local Recents and close the peer on termination. |

A candidate deployment uses Cloudflare Workers with static assets, a Durable Object per active host and D1 for the registry. Keep local development possible with a standalone signaling process and SQLite or equivalent test storage. Do not create an object or durable record for every guessed ID. Verify current service limits, STUN terms and expected costs before deployment. Use the `cf` CLI for Cloudflare work unless the project contains a Wrangler configuration.

## 5. Source map and design changes

Paths refer to the pinned fork before renaming. Within the macOS rows, abbreviated Swift paths are relative to `macos/Sources/TailRemote/`. Preserve reusable code where practical.

| Existing files | EasyRemote change |
| --- | --- |
| `macos/Sources/TailRemote/UI/HubViewModel.swift`, `UI/HubShareCards.swift`, `UI/MainWindowController.swift` | Add Internet tab, independent sharing state, request window and active-session controls. Migrate saved tab choices safely. |
| `macos/Sources/TailRemote/HostController.swift`, `Server.swift`, `DirectNetwork.swift` | Extract reusable host operations behind a permission-checked session interface. Keep private HTTP routes and credentials isolated. Never expose the existing LAN server publicly. |
| `macos/Sources/TailRemote/Media/MediaTransportBackend.swift`, `Media/TailRTCBackend*.swift`, `macos/Package.swift` | Add an Internet transport behind the existing session boundary. Extend it for asynchronous ICE candidates and direct control messages. Preserve TailRTC for Tailscale and LAN. |
| `macos/Sources/TailRemote/Platform/PlatformPermissions.swift`, `Platform/PlatformInput.swift`, `Platform/ViewerShortcuts.swift` | Check OS permissions and session grants separately. Enforce input restrictions at the host. Keep privileged input unavailable to Internet sessions. |
| `web/index.html`, `web/app.js`, `web/api.js`, `web/session.js` | Separate private HTTP startup from Internet startup. Remove the Internet path's dependency on the initial `/api/status` fetch and private `/api/offer` endpoint. Disable automatic reconnection for ended Internet sessions. |
| `web/input*.js`, `web/magnifier.js`, `web/panels.js`, `web/display-*.js`, `web/transfer*.js` | Reuse viewer behavior. Route approved Internet operations through typed data-channel messages. Hide unsupported actions and reject them at the host. |
| `tailrtc/src/sdp_answer.c`, `tailrtc/src/ice_stun.c` | Review candidate gathering and connectivity checks before considering a shared native ICE implementation. |
| `windows/host/HostSessionRoutes.cpp`, `windows/host/rtc/Session.cpp`, `linux/src/host/tr_host_sessions.c` | Future integration points. Use the shared protocol and conformance tests when those ports start. |

Suggested new directories are `signaling/` for the broker, `site/` for the public entry page, `shared/protocol/` for versioned schemas and fixtures, and `tests/internet/` for end-to-end tests. Share one viewer implementation between Internet and private modes. Keep platform-specific windowing, permissions, key storage, capture and input behind native adapters.

### First engineering risk to resolve

The existing browser creates a peer with an empty ICE server list. The native SDP answer currently advertises host candidates. Adding a STUN URL to JavaScript alone does not establish that the native side can traverse NAT.

Prototype a full ICE-capable WebRTC backend for Internet mode on macOS. The pinned Swift package references WebRTC for testing and support targets. Verify production linking, framework packaging, licensing, signing, hardware encoding and binary size before adopting it. Start with H.264 video and a reliable data channel. Keep HEVC optional. Compare against extending TailRTC using connection success, latency, CPU, maintenance and future Windows/Linux portability. Document the decision before expanding the implementation.

Use direct ICE candidates only. Configure no TURN URLs. Reject relay candidates on both sides and confirm the selected candidate pair using WebRTC statistics. If direct connectivity fails, fail closed. Restrictive NAT, carrier networks and blocked UDP can prevent P2P. See [ICE](https://www.rfc-editor.org/rfc/rfc8445.html) and [WebRTC connectivity](https://developer.mozilla.org/en-US/docs/Web/API/WebRTC_API/Protocols).

## 6. Device identity, signaling and consent

### Registration and discovery

- On first enabling Internet sharing, generate a signing key pair with a platform cryptography library. Keep the private key in macOS Keychain. Use OS-protected equivalents for later ports. Never upload private keys or derive IDs from hardware serial numbers.
- Have the registry issue a random nine-digit ID as a string, preserving leading zeros. Enforce uniqueness atomically and retry collisions. Use a server challenge and proof of key ownership for registration and subsequent connections. Bind signatures to the action, service, device and fresh challenge. Expire and consume each challenge.
- A reset requires local confirmation. End active access, revoke the old ID and key, then enroll a new pair. Never silently replace the key for an existing ID. If the key is lost, issue a new ID. Warn on a fingerprint mismatch in Recents and require explicit review.
- Limit registration, lookup, requests and failed handshakes. Start with one visible pending request per host, a 45-second expiry, a cooldown after rejection and a per-source request budget. Provide **Mute requests**. Tune limits against real usage, including shared IPs. Return a generic unavailable response for unknown, offline, muted or busy devices. Avoid publishing a searchable device directory.

### Versioned protocol

Specify message schemas and shared test vectors before writing platform-specific handlers. Use HTTPS for static content and registration, and authenticated host WSS plus an anonymous, rate-limited viewer WSS for signaling. A suggested envelope contains `version`, `type`, `requestId` and a typed payload. The broker assigns opaque, unpredictable request IDs and checks the sending socket's role, target, message sequence, size and expiry.

| Stage | Messages | Required behavior |
| --- | --- | --- |
| Available | `host.challenge`, `host.prove`, `host.ready` | Prove possession of the registered key. Show online only after successful registration. |
| Pending | `access.request`, `access.pending`, `access.cancel` | Bind the request to the initiating browser connection and its fresh WebRTC identity. No remote screen, input, clipboard, files, display list or network candidates before approval. |
| Decision | `access.accept`, `access.reject`, `access.expired` | Only a local host action can accept. Bind the grant to this host, request, viewer identity, permission set and short negotiation deadline. Reject late or duplicate decisions. |
| Negotiating | `rtc.offer`, `rtc.answer`, `rtc.candidate`, `rtc.complete` | Exchange only setup data for this approved pair. Verify the offer and answer match the approved fingerprints. Consume the grant once. Abort after a proposed 20 seconds. |
| Connected | `session.ready`, `session.ping`, `session.end` over WebRTC | Verify the selected direct connection and peer identity before sending any content. Drop temporary signaling data. Retain the host's availability socket separately. |
| Ended | Local teardown on both peers | Invalidate the session and all pending operations. A reconnect starts at Pending with new IDs, keys and a new decision. |

Use established WebRTC DTLS/SRTP and authenticated data channels. Bind the viewer's fresh DTLS certificate fingerprint to its request before approval, for example by preparing an offer locally and withholding SDP until approval. Check actual library support in milestone 1. Bind the host's answer to the registered identity with a signed handshake using a reviewed format. Protect the direct session against an offer from a different viewer or a replayed acceptance. Document the trust placed in the website and broker on first contact. A self-reported name, public ID or first-seen key does not prove a person's identity. See [WebRTC security architecture](https://www.rfc-editor.org/rfc/rfc8827.html).

### Authorization and disconnect rules

The native host owns the session state. The normal sequence is `Available → Pending → Negotiating → Connected → Ended`. Reject, cancel, failure and timeout terminate the current attempt. Once cleanup completes the host may become available again. An ended session can never return to Connected. Enforce it even if the browser UI or broker is bypassed. Use an allowlist of typed commands per permission. Never forward arbitrary HTTP requests or expose update installation, shell commands, wake, remote unlock or permission changes over Internet mode. Validate origins, cap queues, reject unknown messages and avoid logging SDP, ICE details, credentials, clipboard contents or files. Follow [OWASP WebSocket security guidance](https://cheatsheetseries.owasp.org/cheatsheets/WebSocket_Security_Cheat_Sheet.html).

- **Immediate end** — Either person ends the session, sharing is disabled, the host locks or sleeps, the browser exits, the control channel closes, the peer fails or the app quits. A browser exit message is best effort. Detect abrupt loss through the direct channel and heartbeat expiry, without depending on broker availability.
- **Lost connectivity** — Immediately suspend capture and input when the peer reports a disconnection. For the first release, terminate on a reported WebRTC disconnect or lost heartbeat deadline. A proposed heartbeat every two seconds with a six-second deadline bounds silent failure. Treat isolated packet loss on a still-live peer as normal. Never reconnect automatically or use an ICE restart to revive an ended session.
- **Cleanup** — Release held keys and buttons, stop capture and audio, close channels, cancel file operations, discard credentials and reject delayed callbacks belonging to the old session. Make teardown idempotent. Reconnecting the host's availability socket must never restart a desktop session.
- **Direct channels** — Use reliable ordered messages for session control, key/button transitions and permission-bound actions. Keep pointer movement low latency and tolerant of loss. Use dedicated reliable, size-limited, backpressured channels for optional transfers. A large file must not delay input or termination. See [WebRTC data channels](https://www.rfc-editor.org/rfc/rfc8831.html).

## 7. Implementation milestones

| Order | Work | Exit criterion |
| --- | --- | --- |
| 0. Isolate EasyRemote | Import the baseline. Establish independent app identity, local development setup, Mac-only CI and a runnable private-mode build. | EasyRemote and TailRemote coexist with separate settings, helpers and update paths. Existing Tailscale and LAN sessions still work. |
| 1. Prove direct transport | Build a disposable local broker and a test viewer. Use explicit host consent, a generated test pattern and an echo channel before attaching real capture or input. Test a temporary HTTPS/WSS environment across two networks. | Phone on cellular and Mac on Wi-Fi exchange video and a message directly. Record the selected ICE pair and demonstrate a clean failure when direct traffic is blocked. If this fails, resolve transport feasibility before building the full UI. |
| 2. Establish identity and consent | Add enrollment, online presence, ID reset, abuse limits, local approval UI, session state machine and protocol tests. | A second tab, replay, expired grant, canceled request and unapproved viewer all fail. IDs survive a restart. |
| 3. Ship a usable Mac-to-browser preview | Implement the three tabs, website, Recents, actual screen sharing, optional input control, mobile gestures and local termination. | Complete the first-deliverable scenario at the top of this file twice. Each session requires its own approval. |
| 4. Restore viewer features | Add display selection, quality controls and optional audio. Add separately approved clipboard and file transfer over direct channels. Exercise large transfers, cancellation and denied permissions. | Every enabled Internet feature works without a content proxy. Any feature that lacks host enforcement remains unavailable. |
| 5. Harden and release macOS | Review security, test network failures, measure costs, document setup and recovery, package and verify the Mac app. | Pass the release checklist below. Publish only EasyRemote artifacts with matching source and checksums. |
| Later. Windows and Linux | Implement the same host contract and platform-specific approval, capture, input, key storage and packaging. Start with Windows, then Omarchy unless priorities change. | Each port independently passes the same consent, direct-connectivity and regression suite before release. |

## 8. Verification and release checklist

Run baseline tests before refactoring. Update paths when renaming targets. Use a Mac with full Xcode for XCTest, CMake, Node, Python and Chromium. Follow the baseline setup in `docs/DEVELOPMENT.md`. Record reproducible setup in the new repository.

```sh
node --test tests/*.test.mjs
python3 scripts/minify-web.py --check
python3 tests/web_smoke.py
./tailrtc/scripts/build_mbedtls_min.sh
TAILREMOTE_SKIP_WEBRTC=1 swift test --package-path macos --disable-automatic-resolution --filter HostHTTPServerTests
python3 tests/macos/test_release_contract.py
```

The skip flag applies only to this inherited HTTP test suite. Build and test the Internet transport with its actual WebRTC dependencies enabled. Port the existing `tests/ViewerShortcutTests.swift` checks and `tests/macos/ui_smoke_fuzz.py` harness to the renamed application. Add broker tests with a fake clock and two independent browser clients. Include tests for each of the following before declaring Internet mode ready.

- [ ] **Consent** — Link previews cause no prompt. Rejection, timeout, mute, denial of OS permissions and waiting-room cancellation reveal no desktop. A view-only client cannot inject input by sending crafted messages. Two competing requests cannot share one grant.
- [ ] **Return visits** — Reboot the Mac and change networks. The ID survives. Reopen from Recents, reload the tab, duplicate it and replay a previous grant. None restores access without fresh approval.
- [ ] **Termination** — Test local stop, remote stop, sleep, lock, network loss and a crashed browser. Confirm capture stops, keys release and previous peers cannot resume. Confirm closing the broker alone leaves an established direct session usable.
- [ ] **Real networks** — Exercise home Wi-Fi to cellular, two independent providers, IPv6 when available, a restrictive network and a deliberately blocked route. Record success rates, setup time, chosen candidate types and failure reasons without storing raw peer addresses. Never present a failed direct connection as a working session.
- [ ] **Traffic proof** — Inspect both endpoints' WebRTC statistics and broker request/byte counters. Stream video and transfer a known file, then compare with an idle session. Broker traffic must stay limited to setup and availability messages. Confirm that no content reaches HTTP, WSS or a relay.
- [ ] **Private-mode regression** — With the broker unavailable, test Tailscale and LAN, display switching, clipboard permissions, mobile magnifier and shortcut forwarding. Confirm Internet settings do not weaken either private mode.
- [ ] **Release integrity** — Verify an Apple Silicon build on a clean Mac. Test fresh install, side-by-side operation, upgrade and uninstall. Confirm the correct bundle ID, entitlements, embedded assets, signing, update destination and source link.

### Independent product and distribution

Give EasyRemote its own icon, bundle and helper identifiers, Keychain namespace, preferences, application support paths, login items, protocol handlers, ports or collision handling, installer names and release channel. Audit hard-coded TailRemote references, especially `macos/Packaging/`, `macos/Sources/TailRemote/Updater.swift`, `web/i18n.js`, install scripts and workflows. Disable inherited updater behavior until an EasyRemote update source is ready. Preserve attribution and third-party notices.

Run web, protocol and macOS checks on pull requests. Build Mac preview artifacts on merges to EasyRemote main. Use independent EasyRemote version tags for public releases, with checksums, corresponding source, Developer ID signing and notarization. Clearly label any ad hoc builds for testing. Keep Windows and Linux packaging disabled for now. Review upstream changes through separate PRs, without mirroring TailRemote version numbers, auto-merging or publishing to its destinations.

The baseline is licensed under [GNU AGPL v3](https://choosealicense.com/licenses/agpl-3.0/). Retain `LICENSE`, `THIRD_PARTY_LICENSES.md`, applicable notices and modification records. Offer users interacting remotely with the modified program a prominent, free link to the corresponding source of the exact deployed version. Include build instructions and review the licensing of new dependencies and service boundaries before distribution.

## 9. Handoff after the transport prototype

Provide a runnable Mac build, local broker and browser startup commands, a diagram of the actual network paths, evidence from the cross-network test, known failures, and the recommended transport decision. Report untested scenarios explicitly. If direct connectivity is inadequate, document which networks failed and revisit the product trade-off with the owner. Do not add a relay to make the test pass.
