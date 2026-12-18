import { bindings, defineConfig, exports } from "cf/config";
import * as entrypoint from "./src/index.ts" with { type: "cf-worker" };

export default defineConfig({
	worker: {
		name: "easyremote",
		compatibilityDate: "2026-12-18",
		entrypoint,
		domains: ["remote.anwar.bd"],
		workersDev: false,
		exports: { Directory: exports.durableObject({ storage: "sqlite" }) },
		assets: { runWorkerFirst: ["/v1/*"] },
		env: {
			JOIN: bindings.rateLimit({ namespace: "16011", simple: { limit: 20, period: 60 } }),
			REGISTER: bindings.rateLimit({ namespace: "16012", simple: { limit: 4, period: 60 } }),
		},
		observability: {
			enabled: true,
			headSamplingRate: 0.01,
			redactQueryString: true,
			logs: { enabled: true, invocationLogs: false },
			traces: { enabled: true },
		},
	},
});
