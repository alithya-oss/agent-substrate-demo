# Kubernetes API proxy

TypeScript on [Bun](https://bun.sh). Used only when the agent runs as an Agent Substrate actor
(`AGENT_RUNTIME=actor`, see [`workspaces/agent/README.md`](../agent/README.md)).

The actor has no ServiceAccount token, and the egress gateway cannot validate the API server
certificate. The actor sends plain HTTP to this proxy, through the egress gateway. The proxy keeps
the token of ServiceAccount `agent-demo/agent` (RBAC unchanged), allows only what the agent needs
in namespace `remediation`, and forwards over TLS:

| Resource | Allowed |
| --- | --- |
| `configmaps` | `GET` (item, list), `POST`, `PUT` (item) |
| `workflows` (`argoproj.io/v1alpha1`) | `GET` (item, list), `POST` |
| `workflowtemplates` (`argoproj.io/v1alpha1`) | `GET` (item, list) |

Everything else answers `403`, including `watch` and `follow` requests. The path is checked after
URL normalization, and that same path is forwarded, so dot segments or encoded slashes cannot reach
another resource. Only the egress gateway may call the proxy (NetworkPolicy `allow-egress-gateway`).

| File | Role |
| --- | --- |
| `src/main.ts` | Entry point |
| `src/allow.ts` | Allow list |
| `src/proxy.ts` | Handler, forward with the token, settings |

Package manager: Bun (`packageManager`, `bun.lock`). The Taskfile and CI call only the
`package.json` scripts (`test`, `typecheck`), plus one install command. To move to Yarn as the
package manager, with Bun still the runtime:

1. Set `packageManager` to the Yarn release (the Backstage workspace uses `yarn@4.13.0`) and add a
   `.yarnrc.yml` with `nodeLinker: node-modules`: `tsc` and Bun resolve types and modules from
   `node_modules`, not from Plug'n'Play.
2. Replace `bun.lock` with `yarn.lock` (`yarn install`).
3. Change `INSTALL` in `Taskfile.yml` to `yarn install --immutable`, and `RUN` to `yarn run`, then the
   install step of `.github/workflows/actor-kube-apiserver-proxy.yml`.

TypeScript stays on 5.9 (as in the Backstage workspace): Yarn 4.13 patches TypeScript on install and
its patch fails on TypeScript 7, which no longer ships `lib/_tsc.js`. Checked with Yarn 4.13.0:
`yarn install`, `yarn install --immutable`, `yarn run typecheck` and `yarn run test` pass.

The image does not run a package manager: it copies `package.json` and `src/`.

```bash
task actor-kube-apiserver-proxy:unit        # bun test
task actor-kube-apiserver-proxy:typecheck   # tsc --noEmit
task actor-kube-apiserver-proxy:image       # actor-kube-apiserver-proxy:dev
```

Image and environment variables: [`containers/actor-kube-apiserver-proxy/`](../../containers/actor-kube-apiserver-proxy/README.md).
Manifest: `workspaces/actor-kube-apiserver-proxy/deploy/kubernetes/actor-kube-apiserver-proxy.yaml`.
