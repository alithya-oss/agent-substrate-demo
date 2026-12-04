# Actor lifecycle image (`actor-lifecycle`)

Relay between Alertmanager and the agent actor (`workspaces/actor-lifecycle`, TypeScript on Bun). Used
only in actor mode (`AGENT_RUNTIME=actor`), deployed by `workspaces/agent/scripts/up-actor.sh` as
Deployment `agent-demo/actor-lifecycle`. Details: [`workspaces/actor-lifecycle/README.md`](../../workspaces/actor-lifecycle/README.md).

- Base: `oven/bun:1.4.5-alpine`, pinned by digest. No runtime dependency: Bun runs the sources
  directly. User `10001:10001`. Port `8080` (`POST /alert`, `GET /healthz`).
- Runs with a read-only root filesystem: the Bun transpiler cache is off
  (`BUN_RUNTIME_TRANSPILER_CACHE_PATH=0`).

## Environment variables

| Variable | Role | Default | Required |
| --- | --- | --- | --- |
| `PORT` | Listening port | `8080` | no |
| `ROUTER_URL` | `atenet-router` URL | `https://atenet-router.ate-system.svc:443` | no |
| `ROUTER_CERT` | Pod credential bundle (key, then chain), for the router and the API | `/run/router/credential-bundle.pem` | yes |
| `ROUTER_CA` | servicedns trust bundle, for the router and the API | `/run/router/router-ca.pem` | yes |
| `ACTOR_TARGET` | Actor to wake and suspend, `<atespace>/<actor>` | `agent-demo/alert-receiver` | no |
| `ROUTER_TIMEOUT_SECONDS` | Timeout of a forwarded alert | `60` | no |
| `IDLE_SUSPEND_SECONDS` | Suspend the actor after this long without an alert, `0` disables | `600` | no |
| `IDLE_CHECK_SECONDS` | How often the idle delay is checked | `15` | no |
| `ATE_API_TARGET` | Agent Substrate API, `host:port` | `api.ate-system.svc:443` | no |
| `ATE_API_SERVER_NAME` | Name checked on the API certificate | `api.ate-system.svc` | no |

## Commands

```bash
# Build (from the repository root)
docker build -f workspaces/actor-lifecycle/containers/actor-lifecycle/Dockerfile -t actor-lifecycle:dev .
# Unit tests and type check, no container needed
task actor-lifecycle:unit
task actor-lifecycle:typecheck
```
