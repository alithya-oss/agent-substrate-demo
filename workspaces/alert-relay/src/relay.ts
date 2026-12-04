// Alertmanager cannot present a client certificate or set the ate-target-actor header, so it
// posts to this relay. POST /alert goes to atenet-router over mTLS, with the target actor taken
// from the configuration, never from the caller. The router wakes the suspended actor and its
// answer is passed back unchanged, so Alertmanager retries on 5xx.
import { readFileSync } from "node:fs";
import type { Config } from "./config.ts";
import type { IdleSuspender } from "./idle.ts";
import { log } from "./log.ts";
import { splitBundle } from "./pem.ts";

const json = (status: number, body: unknown): Response => Response.json(body, { status });

export type Forward = (cfg: Config, body: ArrayBuffer) => Promise<Response>;

export const forwardAlert: Forward = (cfg, body) => {
  const url = new URL("/alert", cfg.routerUrl);
  // http is for the tests only; the router needs mTLS.
  const tls = url.protocol === "https:"
    ? { ...splitBundle(readFileSync(cfg.certPath, "utf8")), ca: readFileSync(cfg.caPath, "utf8") }
    : undefined;
  return fetch(url, {
    method: "POST",
    body,
    headers: { "content-type": "application/json", "ate-target-actor": cfg.actorTarget },
    signal: AbortSignal.timeout(cfg.routerTimeoutMs),
    tls,
  });
};

export function makeHandler(cfg: Config, idle: IdleSuspender, forward: Forward = forwardAlert) {
  return async (req: Request): Promise<Response> => {
    const { pathname } = new URL(req.url);
    // Answered locally: must not wake the actor.
    if (req.method === "GET" && pathname === "/healthz") return new Response("ok");
    if (req.method !== "POST" || pathname !== "/alert") return json(404, { error: "not found" });
    if (Number(req.headers.get("content-length") ?? 0) > cfg.maxBody) return json(413, { error: "too large" });
    const body = await req.arrayBuffer();
    if (body.byteLength > cfg.maxBody) return json(413, { error: "too large" });
    idle.alertStarted();
    try {
      const resp = await forward(cfg, body);
      log("info", `forwarded alert to ${cfg.actorTarget}: ${resp.status}`);
      return new Response(await resp.arrayBuffer(), {
        status: resp.status,
        headers: { "content-type": resp.headers.get("content-type") ?? "application/json" },
      });
    } catch (err) {
      log("error", `router error: ${(err as Error).message}`);
      return json(502, { error: "router unreachable" });
    } finally {
      idle.alertFinished();
    }
  };
}
