# Services workspace

Three microservices on kind: `catalog`, `payments`, and `orders`. `orders` leaks
memory on purpose (`LEAK_BYTES_PER_SEC`, 512 KiB/s) and is killed by its 128Mi
limit after about three minutes. This is the incident the platform remediates.

This workspace runs on its own. It needs Docker, kind and kubectl.

```bash
task up          # kind cluster + image + deploy
task test        # checks orders leaks and the others do not
task monitoring  # optional: kube-prometheus-stack + PodMonitor + ServiceMemoryLeak alert
task unit        # unit tests of the service
task down
```

When used with the platform workspace, deploy to the platform cluster with
`CLUSTER_NAME=<platform cluster> task up` (the script reuses an existing cluster)
and apply `deploy/kubernetes/monitoring`.

`catalog-info.yaml` registers the components in Backstage (owner
`group:default/platform-team`, `orders` depends on `catalog` and `payments`).
The runbook is in `runbooks/memory-leak.md`.

## Fault injection (llm vs policy scenarios)

`app/service.py` has faults driven by environment variables, all off by default:

| Variable | Effect |
|---|---|
| `LOAD_MIB_PER_RPS` | memory follows the request rate (10 s window) and plateaus; `catalog` sets 4 |
| `CRASH_AFTER_SECONDS` | the process exits after N seconds (crash loop) |
| `UPSTREAM_URL` | non-health requests call it, answer 502 on failure; `orders` calls `payments` |
| `FAULT_ENDPOINT=on` | `POST /fault` makes the service answer 503 until `POST /fault/clear` or a restart; `payments` enables it |

`demo_http_requests_total` has a `code` label. `/healthz` and `/metrics` are not counted.

```bash
task scenario -- load-spike inject          # 20 req/s on catalog, memory follows traffic: ServiceMemoryLeak
task scenario -- failing-dependency inject  # payments answers 503, orders answers 502: ServiceHighErrorRate
task scenario -- bad-rollout inject         # catalog exits 15 s after start: ServiceCrashLooping
task scenario -- all clear           # restore the baseline (the form is <scenario> inject|clear)
```

The first argument is the scenario, the second `inject` or `clear` (`scripts/scenario.sh`).
Play one at a time. The load generators are in `deploy/kubernetes/scenarios` (not part of `deploy/kubernetes/base`).
`task ate:scenario -- <name>` (repository root) plays a scenario end to end on the rehearsal cluster.

Alerts (`deploy/kubernetes/monitoring/monitoring.yaml`): `ServiceMemoryLeak` (above 60% of the limit, 1 min, entity taken
from the pod name), `ServiceHighErrorRate` (`orders`, above 50% of 5xx and more than 1 req/s, 1 min),
`ServiceCrashLooping` (CrashLoopBackOff, 1 min). Runbooks: `runbooks/` (`load-spike.md`,
`dependency-failure.md`, `bad-rollout.md`, `memory-leak.md`), linked from `catalog-info.yaml`.
Unit tests: `task unit`.
