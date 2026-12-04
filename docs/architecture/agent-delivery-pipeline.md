# Agent delivery pipeline

```likec4-view project=agent-substrate-demo
agent-delivery-pipeline
```

The agent is delivered to the kind cluster by `task agent:up`
(`workspaces/agent/scripts/up.sh`). The image is built locally and loaded into
the nodes: there is no registry push for the agent, unlike the Backstage image
that `.github/workflows/backstage-image.yml` publishes to GHCR.

## Checks before delivery

| Where | What |
| --- | --- |
| Prek (commit) | ShellCheck, Hadolint, yamllint, gitleaks, markdownlint and the generic hooks of `.pre-commit-config.yaml`. The `prek` workflow runs the same hooks on pull requests. |
| `task agent:unit` | Unit tests of `workspaces/agent/app`, without a cluster. |
| Workflow `agent`, job `lint-and-unit` | ShellCheck on `workspaces/agent/scripts`, Hadolint on `workspaces/agent/containers/agent/Dockerfile`, unit tests. |
| Workflow `agent`, job `e2e` | On a kind cluster: `STACK="argo"` platform (Argo Workflows and the remediation RBAC), `task agent:up`, then `task agent:test`. |

The workflow runs when `workspaces/agent/**`,
`workspaces/platform/deploy/kubernetes/remediation/**` or the workflow file changes.

## Steps of `task agent:up`

1. **Build.** `docker build -f workspaces/agent/containers/agent/Dockerfile` from the repository
   root, with the build arguments `VCS_REF` (commit) and `BUILD_DATE`. The image
   `alert-receiver-agent:dev` is based on `python:3.13-alpine` pinned by digest,
   runs as user `10001`, has a `HEALTHCHECK` on `/healthz` and carries OCI
   labels.
2. **Load.** `kind load docker-image` puts the image on every node. When the
   kind CLI is older than the one that created the cluster (Agent Substrate pins
   its own kind), the script imports it with `ctr` on each node instead. The
   Deployment uses `imagePullPolicy: IfNotPresent`, so the cluster never pulls it.
   With `AGENT_RUNTIME=actor`, the script also pushes the image to the local
   registry (`localhost:5001/alert-receiver-agent:dev`), because an actor
   template needs an image digest (`name@sha256:...`) the workers can pull.
   The relay and the API server proxy have their own images (`actor-lifecycle`,
   `actor-kube-apiserver-proxy`, TypeScript on Bun), built and loaded into kind
   by `scripts/up-actor.sh`.
3. **Apply.** `kubectl apply -k workspaces/agent/deploy/kubernetes` creates the `agent-demo`
   namespace (Pod Security `restricted`), the `agent` ServiceAccount, the
   Deployment, the Service and a NetworkPolicy that accepts traffic from
   `monitoring` only. The container runs as non-root, with a read-only root
   filesystem, no capabilities and a 128Mi memory limit.
4. **Configure.** The script creates or updates:
   - ConfigMap `catalog-fallback` (the `catalog-info.yaml` of `workspaces/services`);
   - ConfigMap `catalog-source` and Secret `catalog-token`, only when
     `CATALOG_URL` (and `CATALOG_TOKEN`) are set, to read the real Backstage
     catalog;
   - ConfigMap `agent-mode`, from `AGENT_MODE` (`policy` by default, or `llm`);
   - Secret `bedrock-credentials` in `llm` mode, from `BEDROCK_ENV_FILE`. In
     `policy` mode the script deletes it.
5. **Roll out.** `kubectl rollout restart` then `rollout status` (120 s
   timeout), so the pod picks up the new image and configuration.
6. **Verify.** `task agent:test` posts a synthetic Alertmanager payload and
   checks the reasoning ConfigMap and the submitted workflow.

## What the platform provides

The agent needs the platform first. `workspaces/platform/deploy/kubernetes/remediation/rbac-agent.yaml`
grants the `agent` ServiceAccount of `agent-demo` its Role in `remediation`:
read WorkflowTemplates, create and read workflows, write ConfigMaps. It has no
permission in `shop`. The whole cluster, agent included, comes up with
`task ate:up`.

## Related

- [Lab architecture](lab-architecture.md): where `agent-demo` stands in the cluster.
- [Configure the agent LLM with Amazon Bedrock](../guides/bedrock-llm.md): the `llm` mode.
- `workspaces/agent/README.md`: what the agent does for each alert.
