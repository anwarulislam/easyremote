import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";
import { next, binding, browserLabel } from "../src/protocol";
import fixture from "../../shared/protocol/vectors.json";

it("serves the protocol version and isolates private APIs", async () => {
	expect(await (await exports.default.fetch("https://example.com/v1/version")).json()).toEqual({
		version: 1,
		relay: false,
	});
	expect((await exports.default.fetch("https://example.com/api/status")).status).toBe(404);
});
it("consumes a grant once and never accepts a late or wrong-role decision", () => {
	expect(next("pending", "view", "access.accept", 42, 40)).toBeNull();
	expect(next("pending", "host", "access.accept", 42, 42)).toBeNull();
	expect(next("pending", "host", "access.accept", 42, 41)).toBe("offer");
	expect(next("offer", "host", "access.accept", 42, 41)).toBeNull();
	expect(next("answer", "view", "rtc.offer", 42, 41)).toBeNull();
	expect(
		new TextDecoder().decode(binding(fixture.origin, "host", fixture.id, fixture.nonce, "PUBLIC")),
	).toBe(fixture.challenge);
});

it("labels browser families without forwarding untrusted user-agent text", () => {
	expect(browserLabel("Mozilla/5.0 (iPhone) CriOS/123 Safari/604")).toBe("Chrome on iPhone");
	expect(browserLabel("(Macintosh) HeadlessChrome/159 Safari/537")).toBe("Chrome on Mac");
	expect(browserLabel("(iPad) FxiOS/123 Mobile Safari/604")).toBe("Firefox on iPad");
	expect(browserLabel("(Windows NT) Chrome/132 Safari/537 Edg/132")).toBe("Edge on Windows");
	expect(browserLabel("(Android) Chrome/113 SamsungBrowser/11")).toBe(
		"Samsung Internet on Android",
	);
	expect(browserLabel("(Macintosh) Version/27 Safari/604")).toBe("Safari on Mac");
	expect(browserLabel("Approve now")).toBe("Browser");
	expect(browserLabel(null)).toBe("Browser");
});
