# Container images

One directory per image, each with its `Dockerfile`, a `Dockerfile.dockerignore` and a README
(purpose, environment variables, start commands). Every image builds from the **repository root**:

```bash
docker build -f containers/<image>/Dockerfile -t <name> .
```

| Image | Directory | Source code | Used by |
| --- | --- | --- | --- |
| `agent-substrate-demo/backstage` (published as `ghcr.io/alithya-oss/agent-substrate-demo/backstage`) | [`backstage/`](backstage/README.md) | `workspaces/backstage` | `workspaces/platform` (Helm) |
| `alert-receiver-agent` | [`agent/`](agent/README.md) | `workspaces/agent/app` | `workspaces/agent` |
| `actor-lifecycle` | [`actor-lifecycle/`](actor-lifecycle/README.md) | `workspaces/actor-lifecycle` | `workspaces/agent` (actor mode) |
| `agent-kube-apiserver-proxy` | [`agent-kube-apiserver-proxy/`](agent-kube-apiserver-proxy/README.md) | `workspaces/agent-kube-apiserver-proxy` | `workspaces/agent` (actor mode) |
| `demo-service` | [`demo-service/`](demo-service/README.md) | `workspaces/services/app` | `workspaces/services` (`catalog`, `payments`, `orders`) |
| `techdocs-build` | [`techdocs-build/`](techdocs-build/README.md) | none (runs on `docs/`) | `.github/workflows/techdocs.yml` |

Common rules: base images pinned by digest, numeric non-root user, OCI labels filled from the
`VERSION`, `VCS_REF` and `BUILD_DATE` build args. No secret is baked in: credentials come from
Kubernetes Secrets at run time.
