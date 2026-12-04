import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { connect } from "node:net";
import { IdleSuspender } from "../src/idle.ts";
import { makeHandler } from "../src/relay.ts";
import { testConfig } from "./helpers.ts";

const seen: { path: string; target: string | null; body: string }[] = [];
let routerStatus = 200;
const router = Bun.serve({
  port: 0,
  async fetch(req) {
    seen.push({ path: new URL(req.url).pathname, target: req.headers.get("ate-target-actor"), body: await req.text() });
    return Response.json({ incident: "inc-1" }, { status: routerStatus });
  },
});

let now = 0;
let suspends = 0;
const cfg = testConfig({ routerUrl: `http://127.0.0.1:${router.port}` });
const idle = new IdleSuspender(cfg.idleSuspendMs, async () => void suspends++, cfg.actorTarget, () => now);
const relay = Bun.serve({ port: 0, maxRequestBodySize: cfg.maxBody + 1, fetch: makeHandler(cfg, idle) });
const base = `http://127.0.0.1:${relay.port}`;

beforeEach(() => {
  seen.length = 0;
  routerStatus = 200;
});
afterAll(() => {
  router.stop(true);
  relay.stop(true);
});

describe("relay", () => {
  test("forwards the alert with the configured target, not the caller's", async () => {
    const resp = await fetch(`${base}/alert`, { method: "POST", body: '{"a":1}', headers: { "ate-target-actor": "evil/other" } });
    expect(resp.status).toBe(200);
    expect(await resp.json()).toEqual({ incident: "inc-1" });
    expect(seen).toEqual([{ path: "/alert", target: "agent-demo/alert-receiver", body: '{"a":1}' }]);
  });

  test("passes server errors back, so Alertmanager retries", async () => {
    routerStatus = 503;
    expect((await fetch(`${base}/alert`, { method: "POST", body: "{}" })).status).toBe(503);
  });

  test("healthz does not reach the router", async () => {
    expect((await fetch(`${base}/healthz`)).status).toBe(200);
    expect(seen).toEqual([]);
  });

  test("other paths and methods are rejected", async () => {
    expect((await fetch(`${base}/other`, { method: "POST", body: "{}" })).status).toBe(404);
    expect((await fetch(`${base}/alert`)).status).toBe(404);
    expect(seen).toEqual([]);
  });

  test("a declared body over the limit is refused without reading it", async () => {
    // Raw socket: declare the size, send no body.
    const status = await new Promise<string>((resolve, reject) => {
      const sock = connect(relay.port!, "127.0.0.1", () =>
        sock.write(`POST /alert HTTP/1.1\r\nHost: x\r\nContent-Length: ${cfg.maxBody + 1}\r\n\r\n`));
      sock.once("data", (d) => {
        resolve(d.toString().split(" ")[1] ?? "");
        sock.destroy();
      });
      sock.once("error", reject);
    });
    expect(status).toBe("413");
    expect(seen).toEqual([]);
  });

  test("router down gives 502", async () => {
    const down = Bun.serve({
      port: 0,
      fetch: makeHandler(testConfig({ routerUrl: "http://127.0.0.1:1" }), new IdleSuspender(0, async () => {}, "x/y")),
    });
    try {
      expect((await fetch(`http://127.0.0.1:${down.port}/alert`, { method: "POST", body: "{}" })).status).toBe(502);
    } finally {
      down.stop(true);
    }
  });

  test("a forwarded alert starts the idle delay", async () => {
    now = 0;
    suspends = 0;
    await fetch(`${base}/alert`, { method: "POST", body: "{}" });
    now = cfg.idleSuspendMs;
    expect(await idle.tick()).toBe(true);
    expect(suspends).toBe(1);
  });
});
