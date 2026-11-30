# Platform workspace

kind cluster with Agent Substrate, kube-prometheus-stack, Argo Workflows and Backstage.
It runs without the services workspace.

```bash
make up      # everything (needs Docker, Go, kubectl, helm)
make test    # smoke tests per component
make down
```

Install or test a subset:

```bash
STACK="monitoring argo" make up        # plain kind cluster, no Go needed
TESTS="monitoring argo" make test
```

| Component | How | Namespace |
| --- | --- | --- |
| Agent Substrate | `scripts/install-substrate.sh` follows its [quickstart](https://github.com/agent-substrate/substrate/blob/main/docs/get-started/quickstart.md), ref `SUBSTRATE_REF` (default `v1.0.1`). It creates the kind cluster. | `ate-system` |
| kube-prometheus-stack | Helm, values in `config/` | `monitoring` |
| Argo Workflows | Helm, workflows run in `remediation` | `argo`, `remediation` |
| Backstage | Official Helm chart, upstream image by default. Set `BACKSTAGE_IMAGE_REPOSITORY` and `BACKSTAGE_IMAGE_TAG` for the custom app. | `backstage` |

## Remediation contract

Pre-approved WorkflowTemplates in `remediation` (`manifests/remediation`):

- `rolling-restart` (`namespace`, `deployment`, `approval=required|none`). With `required`, a suspend step named `approve` waits for a human. The Backstage buttons resume or stop that node.
- `collect-diagnostics` (`namespace`, `deployment`): read-only pod status, logs and events.

The `remediator` ServiceAccount can only get/list/patch Deployments, and read pods, logs and events in `shop`. The agent submits workflows. It has no direct kubectl access.

Alertmanager sends alerts that carry a `remediation` label to
`http://alert-receiver.agent-demo.svc.cluster.local:8080/alert` (Alertmanager v4 webhook payload). That receiver belongs to the agent and is not deployed here.

## Demo-only settings

Grafana admin password, Argo server `--auth-mode=server` and the Backstage demo secret are for local kind only.
