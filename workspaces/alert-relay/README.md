# Alert relay

TypeScript on [Bun](https://bun.sh). Used only when the agent runs as an Agent Substrate actor
(`AGENT_RUNTIME=actor`, see [`workspaces/agent/README.md`](../agent/README.md)).

Alertmanager cannot present a client certificate or set the `ate-target-actor` header, so it posts
to this relay through Service `agent-demo/alert-receiver`. The relay:

1. **Forwards `POST /alert`** to `atenet-router` over mTLS, with its pod certificate
   (`spiffe://cluster.local/ns/agent-demo/sa/alert-relay`, in the router allowlist). It sets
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

```bash
task alert-relay:unit        # bun test
task alert-relay:typecheck   # tsc --noEmit
task alert-relay:image       # alert-relay:dev
```

Image and environment variables: [`containers/alert-relay/`](../../containers/alert-relay/README.md).
Manifest: `workspaces/agent/k8s/actor/relay.yaml`.
