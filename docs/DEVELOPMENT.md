# Developing EasyRemote

Use Apple Silicon, macOS 13+, current Xcode with XCTest, Node 24.22 or later in the 24.x line, Python 3.10+, CMake 3.26–3.31 and Chrome. Run from the repository root. Without full Xcode you can still build the app and run the browser, signaling and UI tests. On a Mac without CMake, a virtual environment works.

```sh
python3 -m venv .build/tools
.build/tools/bin/pip install 'cmake>=3.26,<4'
npm ci --prefix signaling
export PATH="$PWD/.build/tools/bin:$PWD/signaling/node_modules/.bin:$PATH"
./tailrtc/scripts/build_mbedtls_min.sh
swift build --package-path macos
./macos/build.sh --debug
python3 tests/macos/ui_smoke_fuzz.py --app macos/.build/EasyRemote.app --timeout 45
./macos/build.sh --release
open macos/.build/EasyRemote.app
```

**Internet is off initially.** The packaged app connects to remote.anwar.bd only after you enable Internet sharing. Keychain service and app ID are `bd.anwar.easyremote.internet.v1` and `bd.anwar.easyremote`. The private loopback server uses 17681, Tailscale Serve uses 7543, and LAN defaults to 7544. The app uses its own preferences and a separate privileged helper for the inherited private feature. Automatic updates are disabled. If you need to run a previous app version, build its source revision and replace only EasyRemote.

## Local broker and test viewer

```sh
npm run dev --prefix signaling -- --host 127.0.0.1 --port 5173
```

In a second terminal, use the same debug build. The generated moving pattern and echo mode are debug-only. They use a temporary key held in memory and never attach screen capture or input. Type the reference shown in the terminal to approve. Ctrl+C stops the host.

```sh
"$(swift build --package-path macos --show-bin-path)/EasyRemote" --test-pattern http://127.0.0.1:5173
```

Open http://127.0.0.1:5173/ in Chrome. For a phone on cellular use `https://remote.anwar.bd` for both the debug host argument and the phone URL. The automated test starts its own isolated pattern host and types the reference into that process only. It checks two independent clients, consent, return visits and direct video. The blocked test simulates an empty candidate list. The outage test intentionally closes the signaling connection.

```sh
node --test tests/*.test.mjs tests/internet/*.test.mjs
python3 scripts/minify-web.py --check
python3 tests/web_smoke.py
python3 tests/macos/test_release_contract.py
swiftc macos/Sources/TailRemote/Platform/ViewerShortcuts.swift tests/ViewerShortcutTests.swift -o .build/shortcut-tests
.build/shortcut-tests
cmake -S tailrtc -B .build/transport -DTAILRTC_ENABLE_SANITIZERS=ON
cmake --build .build/transport -j 3
ctest --test-dir .build/transport --output-on-failure
swift test --package-path macos --filter HostHTTPServerTests
npm run typecheck --prefix signaling
npm test --prefix signaling
npm run build --prefix signaling
EASYREMOTE_TEST_NAT=1 EASYREMOTE_TEST_OUTAGE=1 node tests/internet/direct.mjs
EASYREMOTE_EXPECT_LOCAL=1 node tests/internet/direct.mjs
EASYREMOTE_TEST_LARGE=1 EASYREMOTE_TEST_LEVEL31=1 EASYREMOTE_EXPECT_LOCAL=1 node tests/internet/direct.mjs
EASYREMOTE_TEST_LARGE=1 EASYREMOTE_TEST_NAT=1 EASYREMOTE_TEST_STATIC=1 node tests/internet/direct.mjs
EASYREMOTE_TEST_BLOCKED=1 node tests/internet/direct.mjs
node tests/internet/webkit.mjs
signaling/node_modules/.bin/playwright-core install firefox
EASYREMOTE_BROWSER=firefox node tests/internet/direct.mjs
EASYREMOTE_BROWSER=firefox EASYREMOTE_TEST_NAT=1 node tests/internet/direct.mjs
```

The large-display test uses 1920 × 1200 NV12 frames. LEVEL31 disables the browser capability probe to exercise the default decoder limit in Chrome. STATIC keeps the picture still while the UDP translators discard its first video timestamp. The browser must receive a fresh picture without relying on desktop activity.

The WebKit test launches an ephemeral macOS WKWebView with a hidden 390 × 706 viewport. This exercises WebKit's timer throttling without needing Safari remote automation. The Firefox test uses an isolated profile. Both request two fresh approvals and check generated video and a direct message. To test the deployed site and WSS broker, append `https://remote.anwar.bd` to either Node test command. These tests still need separate devices and networks to assess NAT traversal.

TailRTC is built from this tree for every mode. No external Swift package or reference receiver is needed. The browser tests replace the old Google-dependent receiver benchmark. The NAT test runs two UDP port translators on the test Mac, restricts forwarding to the registered local test sockets and discards host candidates in the test browser. It requires a live IPv4 interface. `EASYREMOTE_TEST_MAPPED=1` instead uses real Cloudflare STUN mappings and requires a router that supports NAT loopback. Both tests exchange generated video and channel fixtures with no screen capture or OS input. Allow time between groups of runs for the registration limit of four hosts per minute.

To test the optimized server-only DTLS build with the generated-pattern harness enabled, use the following commands. The distribution build excludes the harness.

```sh
TAILRTC_DTLS_SERVER_ONLY=1 swift build --package-path macos --scratch-path .build/integration -c release --product EasyRemote -Xswiftc -DDEBUG -Xswiftc -DEASYREMOTE_RELEASE_APP -Xswiftc -Osize
EASYREMOTE_TEST_BIN="$PWD/.build/integration/release/EasyRemote" EASYREMOTE_TEST_NAT=1 node tests/internet/direct.mjs
```

## Versioned releases

Run `python3 scripts/set-version.py v1.0.3` with the new version, update the changelog and documentation, and squash-merge the reviewed PR into EasyRemote main before tagging the resulting commit. Push only the intended tag with `git push origin refs/tags/v1.0.3` after creating it locally. Numeric X.Y.Z tags with or without a leading v start the release workflow. It checks the tag's ancestry, stamps version metadata, tests the sources, rejects Mac packages of 1,000,000 bytes or more, verifies the archives and creates a public GitHub release. The website links to the latest release. The Worker deploy remains a separate operation from a published commit.

The workflow uses `macos/package-adhoc.sh` only when no Apple credentials are configured. Release notes identify these builds as ad hoc signed and unnotarized. When any signing credential is present, the full signed path is required. Configure MACOS_CERT_P12, MACOS_CERT_PASSWORD, APPLE_ID, APPLE_TEAM_ID and APPLE_APP_PASSWORD to use `macos/release.sh`. Failed signing, notarization or validation stops publication. Windows and Linux version defaults follow the same script. Their packaging remains disabled.

## Deployment

The signaling project uses `cf`, Workers Static Assets, two rate limits and a SQLite-backed class exported as Directory. Run only from a clean, published commit so generated Source links match the bundle. The build copies an explicit list of assets and bundles the shared viewer modules. The Worker does not expose the Mac's private HTTP API.

```sh
cd signaling
cf auth whoami
npm run assets
cf deploy --dry-run
npm run deploy
curl --fail https://remote.anwar.bd/v1/version
```

Local cf dev uses simulated bindings and local SQLite. A hundred fixed ID-prefix shards bound object count and co-locate registrations, socket attachments and short-lived coordination. D1 is unnecessary at preview scale. Each shard synchronously inserts unique IDs. Its alarm expires pending requests. Host and viewer also enforce their own deadlines. Inspect [Worker limits](https://developers.cloudflare.com/workers/platform/pricing/), [Durable Object limits and billing](https://developers.cloudflare.com/durable-objects/platform/pricing/) and [STUN terms](https://developers.cloudflare.com/realtime/turn/faq/) before increasing traffic. The starting budgets are 4 enrollments and 20 other joins per source per minute per Cloudflare location. Shared IPs may hit these. Free allowances are shared with other applications on the account. No paid upgrade is required by this setup.

## Upstream

Origin is anwarulislam/easyremote. The mirror workflow fetches only LewisOrton/tailremote main and fast-forwards tailremote-main. A history rewrite or GitHub permission failure stops the sync. Review upstream code before merging it. There is no automatic merge. If GitHub disallows a workflow-file update through its built-in token, review that change and fast-forward the mirror from an authorized checkout.

```sh
git fetch --no-tags upstream main
git log --oneline "$(cat docs/upstream/revision)"..upstream/main
git push origin refs/remotes/upstream/main:refs/heads/tailremote-main
```

Squash merges leave upstream ancestry out of main. The [recorded revision](upstream/revision) is the base for the next update. On a feature branch from current main, apply only the range since that commit with `git diff --binary "$(cat docs/upstream/revision)" upstream/main | git apply --3way --index`. Resolve differences against EasyRemote's identity, workflows and Internet transport. Refresh the reference documents, record the reviewed upstream SHA, test and open a PR.

The reference fork is tailremote-fork. Both source remotes have disabled push URLs in the development checkout. Documents under upstream and translated READMEs under i18n describe legacy TailRemote. For future ports see plan.md.
