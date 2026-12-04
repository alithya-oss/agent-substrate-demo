import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import { allowed } from "../src/allow.ts";
import { makeHandler } from "../src/proxy.ts";

const CM = "/api/v1/namespaces/remediation/configmaps";
const WF = "/apis/argoproj.io/v1alpha1/namespaces/remediation/workflows";
const WT = "/apis/argoproj.io/v1alpha1/namespaces/remediation/workflowtemplates";
const check = (method: string, target: string) => {
  const url = new URL(target, "http://x");
  return allowed(method, url.pathname, url.searchParams, "remediation");
};

describe("allow list", () => {
  test.each([
    ["GET", CM], ["POST", CM], ["GET", `${CM}/incident-1-reasoning`], ["PUT", `${CM}/incident-1-reasoning`],
    ["GET", `${WF}?labelSelector=app%3Dorders`], ["POST", WF], ["GET", `${WF}/remediate-x`], ["GET", WT],
    ["GET", `${WT}/rolling-restart`],
  ])("allows %s %s", (method, path) => expect(check(method, path)).toBe(true));

  test.each([
    ["DELETE", `${CM}/x`], ["PUT", `${WF}/x`], ["POST", WT], ["DELETE", `${WF}/x`],
    ["GET", "/api/v1/namespaces/shop/configmaps"], ["GET", "/api/v1/namespaces/remediation/secrets"],
    ["GET", "/api/v1/namespaces/remediation/secrets/x"], ["GET", "/api/v1/namespaces"],
    ["GET", `${CM}?watch=true`], ["GET", `${CM}/x?follow=1`], ["GET", `${CM}/../../secrets`],
    ["GET", `${CM}/..%2F..%2Fsecrets`], ["GET", "/apis/apps/v1/namespaces/remediation/deployments"],
    ["GET", `${CM}/x/status`], ["GET", "/apis/argoproj.io/v1alpha1/namespaces/remediationx/workflows"],
  ])("denies %s %s", (method, path) => expect(check(method, path)).toBe(false));
});

const seen: { method: string; path: string; body: string }[] = [];
const upstream = Bun.serve({
  port: 0,
  async fetch(req) {
    const url = new URL(req.url);
    seen.push({ method: req.method, path: url.pathname + url.search, body: await req.text() });
    return Response.json({}, { status: url.pathname.includes("missing") ? 404 : 200 });
  },
});
const proxy = Bun.serve({
  port: 0,
  fetch: makeHandler({ port: 0, namespace: "remediation", saDir: "/nonexistent", upstream: `http://127.0.0.1:${upstream.port}`, maxBody: 1_000_000 }),
});
const base = `http://127.0.0.1:${proxy.port}`;
beforeEach(() => void (seen.length = 0));
afterAll(() => {
  upstream.stop(true);
  proxy.stop(true);
});

describe("proxy", () => {
  test("forwards what is allowed and passes the status back", async () => {
    expect((await fetch(`${base}${CM}`, { method: "POST", body: '{"x":1}' })).status).toBe(200);
    expect((await fetch(`${base}${CM}/missing`)).status).toBe(404);
    expect(seen).toEqual([
      { method: "POST", path: CM, body: '{"x":1}' },
      { method: "GET", path: `${CM}/missing`, body: "" },
    ]);
  });

  test("keeps the query string", async () => {
    await fetch(`${base}${WF}?labelSelector=app%3Dorders`);
    expect(seen.map((s) => s.path)).toEqual([`${WF}?labelSelector=app%3Dorders`]);
  });

  test("what is denied never reaches the API", async () => {
    expect((await fetch(`${base}${CM}/x`, { method: "DELETE" })).status).toBe(403);
    expect((await fetch(`${base}/api/v1/namespaces/shop/configmaps`)).status).toBe(403);
    expect(seen).toEqual([]);
  });

  test("healthz is answered locally", async () => {
    expect((await fetch(`${base}/healthz`)).status).toBe(200);
    expect(seen).toEqual([]);
  });
});
