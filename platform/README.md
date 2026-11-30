# Platform workspace

kind cluster with Agent Substrate, kube-prometheus-stack, Argo Workflows and Backstage.
It runs without the services workspace.

```bash
task up      # everything (needs Docker, Go, kubectl, helm)
task test    # smoke tests per component
task down
```

Install or test a subset:

```bash
STACK="monitoring argo" task up        # plain kind cluster, no Go needed
TESTS="monitoring argo rbac" task test
```

| Component | How | Namespace |
| --- | --- | --- |
| Agent Substrate | `scripts/install-substrate.sh` follows its [quickstart](https://github.com/agent-substrate/substrate/blob/main/docs/get-started/quickstart.md), ref `SUBSTRATE_REF` (default `v1.0.1`). It creates the kind cluster. | `ate-system` |
| kube-prometheus-stack | Helm, values in `config/` | `monitoring` |
| Argo Workflows | Helm, workflows run in `remediation` | `argo`, `remediation` |
| Backstage | Official Helm chart running the demo image of `backstage/` (agent card, LikeC4 TechDocs, demo catalog). `install-backstage.sh` builds it and loads it into kind. Set `BACKSTAGE_IMAGE_REPOSITORY` and `BACKSTAGE_IMAGE_TAG` to use a prebuilt image instead. | `backstage` |

## Remediation contract

Pre-approved WorkflowTemplates in `remediation` (`manifests/remediation`):

- `rolling-restart` (`namespace`, `deployment`, `approval=required|none`). With `required`, a suspend step named `human-approval` waits for a human. The Backstage buttons resume or stop that node.
- `collect-diagnostics` (`namespace`, `deployment`): read-only pod status, logs and events.

Every workflow the agent submits must carry the label targeted by the Backstage annotation `argoworkflows.argoproj.io/workflow-selector` (for example `app=orders`). Critical actions keep the `human-approval` suspend step.

The `remediator` ServiceAccount can only get/list/patch Deployments, and read pods, logs and events in `shop`. The agent submits workflows. It has no direct kubectl access.

Alertmanager sends alerts that carry a `remediation` label to
`http://alert-receiver.agent-demo.svc.cluster.local:8080/alert` (Alertmanager v4 webhook payload). That receiver belongs to the agent and is not deployed here.

## Identities (namespace `remediation`)

| ServiceAccount | Can | Cannot |
| --- | --- | --- |
| `backstage` (token in Secret `backstage-token`, sent to the Argo server) | get/list/watch workflows, update/patch workflows (Argo resume and stop), read ConfigMaps, pods and logs | create or delete workflows, write ConfigMaps, read Secrets, anything outside `remediation` |
| `agent-demo/agent` (pod in `agent-demo`) | get WorkflowTemplates, create/get/list workflows, write ConfigMaps | anything in `shop` |
| `remediator` (runs the workflow pods) | patch Deployments and read pods/logs/events in `shop` | anything else |

Kubernetes RBAC cannot separate Argo `resume` and `stop` from other workflow updates (`retry`, `terminate`, `set`), so `backstage` holds `update` and `patch` on workflows. It cannot submit or delete.

**Accepted risk (demo):** with `update`/`patch`, a holder of the `backstage` token can also `retry`, `terminate` or `set` workflows in `remediation`. This was accepted for the local demo. For production, put an authorizing proxy (or the Backstage backend permission `agent.remediation.approve`) in front of the Argo API and use short-lived tokens.

The Argo server runs with `--auth-mode=client`: each call uses the caller's bearer token. Argo UI users paste a token.

## Agent reasoning (source of the Backstage card)

Agent Substrate (v1.0.1) manages actor lifecycle (create, suspend, resume, routing). Its API (`api/ateapi`) and CRDs expose no reasoning, transcript or incident object. The agent therefore writes one ConfigMap per incident, in `remediation`:

- name `incident-<id>-reasoning`
- labels `agent-substrate.io/incident=<id>` and `app=<service>`
- data key `reasoning.json`: `[{"at": "<RFC 3339>", "step": "diagnosis|strategy|action", "text": "..."}]`

The agent updates the same ConfigMap as it reasons. Backstage reads it with the `backstage` identity.

## Backstage secrets

`install-backstage.sh` creates Secret `backstage/backstage-demo-tokens`, never written to the repository:

- `ARGO_WORKFLOWS_TOKEN`: copy of the `backstage` ServiceAccount token (`remediation/backstage-token`).
- `AGENT_CATALOG_TOKEN`: random static token (`openssl rand`), kept across reinstalls, restricted to `catalog.entity.read`. `demo/rehearse.sh up` copies it into `agent-demo/catalog-token` as the agent `CATALOG_TOKEN`, with `CATALOG_URL=http://backstage.backstage.svc.cluster.local:7007`.

## Demo-only settings

- **Guest sign-in** (`auth.providers.guest.dangerouslyAllowOutsideDevelopment`): anyone who reaches Backstage signs in as guest and can press Approve. Local kind demo only, never on a shared or exposed cluster.
- Grafana admin password and the long-lived `backstage-token` Secret are for local kind only.
