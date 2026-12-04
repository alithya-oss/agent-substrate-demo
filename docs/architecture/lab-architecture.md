# Lab architecture

```likec4-view project=agent-substrate-demo
lab-architecture
```

The whole demo runs on one Docker host (Linux or WSL2) and one kind cluster
named `agent-substrate-demo`. The diagram shows the tools on the host, the
namespaces of the cluster and the flows of one incident.

## Docker host

| Element | Role |
| --- | --- |
| Task | Entry point (`Taskfile.yml`). `task ate:up`, `ate:run` and `ate:down` run the whole demo. The `platform:`, `services:`, `agent:`, `backstage:` and `aws:` namespaces run one workspace each. |
| Docker and kind CLI | Build the images of `workspaces/*/containers/` and `containers/techdocs-build` and load them into every node (`kind load docker-image`, with a `ctr import` fallback when the kind CLI is older than the one that created the cluster). |
| Playwright container | Used by `task ate:run`: headless Chromium opens the Backstage card of `orders`, clicks **Approve** or **Cancel** and saves `card-pending.png` and `card-after.png`. |
| `bedrock.env` | `~/.config/agent-substrate-demo/bedrock.env` (mode 600, outside the repository). `task agent:up` turns it into Secret `agent-demo/bedrock-credentials`. Only used by the `llm` mode of the agent. |

The MetalLB LoadBalancer addresses and the NodePorts of the cluster are
reachable from this host only.

## Namespaces of the kind cluster

| Namespace | Content | Installed by |
| --- | --- | --- |
| `ate-system` | Agent Substrate (see [Agent Substrate in kind](substrate-in-kind.md)) | `workspaces/platform/scripts/install-substrate.sh` |
| `metallb-system` | MetalLB, pool `kind-fixed` (`x.y.255.200-209`): Prometheus `.201`, Argo server `.202`, Backstage `.203` | `install-metallb.sh` |
| `monitoring` | kube-prometheus-stack: Prometheus (`kps-prometheus`, port 9090) and Alertmanager | `install-monitoring.sh` |
| `argo` | Argo Workflows server (port 2746) and workflow controller, which runs workflows in `remediation` only | `install-argo.sh` |
| `remediation` | The three pre-approved WorkflowTemplates, one Workflow per incident, the `incident-<id>-reasoning` ConfigMaps, ServiceAccounts `backstage`, `remediator` and the RBAC of `agent` | `install-argo.sh` and `workspaces/platform/deploy/kubernetes/remediation` |
| `backstage` | Backstage (official Helm chart, demo image of `workspaces/backstage`, port 7007, NodePort 32007) | `install-backstage.sh` |
| `shop` | `catalog`, `payments` and `orders` (leaks memory on purpose, 128Mi limit), a PodMonitor and the PrometheusRule `ServiceMemoryLeak`, `ServiceHighErrorRate`, `ServiceCrashLooping` | `workspaces/services` |
| `agent-demo` | The agent (`alert-receiver` Deployment, or actor mode: `actor-lifecycle`, `actor-kube-apiserver-proxy` and the actor), Secret `bedrock-credentials` (`llm` mode only), Pod Security `restricted` | `workspaces/agent` |
| `agent-actors` | Worker pool `agent` (class `gvisor`) of the actor mode, no Pod Security label because workers need `SYS_ADMIN` | `workspaces/agent/scripts/up-actor.sh` |

`STACK` selects the components of the platform (default
`substrate metallb monitoring argo backstage`), so each workspace can be
installed and tested on its own. Without MetalLB the Services stay
`ClusterIP`; use `kubectl port-forward`.

## Flow of one incident

1. Prometheus scrapes the `shop` pods and fires `ServiceMemoryLeak` when a
   container uses more than 60% of its memory limit for one minute.
2. Alertmanager routes alerts that carry a `remediation` label to the agent:
   `POST http://alert-receiver.agent-demo.svc.cluster.local:8080/alert`. The
   NetworkPolicy of `agent-demo` accepts traffic from `monitoring` only. In
   actor mode the Service fronts `actor-lifecycle`, which wakes the actor through
   `atenet-router`; the actor's calls to Prometheus, Backstage and the
   Kubernetes API (through `actor-kube-apiserver-proxy`) go through `atenet-egress`.
3. The agent reads the memory trend in Prometheus and the component
   `component:default/orders` in the Backstage catalog (owner, dependencies,
   runbook). Without `CATALOG_URL` it reads `catalog-info.yaml` from a
   ConfigMap.
4. It decides, writes its reasoning to a ConfigMap in `remediation` and submits
   a pre-approved WorkflowTemplate. In `llm` mode the decision is a Converse
   call to Amazon Bedrock (outside the cluster, `ca-central-1`, forced tool
   `decide_remediation`, 20 s timeout), validated against the allow-list of
   templates. On any error the policy table decides.
5. Argo Workflows runs the steps with the `remediator` ServiceAccount, which
   can only patch Deployments and read pods, logs and events in `shop`.
6. Backstage reads the reasoning and the workflow DAG. **Approve** resumes the
   `human-approval` step, **Cancel** stops the workflow.

## Who can do what

| Identity | Can | Cannot |
| --- | --- | --- |
| `agent-demo/agent` | Read WorkflowTemplates, create and read workflows, write ConfigMaps in `remediation` | Do anything in `shop`. The agent never runs `kubectl`. |
| `remediation/remediator` | Patch Deployments and read pods, logs and events in `shop` | Anything else |
| `remediation/backstage` | Read workflows, update and patch them (resume, stop), read ConfigMaps, pods and logs | Create or delete workflows |
| `backstage/backstage` | Read pods, logs, Services, ConfigMaps and workloads in `shop` and `agent-demo` | Read Secrets or anything outside `shop` and `agent-demo` |

Kubernetes RBAC cannot separate Argo `resume` and `stop` from the other
workflow updates, so the `backstage` ServiceAccount can also `retry`,
`terminate` or `set` workflows. The demo accepts this risk. The Argo server also
accepts calls without a token as `argo-workflows-server`, and Backstage signs
everyone in as guest: this lab must stay on a local, unshared cluster. See
`workspaces/platform/README.md`.
