# Agent image (`alert-receiver-agent`)

Alertmanager webhook receiver and remediation agent (`workspaces/agent/app/agent.py`). For each
firing alert it reads the catalog and the Prometheus memory trend, decides (fixed policy table or
Amazon Bedrock), writes its reasoning to ConfigMap `incident-<id>-reasoning`, and submits a
pre-approved Argo WorkflowTemplate. Details: [`workspaces/agent/README.md`](../../workspaces/agent/README.md).

- Base: `python:3.13-alpine`, pinned by digest, plus `pyyaml`. User `10001:10001`. Port `8080`
  (`POST /alert`, `GET /healthz`).
- Uses the in-cluster ServiceAccount token (`agent-demo/agent`) for the Kubernetes API. In actor mode
  (`AGENT_RUNTIME=actor`) there is no token: `KUBE_API_URL` points to `actor-kube-apiserver-proxy`.
- In actor mode `task agent:up` pushes it to `localhost:5001` and the actor template pins its digest. The
  relay and the Kubernetes API proxy of actor mode have their own images: [`actor-lifecycle`](../actor-lifecycle/README.md)
  and [`actor-kube-apiserver-proxy`](../actor-kube-apiserver-proxy/README.md).

## Environment variables

| Variable | Role | Default | Required |
| --- | --- | --- | --- |
| `PORT` | Listening port | `8080` | no |
| `WORKFLOW_NAMESPACE` | Namespace of the workflows and reasoning ConfigMaps | `remediation` | no |
| `ALLOWED_TARGET_NAMESPACES` | Comma-separated namespaces the agent may remediate | `shop` | no |
| `CATALOG_URL` | Backstage base URL, e.g. `http://backstage.backstage.svc.cluster.local:7007` | unset | no (falls back to `CATALOG_FILE`) |
| `CATALOG_TOKEN` | Static Backstage token for `CATALOG_URL` (Secret `agent-demo/catalog-token`) | unset | with `CATALOG_URL` |
| `CATALOG_FILE` | Local `catalog-info.yaml` used when the catalog is unreachable | unset (`/catalog/catalog-info.yaml` in the manifest) | no |
| `PROMETHEUS_URL` | Prometheus for the memory trend | unset (trend skipped) | no |
| `KUBE_API_URL` | Kubernetes API base URL without credentials (actor mode: `actor-kube-apiserver-proxy`) | unset (in-cluster API) | actor mode |
| `AGENT_MODE` | `policy` or `llm` | `policy` | no |
| `AWS_REGION` | Bedrock region, e.g. `ca-central-1` | unset | with `llm` |
| `BEDROCK_MODEL_ID` | Model or inference profile, e.g. `ca.anthropic.claude-haiku-5-5` | unset | with `llm` |
| `AWS_BEARER_TOKEN_BEDROCK` | Bedrock API key (Secret `agent-demo/bedrock-credentials`) | unset | with `llm` |
| `BEDROCK_TIMEOUT_SECONDS` | Bedrock call timeout before falling back to `policy` | `20` | no |
| `KUBERNETES_SERVICE_HOST`, `KUBERNETES_SERVICE_PORT` | Set by Kubernetes | from the pod | yes (in-cluster only) |

## Commands

```bash
# Build (from the repository root)
docker build -f workspaces/agent/containers/agent/Dockerfile -t alert-receiver-agent:dev .

# Unit tests, no container needed
task agent:unit

# Deploy on the kind cluster of the platform (builds, loads, applies agent-demo)
task agent:up                       # policy mode
AGENT_MODE=llm task agent:up        # reads ~/.config/agent-substrate-demo/bedrock.env
task agent:test                     # synthetic alert end to end
```

The agent needs the Kubernetes API, so it does not run usefully outside a cluster.
