// The actor has no ServiceAccount token and the egress gateway cannot validate the API server
// certificate, so the actor sends plain HTTP here (through the egress gateway). This proxy keeps
// the token, allows only what the agent needs (allow.ts) and forwards over TLS.
import { readFileSync } from "node:fs";
import { allowed } from "./allow.ts";

export interface Config {
  port: number;
  namespace: string;
  saDir: string;
  /** http://host:port, tests only. Empty: the in-cluster API server. */
  upstream: string;
  maxBody: number;
}

export function loadConfig(): Config {
  return {
    port: Number(process.env.PORT ?? "8081"),
    namespace: process.env.WORKFLOW_NAMESPACE ?? "remediation",
    saDir: process.env.SA_DIR ?? "/var/run/secrets/kubernetes.io/serviceaccount",
    upstream: process.env.KUBE_UPSTREAM ?? "",
    maxBody: 1_000_000,
  };
}

const log = (level: "info" | "warn" | "error", msg: string): void => {
  const line = `${new Date().toISOString()} agent-kube-apiserver-proxy ${msg}`;
  if (level === "info") console.log(line);
  else console.error(line);
};
const json = (status: number, body: unknown): Response => Response.json(body, { status });

function upstream(cfg: Config, path: string): { url: string; init: BunFetchRequestInit } {
  if (cfg.upstream) return { url: `${cfg.upstream}${path}`, init: {} };
  // Token and CA are re-read per request: the kubelet rotates them.
  const token = readFileSync(`${cfg.saDir}/token`, "utf8").trim();
  const host = process.env.KUBERNETES_SERVICE_HOST;
  const port = process.env.KUBERNETES_SERVICE_PORT ?? "443";
  if (!host) throw new Error("KUBERNETES_SERVICE_HOST is not set");
  const authority = host.includes(":") ? `[${host}]:${port}` : `${host}:${port}`;
  return {
    url: `https://${authority}${path}`,
    init: { headers: { authorization: `Bearer ${token}` }, tls: { ca: readFileSync(`${cfg.saDir}/ca.crt`, "utf8") } },
  };
}

export function makeHandler(cfg: Config) {
  return async (req: Request): Promise<Response> => {
    const url = new URL(req.url); // dot segments resolved: the checked path is the forwarded path
    if (req.method === "GET" && url.pathname === "/healthz") return new Response("ok");
    if (!allowed(req.method, url.pathname, url.searchParams, cfg.namespace)) {
      log("warn", `denied ${req.method} ${url.pathname}`);
      return json(403, { error: "forbidden" });
    }
    if (Number(req.headers.get("content-length") ?? 0) > cfg.maxBody) return json(413, { error: "too large" });
    const body = req.method === "GET" ? undefined : await req.arrayBuffer();
    if (body && body.byteLength > cfg.maxBody) return json(413, { error: "too large" });
    try {
      const { url: target, init } = upstream(cfg, url.pathname + url.search);
      const resp = await fetch(target, {
        ...init,
        method: req.method,
        body,
        headers: { "content-type": "application/json", ...(init.headers as Record<string, string> | undefined) },
        redirect: "manual",
        signal: AbortSignal.timeout(10_000),
      });
      log("info", `${req.method} ${url.pathname} ${resp.status}`);
      return new Response(await resp.arrayBuffer(), {
        status: resp.status,
        headers: { "content-type": resp.headers.get("content-type") ?? "application/json" },
      });
    } catch (err) {
      log("error", `upstream error: ${(err as Error).message}`);
      return json(502, { error: "upstream" });
    }
  };
}
