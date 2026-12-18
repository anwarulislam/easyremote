import { DurableObject } from "cloudflare:workers";
import {
	binding,
	browserLabel,
	checkSDP,
	encoder,
	fingerprintPattern,
	next,
	randomDigits,
	verify,
	type Stage,
} from "./protocol";

type Client = {
	role: "enroll" | "host" | "revoke" | "view" | "online" | "closed";
	id: string;
	expires: number;
	origin: string;
	nonce?: string;
	cooldown?: number;
	muted?: boolean;
	active?: string;
	stage?: Stage;
	requestId?: string;
	fingerprint?: string;
	browser?: string;
	control?: boolean;
};
type Device = { key: string; revoked: number };
const state = (ws: WebSocket): Client => ws.deserializeAttachment();
function send(ws: WebSocket, type: string, payload: Record<string, unknown> = {}) {
	if (ws.readyState === 1) ws.send(JSON.stringify({ version: 1, type, ...payload }));
}
function close(ws: WebSocket, type: string, requestId?: string) {
	send(ws, type, { requestId });
	ws.serializeAttachment({ role: "closed", expires: 0 });
	if (ws.readyState === 1) ws.close(1000, type);
}
function denied(type = "unavailable") {
	const [client, socket] = Object.values(new WebSocketPair());
	socket.accept();
	send(socket, type);
	socket.close(1000, type);
	return new Response(null, { status: 101, webSocket: client });
}
export default {
	async fetch(req, env, ctx) {
		const url = new URL(req.url);
		if (url.pathname === "/v1/version") return Response.json({ version: 1, relay: false });
		if (
			req.method !== "GET" ||
			req.headers.get("upgrade")?.toLowerCase() !== "websocket" ||
			!/^\/v1\/(enroll|view|host|revoke)$/.test(url.pathname)
		)
			return new Response("Not found", { status: 404 });
		const origin = req.headers.get("Origin");
		if ((origin || url.pathname === "/v1/view") && origin !== url.origin)
			return new Response("Forbidden", { status: 403 });
		const enroll = url.pathname === "/v1/enroll";
		const key = req.headers.get("cf-connecting-ip") ?? "local";
		if (!(await (enroll ? env.REGISTER : env.JOIN).limit({ key })).success)
			return denied("limited");
		const id = enroll ? randomDigits(9) : (url.searchParams.get("id") ?? "");
		if (!/^\d{9}$/.test(id)) return denied();
		url.searchParams.set("id", id);
		// Fixed registry shards bound storage even when IDs are guessed.
		return ctx.exports.Directory.getByName(id.slice(0, 2)).fetch(new Request(url, req));
	},
} satisfies ExportedHandler<Env>;

export class Directory extends DurableObject<Env> {
	constructor(ctx: DurableObjectState, env: Env) {
		super(ctx, env);
		// A hibernated shard keeps its scheduled alarm but loses the in-memory timestamp.
		// Preserve the earliest deadline when another device in this shard wakes it.
		void ctx.blockConcurrencyWhile(async () => {
			this.alarmAt = (await ctx.storage.getAlarm()) ?? 0;
		});
		ctx.storage.sql.exec(
			"CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY,key TEXT UNIQUE NOT NULL,version INTEGER DEFAULT 1,created INTEGER NOT NULL,revoked INTEGER DEFAULT 0)",
		);
	}
	private lookup(id: string) {
		return this.ctx.storage.sql
			.exec<Device>("SELECT key,revoked FROM devices WHERE id=?", id)
			.toArray()[0];
	}
	private find(id: string, role: Client["role"]) {
		return this.ctx.getWebSockets(id).find((w) => w.readyState === 1 && state(w).role === role);
	}
	private save(ws: WebSocket, c: Client) {
		ws.serializeAttachment(c);
		if (c.expires && (!this.alarmAt || c.expires < this.alarmAt)) {
			this.alarmAt = c.expires;
			this.ctx.waitUntil(this.ctx.storage.setAlarm(c.expires));
		}
	}
	private alarmAt = 0;
	async alarm() {
		this.alarmAt = 0;
		for (const w of this.ctx.getWebSockets()) {
			const c = state(w);
			if (!c.expires) continue;
			if (c.expires <= Date.now()) this.finish(w, "access.expired");
			else this.save(w, c);
		}
	}
	override fetch(req: Request) {
		const url = new URL(req.url),
			role = url.pathname.slice(4) as Client["role"];
		let id = url.searchParams.get("id")!;
		if (role === "enroll") {
			for (let i = 0; i < 10 && this.lookup(id); i++) id = id.slice(0, 2) + randomDigits(7);
			if (this.lookup(id)) return denied();
		} else if (role === "view") {
			const host = this.find(id, "online");
			if (
				!host ||
				this.ctx.getWebSockets(id).length >= 6 ||
				state(host).active ||
				state(host).muted ||
				(state(host).cooldown ?? 0) > Date.now()
			)
				return denied();
		} else if (this.ctx.getWebSockets(id).length >= 8) return denied();
		const [client, ws] = Object.values(new WebSocketPair());
		this.ctx.acceptWebSocket(ws, [id]);
		const c: Client = { id, role, origin: url.origin, expires: Date.now() + 10000 };
		if (role === "view") {
			c.stage = "request";
			c.browser = browserLabel(req.headers.get("User-Agent"));
		} else {
			c.nonce = crypto.randomUUID();
			send(ws, "host.challenge", { id, action: role, nonce: c.nonce });
		}
		this.save(ws, c);
		return new Response(null, { status: 101, webSocket: client });
	}
	private finish(ws: WebSocket, type: string) {
		const c = state(ws);
		if (c.role === "closed") return;
		if (c.role === "online" || (c.role === "view" && c.requestId)) {
			const h = this.find(c.id, "online");
			const request = c.role === "online" ? c.active : c.requestId;
			if (c.role === "online" && request) {
				const v = this.viewer(c.id, request);
				if (v) close(v, type, request);
			} else if (h && state(h).active === request) {
				const host = state(h);
				delete host.active;
				if (type === "access.reject") host.cooldown = Date.now() + 10000;
				this.save(h, host);
				send(h, type, { requestId: request });
			}
		}
		close(ws, type, c.requestId);
	}
	private viewer(id: string, request: string) {
		return this.ctx
			.getWebSockets(id)
			.find((w) => state(w).role === "view" && state(w).requestId === request);
	}
	override webSocketClose(ws: WebSocket) {
		this.finish(ws, "access.cancel");
	}
	override webSocketError(ws: WebSocket) {
		this.finish(ws, "access.cancel");
	}
	override async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer) {
		try {
			if (typeof raw !== "string" || raw.length > 49152 || encoder.encode(raw).length > 49152)
				throw Error();
			const m = JSON.parse(raw) as Record<string, unknown>;
			const c = state(ws),
				{ role, id } = c;
			if (m.version !== 1 || typeof m.type !== "string" || role === "closed") throw Error();
			if (c.expires && c.expires <= Date.now()) return this.finish(ws, "access.expired");
			if (role !== "online" && role !== "view") {
				const { key, signature } = m;
				if (
					m.type !== "host.prove" ||
					!c.nonce ||
					typeof key !== "string" ||
					typeof signature !== "string"
				)
					throw Error();
				const bytes = binding(c.origin, role, id, c.nonce, key);
				delete c.nonce;
				this.save(ws, c);
				if (
					!(await verify(key, signature, bytes)) ||
					ws.readyState !== 1 ||
					Date.now() >= c.expires
				)
					throw Error();
				const sql = this.ctx.storage.sql;
				if (role === "enroll")
					sql.exec("INSERT INTO devices(id,key,created) VALUES(?,?,?)", id, key, Date.now());
				const device = this.lookup(id);
				if (!device || device.key !== key || device.revoked) throw Error();
				const old = this.find(id, "online");
				if (role === "revoke") {
					sql.exec("UPDATE devices SET revoked=1 WHERE id=?", id);
					if (old) this.finish(old, "unavailable");
					return close(ws, "host.revoked");
				}
				if (old) this.finish(old, "unavailable");
				this.save(ws, { ...c, role: "online", expires: 0, muted: true });
				send(ws, "host.ready", { id });
				return;
			}
			const h = role === "online" ? ws : this.find(id, "online");
			if (!h) throw Error();
			const host = state(h);
			if (role === "online" && m.type === "host.mute" && typeof m.muted === "boolean") {
				host.muted = m.muted;
				this.save(h, host);
				return;
			}
			if (role === "view" && c.stage === "request") {
				if (
					host.active ||
					host.muted ||
					(host.cooldown ?? 0) > Date.now() ||
					!next(c.stage, role, m.type, c.expires)
				)
					throw Error();
				const { name, control, fingerprint } = m;
				if (
					typeof name !== "string" ||
					name.length > 40 ||
					/[\p{Cc}\p{Cf}]/u.test(name) ||
					typeof control !== "boolean" ||
					typeof fingerprint !== "string" ||
					!fingerprintPattern.test(fingerprint)
				)
					throw Error();
				const requestId = crypto.randomUUID(),
					reference = randomDigits(6);
				this.save(h, { ...host, active: requestId });
				this.save(ws, {
					...c,
					stage: "pending",
					requestId,
					control,
					fingerprint,
					expires: Date.now() + 45000,
				});
				// Older Mac builds use the name field. Never forward arbitrary text to an approval panel.
				send(h, "access.pending", {
					requestId,
					reference,
					browser: c.browser,
					name: c.browser,
					control,
					fingerprint,
				});
				send(ws, "access.pending", { requestId, reference, key: this.lookup(id).key });
				return;
			}
			const requestId = host.active;
			if (!requestId || requestId !== m.requestId) {
				if (role === "online") return;
				throw Error();
			}
			const viewer = this.viewer(id, requestId);
			if (role === "online" && m.type === "session.end") {
				if (viewer) this.finish(viewer, "access.cancel");
				else {
					delete host.active;
					this.save(h, host);
				}
				return;
			}
			if (!viewer || (role === "view" && ws !== viewer)) throw Error();
			const v = state(viewer);
			if (Date.now() >= v.expires) return this.finish(viewer, "access.expired");
			if (
				(role === "view" && m.type === "access.cancel") ||
				(role === "online" && m.type === "access.reject")
			)
				return this.finish(viewer, m.type);
			if (role === "online" && m.type === "rtc.complete" && v.stage === "ready") {
				close(viewer, "rtc.complete", requestId);
				return;
			}
			const stage = next(v.stage!, role === "online" ? "host" : role, m.type, v.expires);
			if (!stage) throw Error();
			if (stage === "offer" && typeof m.control === "boolean" && (!m.control || v.control)) {
				v.control = m.control;
				v.expires = Date.now() + 20000;
				send(viewer, m.type, { requestId, control: v.control });
			} else if (stage === "answer" && checkSDP(m.sdp, v.fingerprint)) {
				send(h, m.type, { requestId, sdp: m.sdp });
			} else if (
				stage === "ready" &&
				checkSDP(m.sdp) &&
				typeof m.signature === "string" &&
				m.signature.length === 88
			) {
				send(viewer, m.type, { requestId, sdp: m.sdp, signature: m.signature });
			} else throw Error();
			v.stage = stage;
			this.save(viewer, v);
		} catch {
			this.finish(ws, "unavailable");
		}
	}
}
