# Agent workspace

`alert-receiver` (namespace `agent-demo`, Service port 8080, route `POST /alert`) receives
Alertmanager webhooks and runs the remediation agent. It needs the platform cluster
(Argo Workflows and the `remediation` RBAC); `STACK=argo task up` in `platform/` is enough.

```bash
task unit    # unit tests, no cluster
task up      # build image, kind load, deploy
task test    # synthetic Alertmanager payload, checks ConfigMap and workflow
task down
```

Optional real catalog: `CATALOG_URL=http://backstage.backstage.svc:7007 CATALOG_TOKEN=<static backend token> task up`.

## What the agent does for each firing alert

1. Reads `component:default/orders` (annotation `catalog_entity` of the alert): owner, `dependsOn`, runbook link.
2. Writes its reasoning step by step to ConfigMap `incident-<id>-reasoning`, key `reasoning.json` (`diagnosis`, `strategy`, `action`).
3. Submits `rolling-restart` with `approval=required`. The workflow carries the label from the
   catalog annotation `argoworkflows.argoproj.io/workflow-selector` (`app=orders`, default `app=<name>`) and
   `agent-substrate.io/incident=<id>`. It stops at the suspend step `human-approval`.

The same alert (fingerprint and start time) never creates a second workflow. Target namespaces are
limited to `ALLOWED_TARGET_NAMESPACES` (`shop`), and only policy-listed templates can be submitted.
The agent never runs kubectl, and its Role grants nothing in `shop`.

## Real and simulated

| Part | Status |
| --- | --- |
| Prometheus rule, Alertmanager route, webhook call | Real (verified on kind: alert fired, receiver created the workflow) |
| Argo workflow submission, label, suspend at `human-approval` | Real |
| Reasoning ConfigMap | Real (Agent Substrate v1.0.1 has no reasoning API) |
| Catalog read | Real when `CATALOG_URL` is set. Otherwise simulated from `services/catalog-info.yaml` (`catalog-fallback` ConfigMap); the reasoning states `Catalog (file)` or `Catalog (backstage)` |
| Diagnosis and strategy | Simulated: a fixed policy table (`ServiceMemoryLeak` to `rolling-restart`), no LLM |
| Running on Agent Substrate | Not done. The agent is a plain Deployment, not an actor on the substrate. Packaging it as an actor needs a template and image for the substrate runtime |
