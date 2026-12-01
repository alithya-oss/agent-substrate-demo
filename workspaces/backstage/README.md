# Backstage workspace

Backstage app of the demo (new frontend system, Node 24), with:

- `plugins/agent-remediation`: entity card with the agent reasoning, the Argo
  Workflow DAG and **Approve / Cancel** when the workflow waits on its
  `human-approval` step.
- `plugins/agent-remediation-backend`: reads the reasoning and the workflows,
  resumes or stops the workflow.
- `packages/app/src/modules/likec4`: LikeC4 views in TechDocs, see
  [techdocs-likec4/README.md](techdocs-likec4/README.md).

## Run and test

```sh
task install   # yarn install --immutable
task test      # unit tests (CI=true yarn test)
task tsc lint
task e2e       # the card in the real app, against e2e/fake-argo.mjs
task start     # http://localhost:3000 (card disabled without agentRemediation config)
task image     # docker build -f containers/backstage/Dockerfile . from the repository root
```

`task e2e` starts the app with `e2e/app-config.e2e.yaml`, opens
`component:default/orders` in headless Chromium, checks the reasoning and the
DAG, clicks **Approve** and checks that the fake Argo server received exactly
one `resume` of `human-approval` and no submit or delete. Screenshots go to
`e2e/out/`.

## How the card works

| What | Where it comes from |
|---|---|
| Entities with the card | `argoworkflows.argoproj.io/workflow-selector` annotation (`app=orders`) |
| Agent reasoning | ConfigMap `incident-<id>-reasoning`, key `reasoning.json`, namespace `remediation`, labels `agent-substrate.io/incident` and `app` |
| DAG | Argo Workflows server, workflows of `remediation` labelled `agent-substrate.io/incident` and the selector |
| Approve | `PUT /api/v1/workflows/remediation/<name>/resume`, `nodeFieldSelector: displayName=human-approval` |
| Cancel | `PUT /api/v1/workflows/remediation/<name>/stop` |

The card polls every 3 s while the workflow is pending or running.

Calls to Argo and Kubernetes use the token of the `backstage` ServiceAccount
(Secret `backstage-token` in `remediation`); the Argo server runs with
`--auth-mode=client`, so the RBAC of `workspaces/platform/manifests/remediation/rbac-backstage.yaml`
applies. The browser never talks to Argo.

The backend checks, for each decision:

1. the user is signed in, and can read the entity in the catalog;
2. the permission `agent-remediation.approve` (the demo uses the allow-all policy);
3. the incident id format, and that a workflow of that incident and of that
   entity's selector waits on `human-approval` (otherwise 404 or 409).

Each decision is an audit event (`agent-remediation.remediation-decision`).
The Kubernetes RBAC cannot tell `resume` and `stop` from other updates of a
workflow: see "Accepted risk (demo)" in `workspaces/platform/README.md`.

### Argo Workflows tab

The community Argo Workflows plugin reads the workflow namespace from
`backstage.io/kubernetes-namespace`, which is `shop` on `orders` (for the
Kubernetes plugin). The demo does not use that tab: the card reads
`remediation` from its configuration.

## Configuration

```yaml
agentRemediation:
  namespace: remediation            # default
  argoWorkflows:
    baseUrl: ${ARGO_WORKFLOWS_URL}
    token: ${ARGO_WORKFLOWS_TOKEN}
  kubernetes:
    baseUrl: https://kubernetes.default.svc   # default; token defaults to the Argo one
```

## Image and cluster

`containers/backstage/Dockerfile` (context: repository root) builds the app on `node:24-trixie-slim`
and adds what TechDocs needs to generate docs in the container: mkdocs,
`mkdocs-techdocs-core`, `mkdocs-likec4`, the `likec4` CLI and graphviz. It
ships the demo catalog (`workspaces/services/catalog-info.yaml`, the documentation entity).

Environment of the container:

| Variable | Value in the cluster |
|---|---|
| `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_USER`, `POSTGRES_PASSWORD` | set by the Backstage chart |
| `ARGO_WORKFLOWS_URL` | URL of the Argo Workflows server service |
| `ARGO_WORKFLOWS_TOKEN` | `token` of Secret `remediation/backstage-token` |
| `NODE_EXTRA_CA_CERTS` | `/var/run/secrets/kubernetes.io/serviceaccount/ca.crt` |
| `AGENT_CATALOG_TOKEN` | static token of the agent (below), 8 characters or more |

### Catalog access for the agent

`app-config.production.yaml` declares a static token, restricted to
`catalog.entity.read`:

```sh
CATALOG_URL=http://<backstage service>.<namespace>.svc.cluster.local:7007
CATALOG_TOKEN=<same value as AGENT_CATALOG_TOKEN>
```

The agent calls `GET $CATALOG_URL/api/catalog/entities/by-name/component/default/orders`
with `Authorization: Bearer $CATALOG_TOKEN`.

## Limits

- Guest sign-in, also in production mode: local demo only.
- The reasoning is what the agent writes in the ConfigMap; the card does not
  judge it.
- Not tested yet on the kind cluster of the platform workspace: tested in the
  app with `e2e/fake-argo.mjs`, and the image with Postgres and the fake server.
