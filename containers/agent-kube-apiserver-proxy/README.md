# Kubernetes API proxy image (`agent-kube-apiserver-proxy`)

Narrow Kubernetes API proxy for the agent actor (`workspaces/agent-kube-apiserver-proxy`, TypeScript on Bun). Used
only in actor mode (`AGENT_RUNTIME=actor`), deployed by `workspaces/agent/scripts/up-actor.sh` as
Deployment `agent-demo/agent-kube-apiserver-proxy`. Details: [`workspaces/agent-kube-apiserver-proxy/README.md`](../../workspaces/agent-kube-apiserver-proxy/README.md).

- Base: `oven/bun:1.4.5-alpine`, pinned by digest. No runtime dependency: Bun runs the sources
  directly. User `10001:10001`. Port `8081`.
- Runs as ServiceAccount `agent-demo/agent` (RBAC in `remediation` unchanged) with a read-only root
  filesystem: the Bun transpiler cache is off (`BUN_RUNTIME_TRANSPILER_CACHE_PATH=0`).

## Environment variables

| Variable | Role | Default | Required |
| --- | --- | --- | --- |
| `PORT` | Listening port | `8081` | no |
| `WORKFLOW_NAMESPACE` | The only namespace the proxy allows | `remediation` | no |
| `SA_DIR` | ServiceAccount token and CA | `/var/run/secrets/kubernetes.io/serviceaccount` | no |
| `KUBE_UPSTREAM` | `http://host:port` instead of the in-cluster API, tests only | unset | no |
| `KUBERNETES_SERVICE_HOST`, `KUBERNETES_SERVICE_PORT` | Set by Kubernetes | from the pod | yes (in-cluster) |

## Commands

```bash
# Build (from the repository root)
docker build -f containers/agent-kube-apiserver-proxy/Dockerfile -t agent-kube-apiserver-proxy:dev .
# Unit tests and type check, no container needed
task agent-kube-apiserver-proxy:unit
task agent-kube-apiserver-proxy:typecheck
```
