export const encoder = new TextEncoder();
export const fingerprintPattern = /^(?:[A-F0-9]{2}:){31}[A-F0-9]{2}$/;
export function binding(...parts: string[]) {
	return encoder.encode(["easyremote-v1", ...parts].join("\n"));
}
export function randomDigits(n: number) {
	const max = 10 ** n,
		ceiling = Math.floor(2 ** 32 / max) * max;
	let x;
	do {
		x = crypto.getRandomValues(new Uint32Array(1))[0];
	} while (x >= ceiling);
	return String(x % max).padStart(n, "0");
}
function decode(s: string) {
	return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}
export async function verify(key: string, signature: string, bytes: Uint8Array<ArrayBuffer>) {
	try {
		if (key.length !== 88 || signature.length !== 88) return false;
		const k = await crypto.subtle.importKey(
			"raw",
			decode(key),
			{ name: "ECDSA", namedCurve: "P-256" },
			false,
			["verify"],
		);
		return crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, k, decode(signature), bytes);
	} catch {
		return false;
	}
}
export function checkSDP(sdp: unknown, expected?: string): sdp is string {
	if (
		typeof sdp !== "string" ||
		sdp.length > 40000 ||
		!sdp.startsWith("v=0\r\n") ||
		!/^a=rtpmap:\d+ H264\/90000/im.test(sdp)
	)
		return false;
	const lines = sdp.split(/\r?\n/);
	const types = lines.filter((l) => l.startsWith("m=")).map((l) => l.split(" ")[0]);
	if (types.sort().join() != "m=application,m=video") return false;
	const prints = lines
		.filter((l) => /^a=fingerprint:/i.test(l))
		.map((l) => l.replace(/^a=fingerprint:sha-256 /i, "").toUpperCase());
	if (
		!prints.length ||
		!fingerprintPattern.test(prints[0]) ||
		!prints.every((p) => p === (expected ?? prints[0]))
	)
		return false;
	const candidates = lines.filter((l) => /^a=candidate:/i.test(l));
	return (
		candidates.length > 0 &&
		candidates.every((l) => / typ (host|srflx|prflx)( |$)/i.test(l) && !/\brelay\b/i.test(l))
	);
}
export type Stage = "request" | "pending" | "offer" | "answer" | "ready";
export function next(
	stage: Stage,
	role: string,
	type: string,
	deadline: number,
	now = Date.now(),
): Stage | null {
	if (now >= deadline) return null;
	switch ([stage, role, type].join("/")) {
		case "request/view/access.request":
			return "pending";
		case "pending/host/access.accept":
			return "offer";
		case "offer/view/rtc.offer":
			return "answer";
		case "answer/host/rtc.answer":
			return "ready";
		default:
			return null;
	}
}

// Keep a coarse, unverified browser label only. User agents can be spoofed.
export function browserLabel(header: string | null) {
	const ua = (header ?? "").slice(0, 1024);
	let browser = "Browser";
	if (/\b(?:Edg|EdgA|EdgiOS|Edge)\//i.test(ua)) browser = "Edge";
	else if (/\b(?:OPR|OPiOS)\//i.test(ua)) browser = "Opera";
	else if (/SamsungBrowser\//i.test(ua)) browser = "Samsung Internet";
	else if (/\b(?:FxiOS|Firefox)\//i.test(ua)) browser = "Firefox";
	else if (/\b(?:Chrome|HeadlessChrome|CriOS|Chromium)\//i.test(ua)) browser = "Chrome";
	else if (/\bSafari\//i.test(ua)) browser = "Safari";
	const device = /iPad/i.test(ua)
		? "iPad"
		: /iPhone/i.test(ua)
			? "iPhone"
			: /Android/i.test(ua)
				? "Android"
				: /Windows NT/i.test(ua)
					? "Windows"
					: /CrOS/i.test(ua)
						? "ChromeOS"
						: /Macintosh/i.test(ua)
							? "Mac"
							: /Linux/i.test(ua)
								? "Linux"
								: "";
	return device ? browser + " on " + device : browser;
}
