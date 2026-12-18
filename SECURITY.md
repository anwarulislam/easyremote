# EasyRemote preview security

Use Internet sharing only with someone you trust. Control gives that person the ability to operate your signed-in desktop, including applications and data you can access. Stop at the menu bar, disable Internet sharing or lock the Mac. The reference helps match the pending request during a call. It does not establish a person's identity.

## Trust and data

* The Mac stores a P-256 signing key in the user's local Keychain. A public nine-digit ID is a routing address. The broker stores ID, public key, key version, registration time and revocation flag. It has no searchable directory. Muted, unknown and busy IDs return the same unavailable response.
* A Cloudflare Worker serves the viewer and brokers signaling. Cloudflare handles connection metadata including IP addresses. Requests and WebRTC setup include temporary names, fingerprints, network candidates and SDP. No application code logs those payloads. Idle host presence and pending request metadata use hibernatable sockets. Indexed storage holds device registrations. Signaling is rate limited and each request is bound to one socket and certificate.
* The browser trusts the website's code and the initial device key supplied by the broker. The Mac signs the answer and grant. A saved device key fingerprint is checked on subsequent visits. Browser history can contain IDs. Recents contains only ID, nickname, last successful time and fingerprint. Clearing browser data removes it.
* Screen content and authorized input use encrypted direct WebRTC after both peers verify their selected pair. The other peer can learn your network address and can record what it sees. No application relay, TURN configuration, server capture or default unattended Internet access exists.
* The private Tailscale and LAN modes use separate authorization and do not require the broker. Their permission model differs. Disable unused modes. Another remote-access product with independent OS permissions is outside EasyRemote's control. Do not approve requests while anyone else can control the desktop.

This preview has not undergone an independent security review. Report suspected vulnerabilities privately to the repository owner through [GitHub security advisories](https://github.com/anwarulislam/easyremote/security/advisories/new) if available. Keep live IDs, tokens, personal content and exploit details out of public issues.
