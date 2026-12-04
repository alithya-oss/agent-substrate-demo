// Settings of the relay, read once from the environment.
export interface Config {
  port: number;
  routerUrl: string;
  /** Pod credential bundle: private key, then certificate chain. Re-read per call (rotated by the kubelet). */
  certPath: string;
  /** servicedns trust bundle: signs the router and the API server certificates. */
  caPath: string;
  /** `<atespace>/<actor>`, fixed here: the caller cannot choose it. */
  actorTarget: string;
  routerTimeoutMs: number;
  maxBody: number;
  /** 0 disables the idle suspend. */
  idleSuspendMs: number;
  idleCheckMs: number;
  apiTarget: string;
  apiServerName: string;
}

const num = (name: string, fallback: string): number => {
  const value = Number(process.env[name] ?? fallback);
  if (!Number.isFinite(value) || value < 0) throw new Error(`${name} must be a number >= 0`);
  return value;
};

export function loadConfig(): Config {
  return {
    port: num("PORT", "8080"),
    routerUrl: process.env.ROUTER_URL ?? "https://atenet-router.ate-system.svc:443",
    certPath: process.env.ROUTER_CERT ?? "/run/router/credential-bundle.pem",
    caPath: process.env.ROUTER_CA ?? "/run/router/router-ca.pem",
    actorTarget: process.env.ACTOR_TARGET ?? "agent-demo/alert-receiver",
    routerTimeoutMs: num("ROUTER_TIMEOUT_SECONDS", "60") * 1000,
    maxBody: 1_000_000,
    idleSuspendMs: num("IDLE_SUSPEND_SECONDS", "600") * 1000,
    idleCheckMs: num("IDLE_CHECK_SECONDS", "15") * 1000,
    apiTarget: process.env.ATE_API_TARGET ?? "api.ate-system.svc:443",
    apiServerName: process.env.ATE_API_SERVER_NAME ?? "api.ate-system.svc",
  };
}
