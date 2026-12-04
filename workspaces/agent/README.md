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

## Runtimes (`AGENT_RUNTIME`)

`deployment` (default) runs the agent as a plain Deployment. `actor` is opt-in: the agent runs as an Agent
Substrate actor (`agent-demo/alert-receiver`, sandbox class `gvisor`), suspended until an alert wakes it.

```bash
AGENT_RUNTIME=actor CATALOG_URL=http://backstage.backstage.svc.cluster.local:7007 CATALOG_TOKEN=<token> task up
AGENT_RUNTIME=actor task test    # suspends the actor, posts the alert, asserts SUSPENDED -> RUNNING
```

Path: Alertmanager, Service `alert-receiver` (same name and port, now fronting `actor-lifecycle`), `atenet-router`
over mTLS (the relay sets `ate-target-actor` from its own configuration), actor. The actor has no
ServiceAccount token: its outbound calls go through the egress gateway, which allows Prometheus, Backstage
and `actor-kube-apiserver-proxy` (a narrow proxy: ConfigMaps, Workflows and WorkflowTemplates of `remediation`, as the
`agent` ServiceAccount, RBAC unchanged), and in `llm` mode Bedrock. The gateway injects the Backstage token
and the Bedrock key from Secrets, so neither is in the template or the actor. Manifests: `deploy/kubernetes/actor/`. The relay
and the proxy are TypeScript on Bun, in their own workspaces: [`workspaces/actor-lifecycle`](../actor-lifecycle/README.md)
and [`workspaces/actor-kube-apiserver-proxy`](../actor-kube-apiserver-proxy/README.md). `scripts/up-actor.sh` builds their images and loads them into kind.
Idle suspend: 10 minutes after the last alert (`IDLE_SUSPEND_SECONDS`, 0 disables), the relay calls
`SuspendActor` on the substrate API with its pod certificate. `scripts/up-actor.sh` labels namespace
`agent-demo` with `ate.dev/api-access=true` and writes the access policy of atespace `agent-demo`
(`deploy/kubernetes/actor/access-policy.yaml`): the relay is `editor`, the smallest role that may suspend, which also
allows changing the actors, templates and egress policies of `agent-demo`.
Needs `kubectl-ate` (`~/go/bin`), `CATALOG_URL` and `CATALOG_TOKEN`, and two admin decisions. `AGENT_RUNTIME=actor task ate:up`
applies both; `scripts/up-actor.sh` alone only checks them:

1. Router allowlist: `SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS=spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle SUBSTRATE_SANDBOX_CLASSES=gvisor workspaces/platform/scripts/install-substrate.sh`.
2. Credential grant: in `ate-system/k8s-credential-provider-namespace-policy` set `policies: [{atespace: agent-demo, allowedNamespaces: [agent-demo]}]` (`deploy/kubernetes/actor-grants/namespace-policy.yaml`; `task ate:up` applies it only over the install default, never over other grants), then `kubectl -n ate-system rollout restart deployment/k8s-credential-provider`.

`task up` without `AGENT_RUNTIME=actor` removes the actor objects; `task down` removes both runtimes.
The `microvm` class is not used: Docker runs with `userns-remap` on the reference host, which breaks the microVM asset upload.

## What the agent does for each firing alert

1. Reads `component:default/orders` (annotation `catalog_entity` of the alert): owner, `dependsOn`, runbook link.
2. Reads facts in Prometheus (`PROMETHEUS_URL`), each group only when data comes back: memory of the alerting pod
   (working set now, 2 and 5 min ago, limit, restarts, projected minutes to the limit), `traffic` (requests per
   second now and 10 min ago), `rollout` (age of the latest ReplicaSet in minutes, number of revisions) and
   `dependencies` (error ratio and request rate of each resolved `dependsOn`). Names are put in PromQL only if
   they are plain DNS-style names. The model also gets all runbook links and the list of allowed `targets`.
3. Decides (see the two modes below) and writes its reasoning step by step to ConfigMap
   `incident-<id>-reasoning`, key `reasoning.json` (`diagnosis`, `strategy`, `action`). Each decision step
   says where it comes from: `[policy]` or `[llm <model>, <input>+<output> tokens]`.
4. Submits the chosen WorkflowTemplate. The workflow carries the label from the catalog annotation
   `argoworkflows.argoproj.io/workflow-selector` (`app=orders`, default `app=<name>`) and
   `agent-substrate.io/incident=<id>`. Restarts, scale-out and rollout-undo stop at the suspend step `human-approval`.
   The workflow runs on the chosen target (see the target rule below); the incident id and reasoning ConfigMap stay those of the alerting service.

The same alert (fingerprint and start time) never creates a second workflow. Target namespaces are
limited to `ALLOWED_TARGET_NAMESPACES` (`shop`). The agent never runs kubectl, and its Role grants
nothing in `shop`.

## Two decision modes (`AGENT_MODE`)

| | `policy` (default) | `llm` |
| --- | --- | --- |
| Who decides | Fixed table: `ServiceMemoryLeak` to `diagnose-and-restart`, `ServiceHighErrorRate` and `ServiceCrashLooping` to `rolling-restart` on the alerting service | Amazon Bedrock, Converse API, forced tool call `decide_remediation` |
| Choices | One template per alert | `rolling-restart`, `collect-diagnostics`, `diagnose-and-restart`, `scale-out`, `rollout-undo`, or `none` (escalate), plus an optional `target` |
| Approval level | Fixed by the agent (`TEMPLATES` in `agent.py`) | Same: the model cannot change it |
| On stage | Deterministic | Varies between runs; any error, timeout (20 s), or answer outside the allow-list falls back to `policy`, and the reasoning says so |

Pre-approved WorkflowTemplates (`deploy/kubernetes/remediation`):

| Template | Approval | Steps |
| --- | --- | --- |
| `rolling-restart` | required | `human-approval`, restart, verify |
| `collect-diagnostics` | none (read-only) | pod status, logs, events |
| `diagnose-and-restart` | required | collect-diagnostics, `human-approval`, restart, verify (the order of `workspaces/services/runbooks/memory-leak.md`) |
| `scale-out` | required | `human-approval`, scale from 1 to 3 replicas (ceiling fixed in the template), verify |
| `rollout-undo` | required | collect-diagnostics, `human-approval`, `kubectl rollout undo`, verify |

Scenarios the table cannot solve and the model can (the two templates above are added by the platform workspace):

| Alert | `policy` | `llm` (expected) |
| --- | --- | --- |
| `ServiceMemoryLeak` on `catalog`, memory follows traffic | `diagnose-and-restart` | `scale-out` on `catalog` |
| `ServiceHighErrorRate` on `orders`, `payments` answers 5xx | `rolling-restart` on `orders` | `rolling-restart` on `payments` |
| `ServiceCrashLooping` on `catalog` right after a new revision | `rolling-restart` | `rollout-undo` on `catalog` |

Target rule: the model may add `target`, checked in code. It must be the alerting service or one of its `dependsOn`
resolved in the catalog as a `component` in `ALLOWED_TARGET_NAMESPACES`. Anything else (unknown, other namespace,
unrelated entity) is treated like an answer outside the allow-list: the agent falls back to `policy`, on the
alerting service, with an `LLM unavailable (...)` step. `policy` never takes a target. Approval is never part of the
model's answer.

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
| Running on Agent Substrate | Opt-in (`AGENT_RUNTIME=actor`, gvisor). Default is still a plain Deployment |
