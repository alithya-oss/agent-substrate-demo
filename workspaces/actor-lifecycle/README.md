# Actor lifecycle

TypeScript on [Bun](https://bun.sh). Used only when the agent runs as an Agent Substrate actor
(`AGENT_RUNTIME=actor`, see [`workspaces/agent/README.md`](../agent/README.md)).

Alertmanager cannot present a client certificate or set the `ate-target-actor` header, so it posts
to this relay through Service `agent-demo/alert-receiver`. The relay:

1. **Forwards `POST /alert`** to `atenet-router` over mTLS, with its pod certificate
   (`spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle`, in the router allowlist). It sets
   `ate-target-actor` from `ACTOR_TARGET`, never from the caller. The router wakes the suspended
   actor; the actor's answer goes back unchanged, so Alertmanager retries on 5xx.
2. **Suspends the actor** 10 minutes after the last alert (`IDLE_SUSPEND_SECONDS`, `0` disables).
   Agent Substrate v1.0.1 has no idle suspend of its own. The relay calls `SuspendActor` on
   `api.ate-system.svc:443`: one unary gRPC call over `node:http2` and mTLS, with the request
   encoded by hand, so there is no gRPC or protobuf dependency. The relay is `editor` of atespace
   `agent-demo`, the smallest role that may suspend.

`GET /healthz` is answered locally and never wakes the actor. Bodies over 1 MB get `413`.

| File | Role |
| --- | --- |
| `src/main.ts` | Entry point: HTTP server and idle check |
| `src/relay.ts` | `POST /alert` handler and forward to the router |
| `src/idle.ts` | Idle delay: one suspend per wake, never while an alert is in flight, retried on failure |
| `src/suspend.ts` | `SuspendActor` request encoding and gRPC call |
| `src/pem.ts`, `src/config.ts`, `src/log.ts` | Credential bundle, settings, logs |

Package manager: Bun (`packageManager`, `bun.lock`). The Taskfile and CI call only the
`package.json` scripts (`test`, `typecheck`), plus one install command. To move to Yarn as the
package manager, with Bun still the runtime:

1. Set `packageManager` to the Yarn release (the Backstage workspace uses `yarn@4.13.0`) and add a
   `.yarnrc.yml` with `nodeLinker: node-modules`: `tsc` and Bun resolve types and modules from
   `node_modules`, not from Plug'n'Play.
2. Replace `bun.lock` with `yarn.lock` (`yarn install`).
3. Change `INSTALL` in `Taskfile.yml` to `yarn install --immutable`, and `RUN` to `yarn run`, then the
   install step of `.github/workflows/actor-lifecycle.yml`.

TypeScript stays on 5.9 (as in the Backstage workspace): Yarn 4.13 patches TypeScript on install and
its patch fails on TypeScript 7, which no longer ships `lib/_tsc.js`. Checked with Yarn 4.13.0:
`yarn install`, `yarn install --immutable`, `yarn run typecheck` and `yarn run test` pass.

The image does not run a package manager: it copies `package.json` and `src/`.

```bash
task actor-lifecycle:unit        # bun test
task actor-lifecycle:typecheck   # tsc --noEmit
task actor-lifecycle:image       # actor-lifecycle:dev
```

Image and environment variables: [`containers/actor-lifecycle/`](../../containers/actor-lifecycle/README.md).
Manifest: `workspaces/actor-lifecycle/deploy/kubernetes/actor-lifecycle.yaml`.
