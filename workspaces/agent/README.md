# Agent workspace

`alert-receiver` (namespace `agent-demo`, Service port 8080, route `POST /alert`) receives
Alertmanager webhooks and runs the remediation agent. It needs the platform cluster
(Argo Workflows and the `remediation` RBAC); `STACK=argo task up` in `workspaces/platform/` is enough.

```bash
task unit    # unit tests, no cluster
task up      # build image, kind load, deploy
task test    # synthetic Alertmanager payload, checks ConfigMap and workflow
task down
```

Optional real catalog: `CATALOG_URL=http://backstage.backstage.svc:7007 CATALOG_TOKEN=<static backend token> task up`.

## What the agent does for each firing alert

1. Reads `component:default/orders` (annotation `catalog_entity` of the alert): owner, `dependsOn`, runbook link.
2. Reads the memory trend of the alerting pod in Prometheus (`PROMETHEUS_URL`): working set now and 2 min ago,
   limit, restarts, projected minutes to the limit.
3. Decides (see the two modes below) and writes its reasoning step by step to ConfigMap
   `incident-<id>-reasoning`, key `reasoning.json` (`diagnosis`, `strategy`, `action`). Each decision step
   says where it comes from: `[policy]` or `[llm <model>, <input>+<output> tokens]`.
4. Submits the chosen WorkflowTemplate. The workflow carries the label from the catalog annotation
   `argoworkflows.argoproj.io/workflow-selector` (`app=orders`, default `app=<name>`) and
   `agent-substrate.io/incident=<id>`. Restarts stop at the suspend step `human-approval`.

The same alert (fingerprint and start time) never creates a second workflow. Target namespaces are
limited to `ALLOWED_TARGET_NAMESPACES` (`shop`). The agent never runs kubectl, and its Role grants
nothing in `shop`.

## Two decision modes (`AGENT_MODE`)

| | `policy` (default) | `llm` |
| --- | --- | --- |
| Who decides | Fixed table: `ServiceMemoryLeak` to `diagnose-and-restart` | Amazon Bedrock, Converse API, forced tool call `decide_remediation` |
| Choices | `rolling-restart` | `rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, or `none` (escalate) |
| Approval level | Fixed by the agent (`TEMPLATES` in `agent.py`) | Same: the model cannot change it |
| On stage | Deterministic | Varies between runs; any error, timeout (20 s), or answer outside the allow-list falls back to `policy`, and the reasoning says so |

Pre-approved WorkflowTemplates (`workspaces/platform/manifests/remediation`):

| Template | Approval | Steps |
| --- | --- | --- |
| `rolling-restart` | required | `human-approval`, restart, verify |
| `collect-diagnostics` | none (read-only) | pod status, logs, events |
| `diagnose-and-restart` | required | collect-diagnostics, `human-approval`, restart, verify (the order of `workspaces/services/runbooks/memory-leak.md`) |

### Enabling `llm`

```bash
AGENT_MODE=llm task up     # or, whole demo: AGENT_MODE=llm task ate:up
```

`scripts/up.sh` reads `BEDROCK_ENV_FILE` (default `~/.config/agent-substrate-demo/bedrock.env`, mode `600`,
outside the repository) with `AWS_REGION`, `BEDROCK_MODEL_ID` and `AWS_BEARER_TOKEN_BEDROCK` (a Bedrock API
key), and turns it into Secret `agent-demo/bedrock-credentials`, loaded with `envFrom`. `AGENT_MODE=policy`
deletes that Secret. No IAM access key reaches the pod. The call is plain HTTPS with the bearer token,
without an AWS SDK.

Demo setup: model `ca.anthropic.claude-haiku-5-5` in `ca-central-1` (the `ca.` inference profile keeps data
in Canada), IAM user `agent-substrate-demo-bedrock` limited to that model, 7-day key. A call costs about
1,300 input and 300 output tokens. Full guide (AWS prerequisites, credentials, troubleshooting):
[`docs/guides/bedrock-llm.md`](../../docs/guides/bedrock-llm.md).

## Duplicates, resolution and the active-workflow guard

- Two deliveries of the same alert at once give one incident: the loser gets a `409` on the ConfigMap and is answered `(duplicate)`.
- A `resolved` notification adds a `resolution` step to the incident reasoning. Resolved alerts without an incident are ignored.
- `ACTIVE_WORKFLOW_GUARD=on` (off by default) refuses a second remediation while an agent workflow of the same service is running or waiting for approval. It is off so that repeated rehearsals, which leave a workflow suspended, are not blocked.

## Real and simulated

| Part | Status |
| --- | --- |
| Prometheus rule, Alertmanager route, webhook call | Real |
| Catalog read | Real when `CATALOG_URL` is set (`Catalog (backstage)`), else from `workspaces/services/catalog-info.yaml` (`Catalog (file)`) |
| Memory trend | Real (Prometheus) |
| Diagnosis and strategy | `policy`: fixed table. `llm`: real Bedrock call, validated against the allow-list |
| Argo workflow submission, label, suspend at `human-approval` | Real |
| Reasoning ConfigMap | Real (Agent Substrate v1.0.1 has no reasoning API) |
| Running on Agent Substrate | Not done: the agent is a plain Deployment, not an actor |
