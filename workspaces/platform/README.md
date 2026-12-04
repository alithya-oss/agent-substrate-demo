# Platform workspace

kind cluster with Agent Substrate, MetalLB, kube-prometheus-stack, Argo Workflows and Backstage.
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
| kube-prometheus-stack | Helm, values in `deploy/kubernetes/config/` | `monitoring` |
| Argo Workflows | Helm, workflows run in `remediation` | `argo`, `remediation` |
| Backstage | Official Helm chart running the demo image of `workspaces/backstage/` (agent card, LikeC4 TechDocs, demo catalog). `install-backstage.sh` builds it and loads it into kind. Set `BACKSTAGE_IMAGE_REPOSITORY` and `BACKSTAGE_IMAGE_TAG` to use a prebuilt image instead. | `backstage` |
| MetalLB | `scripts/install-metallb.sh` runs the `kind-metallb` scripts of the repository (`.task/kind-metallb`): pools from the kind Docker network. | `metallb-system` |

Optional install variables of `install-substrate.sh`:

- `SUBSTRATE_SANDBOX_CLASSES`: sandbox classes to install (empty = `gvisor,microvm`). Use `gvisor` where Docker runs with `userns-remap`.
- `SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS`: comma-separated SPIFFE IDs added to the `atenet-router` ingress allowlist (default: only `atenet-client`). The agent actor mode needs `spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle`; changing it restarts `atenet-router`.

## LoadBalancer addresses

With `metallb` in `STACK` (the default), Prometheus, Argo Workflows and Backstage are
`LoadBalancer` Services with a fixed address in the `kind-fixed` pool (`x.y.255.200-209`,
never assigned automatically), where `x.y` is the prefix of the kind Docker network:

| Service | Address | Offset variable | Static NodePort |
| --- | --- | --- | --- |
| Prometheus | `http://x.y.255.201:9090` | `PROMETHEUS_LB_OFFSET` | `32090` (`PROMETHEUS_NODE_PORT`) |
| Argo Workflows server | `http://x.y.255.202:2746` | `ARGO_LB_OFFSET` | `32046` (`ARGO_NODE_PORT`) |
| Backstage | `http://x.y.255.203:7007` | `BACKSTAGE_LB_OFFSET` | `32007` (`BACKSTAGE_NODE_PORT`) |

The NodePorts answer on the kind node address (`docker inspect` the control-plane container).
Backstage sets its NodePort through the chart (`service.nodePorts.backend`); the Prometheus
and Argo charts only template `nodePort` for `type: NodePort`, so the install scripts patch
those two Services after Helm.

`task kind-metallb:status` lists them. The addresses are reachable from the Docker host
(WSL2) only. Without MetalLB (for instance `STACK="monitoring argo"` in CI) the Services stay
`ClusterIP`; use `kubectl port-forward`.

Backstage `app.baseUrl` and `backend.baseUrl` point at the static NodePort,
`http://localhost:32007` (set `BACKSTAGE_BASE_URL` to change it), through ConfigMap
`backstage/backstage-demo-urls` (`APP_CONFIG_*` variables). Without MetalLB they stay
`http://localhost:7007`. Both share an origin, so the frontend also works from another origin
(the LoadBalancer address, a port-forward): it replaces them with the origin of the page.

## Remediation contract

Pre-approved WorkflowTemplates in `remediation` (`deploy/kubernetes/remediation`):

- `rolling-restart` (`namespace`, `deployment`, `approval=required|none`). With `required`, a suspend step named `human-approval` waits for a human. The Backstage buttons resume or stop that node.
- `collect-diagnostics` (`namespace`, `deployment`): read-only pod status, logs and events.
- `scale-out` (`namespace`, `deployment`, `approval=required`): `human-approval`, then `kubectl scale --current-replicas=1 --replicas=3`, then verify. The ceiling of 3 replicas is fixed in the template and it never scales in.
- `rollout-undo` (`namespace`, `deployment`, `approval=required`): `collect-diagnostics`, `human-approval`, `kubectl rollout undo`, then verify.

Every workflow the agent submits must carry the label targeted by the Backstage annotation `argoworkflows.argoproj.io/workflow-selector` (for example `app=orders`). Critical actions keep the `human-approval` suspend step.

The `remediator` ServiceAccount can only get/list/patch Deployments, and read pods, logs and events in `shop`. The agent submits workflows. It has no direct kubectl access.

Alertmanager sends alerts that carry a `remediation` label to
`http://alert-receiver.agent-demo.svc.cluster.local:8080/alert` (Alertmanager v4 webhook payload). That receiver belongs to the agent and is not deployed here.

## Identities (namespace `remediation`)

| ServiceAccount | Can | Cannot |
| --- | --- | --- |
| `backstage` (token in Secret `backstage-token`, sent to the Argo server) | get/list/watch workflows, update/patch workflows (Argo resume and stop), read ConfigMaps, pods and logs | create or delete workflows, write ConfigMaps, read Secrets, anything outside `remediation` |
| `agent-demo/agent` (pod in `agent-demo`) | get WorkflowTemplates, create/get/list workflows, write ConfigMaps | anything in `shop` |
| `remediator` (runs the workflow pods) | patch Deployments, get/update `deployments/scale` and read pods/logs/events in `shop` | anything else |

Outside `remediation`: `backstage/backstage` is the ServiceAccount of the Backstage pod
(`workspaces/backstage/deploy/kubernetes/rbac-kubernetes.yaml`, applied by `install-backstage.sh`). The
Kubernetes plugin uses its in-cluster token to read pods, logs, Services, ConfigMaps and
workloads in `shop`, read-only. The agent workspace grants it the same read-only access in
`agent-demo` (`workspaces/agent/deploy/kubernetes/backstage-rbac.yaml`). It cannot read Secrets or anything
outside these two namespaces. The demo services, the agent and its actor-mode components carry
the label `backstage.io/kubernetes-id: <name>` that the entity annotation of the same name selects.

Kubernetes RBAC cannot separate Argo `resume` and `stop` from other workflow updates (`retry`, `terminate`, `set`), so `backstage` holds `update` and `patch` on workflows. It cannot submit or delete.

**Accepted risk (demo):** with `update`/`patch`, a holder of the `backstage` token can also `retry`, `terminate` or `set` workflows in `remediation`. This was accepted for the local demo. For production, put an authorizing proxy (or the Backstage backend permission `agent.remediation.approve`) in front of the Argo API and use short-lived tokens.

The Argo server runs with `--auth-mode=server --auth-mode=client`. A call with a bearer token uses
that token (client mode), so the Backstage card keeps the RBAC above. A call without a token, such as
the Argo UI, runs as the server ServiceAccount `argo/argo-workflows-server` (server mode): no login
page, as in the Argo tutorials.

**Accepted risk (demo):** in server mode, anyone who reaches the Argo server acts as
`argo-workflows-server`, which can create, update and delete workflows and templates in every
namespace, delete pods and read Secrets. They can also resume the `human-approval` step
without Backstage. The server is reachable only from the Docker host (LoadBalancer and NodePort on
the kind network, and any local proxy to them). For anything shared, keep `authModes: [client]`
or use SSO.

## Agent reasoning (source of the Backstage card)

Agent Substrate (v1.0.1) manages actor lifecycle (create, suspend, resume, routing). Its API (`api/ateapi`) and CRDs expose no reasoning, transcript or incident object. The agent therefore writes one ConfigMap per incident, in `remediation`:

- name `incident-<id>-reasoning`
- labels `agent-substrate.io/incident=<id>` and `app=<service>`
- data key `reasoning.json`: `[{"at": "<RFC 3339>", "step": "diagnosis|strategy|action", "text": "..."}]`

The agent updates the same ConfigMap as it reasons. Backstage reads it with the `backstage` identity.

## Backstage image

`install-backstage.sh` builds `workspaces/backstage/containers/backstage/Dockerfile` locally and loads it into kind by default, which works offline. To use the published image instead:

```bash
BACKSTAGE_IMAGE_REGISTRY=ghcr.io \
BACKSTAGE_IMAGE_REPOSITORY=alithya-oss/agent-substrate-demo/backstage \
BACKSTAGE_IMAGE_TAG=latest \
STACK=backstage task up
```

The script pulls the image on the host and loads it into kind. If the host cannot pull it, the nodes pull it themselves.

### Publishing

`.github/workflows/backstage-image.yml` builds `linux/amd64` and `linux/arm64` on native runners and scans each image with Trivy. The job fails on CRITICAL CVEs that have a fix. On a push to `main` or a `v*` tag, it also pushes to `ghcr.io/alithya-oss/agent-substrate-demo/backstage` with provenance (`mode=max`) and an SBOM, then creates the multi-arch index. Pull requests build and scan only.

| Trigger | Tags |
| --- | --- |
| push to `main` | full commit SHA, `latest` |
| tag `v1.2.3` | full commit SHA, `v1.2.3` |

To publish a release: `git tag v1.2.3 && git push origin v1.2.3`. The workflow uses `GITHUB_TOKEN` with `packages: write`, so no secret is stored in the repository.

### Making the GHCR package readable by the cluster

The first publication creates the package as **private**. Pick one of these options:

- **Public package** (simplest for the demo): on GitHub, go to the organization, then *Packages*, `agent-substrate-demo/backstage`, *Package settings*, *Change visibility*, *Public*. Anyone can then pull it.
- **Private package, pulled on the host:** run `docker login ghcr.io -u <user>` on the host with a token that has `read:packages`. `install-backstage.sh` pulls on the host and loads the image into kind, so the cluster needs no credential.
- **Private package, pulled by the nodes:** create the Secret yourself, outside the repository, with `kubectl -n backstage create secret docker-registry ghcr-pull --docker-server=ghcr.io --docker-username=<user> --docker-password=<token with read:packages>`. Then add `--set 'global.imagePullSecrets[0]=ghcr-pull'` to the Helm install.

Verify the provenance and the SBOM of a published image with `docker buildx imagetools inspect ghcr.io/alithya-oss/agent-substrate-demo/backstage:latest --format '{{json .Provenance}}'` (use `.SBOM` for the SBOM).

## Backstage secrets

`install-backstage.sh` creates Secret `backstage/backstage-demo-tokens`, never written to the repository:

- `ARGO_WORKFLOWS_TOKEN`: copy of the `backstage` ServiceAccount token (`remediation/backstage-token`).
- `AGENT_CATALOG_TOKEN`: random static token (`openssl rand`), kept across reinstalls, restricted to `catalog.entity.read`. `task ate:up` copies it into `agent-demo/catalog-token` as the agent `CATALOG_TOKEN`, with `CATALOG_URL=http://backstage.backstage.svc.cluster.local:7007`.

## Demo-only settings

- **Guest sign-in** (`auth.providers.guest.dangerouslyAllowOutsideDevelopment`): anyone who reaches Backstage signs in as guest and can press Approve. Local kind demo only, never on a shared or exposed cluster.
- Grafana admin password and the long-lived `backstage-token` Secret are for local kind only.
