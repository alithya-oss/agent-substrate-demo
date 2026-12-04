# Container images

One directory per image, owned by its workspace (`workspaces/<workspace>/containers/<image>/`, except
`techdocs-build`, which stays in this directory). Each image has its `Dockerfile`, a `Dockerfile.dockerignore` and a README
(purpose, environment variables, start commands). Every image builds from the **repository root**:

```bash
docker build -f workspaces/<workspace>/containers/<image>/Dockerfile -t <name> .
```

| Image | Directory | Source code | Used by |
| --- | --- | --- | --- |
| `agent-substrate-demo/backstage` (published as `ghcr.io/alithya-oss/agent-substrate-demo/backstage`) | [`workspaces/backstage/containers/backstage/`](../workspaces/backstage/containers/backstage/README.md) | `workspaces/backstage` | `workspaces/platform` (Helm) |
| `alert-receiver-agent` | [`workspaces/agent/containers/agent/`](../workspaces/agent/containers/agent/README.md) | `workspaces/agent/app` | `workspaces/agent` |
| `actor-lifecycle` | [`workspaces/actor-lifecycle/containers/actor-lifecycle/`](../workspaces/actor-lifecycle/containers/actor-lifecycle/README.md) | `workspaces/actor-lifecycle` | `workspaces/agent` (actor mode) |
| `actor-kube-apiserver-proxy` | [`workspaces/actor-kube-apiserver-proxy/containers/actor-kube-apiserver-proxy/`](../workspaces/actor-kube-apiserver-proxy/containers/actor-kube-apiserver-proxy/README.md) | `workspaces/actor-kube-apiserver-proxy` | `workspaces/agent` (actor mode) |
| `demo-service` | [`workspaces/services/containers/demo-service/`](../workspaces/services/containers/demo-service/README.md) | `workspaces/services/app` | `workspaces/services` (`catalog`, `payments`, `orders`) |
| `techdocs-build` | [`techdocs-build/`](techdocs-build/README.md) | none (runs on `docs/`) | `.github/workflows/techdocs.yml` |

Common rules: base images pinned by digest, numeric non-root user, OCI labels filled from the
`VERSION`, `VCS_REF` and `BUILD_DATE` build args. No secret is baked in: credentials come from
Kubernetes Secrets at run time.
