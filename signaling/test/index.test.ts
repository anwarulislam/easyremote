import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";
import { next, binding } from "../src/protocol";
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
