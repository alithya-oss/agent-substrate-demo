import { loadConfig } from "./config.ts";
import { IdleSuspender } from "./idle.ts";
import { log } from "./log.ts";
import { makeHandler } from "./relay.ts";
import { suspendActor } from "./suspend.ts";

const cfg = loadConfig();
const idle = new IdleSuspender(cfg.idleSuspendMs, () => suspendActor(cfg), cfg.actorTarget);
if (cfg.idleSuspendMs > 0) setInterval(() => void idle.tick(), cfg.idleCheckMs);
Bun.serve({ port: cfg.port, hostname: "0.0.0.0", maxRequestBodySize: cfg.maxBody + 1, fetch: makeHandler(cfg, idle) });
log("info", `listening on ${cfg.port}, target ${cfg.actorTarget}, idle suspend ${cfg.idleSuspendMs / 1000} s`);
