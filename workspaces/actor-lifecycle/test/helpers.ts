import type { Config } from "../src/config.ts";

export const testConfig = (overrides: Partial<Config> = {}): Config => ({
  port: 0,
  routerUrl: "http://127.0.0.1:1",
  certPath: "/nonexistent",
  caPath: "/nonexistent",
  actorTarget: "agent-demo/alert-receiver",
  routerTimeoutMs: 5000,
  maxBody: 1_000_000,
  idleSuspendMs: 600_000,
  idleCheckMs: 15_000,
  apiTarget: "127.0.0.1:1",
  apiServerName: "api.ate-system.svc",
  ...overrides,
});
