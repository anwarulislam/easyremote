import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";
import { binding, checkSDP, verify } from "../src/protocol";

const origin = "https://remote.anwar.bd";
const fingerprint = Array(32).fill("AB").join(":");
const access = { name: "Test", control: false, fingerprint };
const b64 = (bytes: ArrayBuffer) => btoa(String.fromCharCode(...new Uint8Array(bytes)));
type Message = Record<string, string>;
async function open(path: string) {
	const res = await exports.default.fetch(origin + "/v1/" + path, {
		headers: {
			Upgrade: "websocket",
			Origin: origin,
			"User-Agent": "Mozilla/5.0 (iPhone) CriOS/123 Safari/604",
		},
	});
	expect(res.status).toBe(101);
	const ws = res.webSocket!;
	const buffer: Message[] = [];
	const consumers: ((m: Message) => void)[] = [];
	ws.addEventListener("message", (e) => {
		const m = JSON.parse(String(e.data)) as Message;
		const resolve = consumers.shift();
		if (resolve) resolve(m);
		else buffer.push(m);
	});
	ws.accept();
	return {
		send: (type: string, fields: Record<string, unknown> = {}) =>
			ws.send(JSON.stringify({ type, version: 1, ...fields })),
		next: () =>
			new Promise<Message>((resolve) => {
				if (buffer.length) resolve(buffer.shift()!);
				else consumers.push(resolve);
			}),
		close: () => ws.close(),
	};
}
async function enroll(muted = false) {
	const host = await open("enroll");
	const m = await host.next();
	const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, [
		"sign",
		"verify",
	]);
	if (!("publicKey" in pair)) throw Error();
	const raw = await crypto.subtle.exportKey("raw", pair.publicKey);
	if (!(raw instanceof ArrayBuffer)) throw Error();
	const key = b64(raw);
	const sign = async (role: string, nonce: string) =>
		b64(
			await crypto.subtle.sign(
				{ name: "ECDSA", hash: "SHA-256" },
				pair.privateKey,
				binding(origin, role, m.id, nonce, key),
			),
		);
	const signature = await sign("enroll", m.nonce);
	host.send("host.prove", { key, signature });
	expect((await host.next()).type).toBe("host.ready");
	host.send("host.mute", { muted });
	return { host, id: m.id, key, sign, signature };
}
it("refuses a foreign Origin and arbitrary data routes", async () => {
	expect(
		(
			await exports.default.fetch(origin + "/v1/view?id=012345678", {
				headers: { Upgrade: "websocket", Origin: "https://other.example" },
			})
		).status,
	).toBe(403);
	expect((await exports.default.fetch(origin + "/api/offer", { method: "POST" })).status).toBe(404);
});
it("rejects replay, cancellation, stale grant, duplicate viewer and injection before approval", async () => {
	const { host, id, key, signature, sign } = await enroll();
	const path = "view?id=" + id;
	const replay = await open("host?id=" + id);
	const fresh = await replay.next();
	expect(await verify(key, signature, binding(origin, "host", id, fresh.nonce, key))).toBe(false);
	replay.send("host.prove", { key, signature });
	expect((await replay.next()).type).toBe("unavailable");
	const a = await open(path);
	a.send("access.request", access);
	const first = await a.next();
	expect(first.type).toBe("access.pending");
	expect(await host.next()).toMatchObject({
		reference: first.reference,
		browser: "Chrome on iPhone",
		name: "Chrome on iPhone",
		control: false,
	});
	expect((await (await open(path)).next()).type).toBe("unavailable");
	a.send("access.cancel", { requestId: first.requestId });
	expect((await host.next()).type).toBe("access.cancel");
	const b = await open(path);
	b.send("access.request", access);
	const second = await b.next();
	expect(second.requestId).not.toBe(first.requestId);
	expect((await host.next()).requestId).toBe(second.requestId);
	host.send("access.accept", { requestId: first.requestId, control: false });
	b.send("rtc.offer", { requestId: second.requestId, sdp: "test" });
	expect((await b.next()).type).toBe("unavailable");
	expect((await host.next()).type).toBe("unavailable");
	const revoke = await open("revoke?id=" + id);
	const challenge = await revoke.next();
	revoke.send("host.prove", { key, signature: await sign("revoke", challenge.nonce) });
	expect((await revoke.next()).type).toBe("host.revoked");
	expect((await host.next()).type).toBe("unavailable");
	expect((await (await open(path)).next()).type).toBe("unavailable");
});
it("hides muted devices, then permits fresh requests when unmuted", async () => {
	const { host, id } = await enroll(true);
	const path = "view?id=" + id;
	expect((await (await open(path)).next()).type).toBe("unavailable");
	host.send("host.mute", { muted: false });
	const viewer = await open(path);
	viewer.send("access.request", access);
	const pending = await viewer.next();
	expect(pending.type).toBe("access.pending");
	expect((await host.next()).requestId).toBe(pending.requestId);
	viewer.close();
	host.close();
});
it("rejects escalation from view only to control", async () => {
	const { host, id } = await enroll();
	const a = await open("view?id=" + id);
	a.send("access.request", access);
	const { requestId } = await a.next();
	expect((await host.next()).type).toBe("access.pending");
	host.send("access.accept", { requestId, control: true });
	expect((await a.next()).type).toBe("unavailable");
	expect((await host.next()).type).toBe("unavailable");
});
it("rejects a request and cools down after rejection", async () => {
	const { host, id } = await enroll();
	const a = await open("view?id=" + id);
	a.send("access.request", access);
	const { requestId } = await a.next();
	await host.next();
	host.send("access.reject", { requestId });
	expect((await a.next()).type).toBe("access.reject");
	expect((await (await open("view?id=" + id)).next()).type).toBe("unavailable");
	host.close();
});
it("checks all DTLS identities and rejects relay SDP", () => {
	const sdp = [
		"v=0",
		"m=video 1 RTP/SAVPF 96",
		"a=rtpmap:96 H264/90000",
		"m=application 9 UDP/DTLS/SCTP webrtc-datachannel",
		"a=fingerprint:sha-256 " + fingerprint,
		"a=candidate:1 1 UDP 1 192.0.2.1 4000 typ host",
		"",
	].join("\r\n");
	expect(checkSDP(sdp, fingerprint)).toBe(true);
	expect(checkSDP(sdp, fingerprint.replace("AB", "EF"))).toBe(false);
	expect(checkSDP(sdp.replace("typ host", "typ relay"))).toBe(false);
});
