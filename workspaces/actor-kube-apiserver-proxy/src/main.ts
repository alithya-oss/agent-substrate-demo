import { loadConfig, makeHandler } from "./proxy.ts";

const cfg = loadConfig();
Bun.serve({ port: cfg.port, hostname: "0.0.0.0", maxRequestBodySize: cfg.maxBody + 1, fetch: makeHandler(cfg) });
console.log(`${new Date().toISOString()} actor-kube-apiserver-proxy listening on ${cfg.port}, namespace ${cfg.namespace}`);
