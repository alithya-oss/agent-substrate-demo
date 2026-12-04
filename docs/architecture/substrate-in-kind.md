# Agent Substrate in the kind cluster

```likec4-view project=agent-substrate-demo
substrate-in-kind
```

Agent Substrate is installed by `workspaces/platform/scripts/install-substrate.sh`.
The script follows the
[quickstart](https://github.com/agent-substrate/substrate/blob/main/docs/get-started/quickstart.md)
of the substrate repository at the release `SUBSTRATE_REF` (default `v1.0.1`),
checked out in `~/.cache/agent-substrate-demo/substrate`.

## What the installation does

1. **Cluster.** If the kind cluster `agent-substrate-demo` does not exist, the
   script runs `hack/create-kind-cluster.sh` of the substrate repository, which
   creates the cluster and a local registry. An existing cluster is kept: that
   script deletes a cluster of the same name, so it is never run on one.
2. **Control plane.** `go run ./cmd/ate-setup deploy ate-system` deploys the
   control plane, PostgreSQL and the snapshot storage in the `ate-system`
   namespace, with the credential provider `k8s.io` and the ingress allowed for
   `spiffe://cluster.local/ns/ate-system/sa/atenet-client`.
3. **Sandbox classes.** By default `ate-setup` installs `gvisor` and `microvm`.
   On a Docker host that runs with `userns-remap` (the reference host), the
   upload of the microVM assets fails (`docker run --network container:<node>`
   is rejected), so only `gvisor` is installed there. Set
   `SUBSTRATE_SANDBOX_CLASSES=gvisor` on such a host.
4. **Smoke test.** `ate-setup deploy demo counter` deploys the `counter` sample
   of the quickstart, and `go install ./cmd/kubectl-ate` installs the `kubectl-ate`
   plugin.

`task platform:test` then checks that every Deployment of `ate-system` is
`Available`.

Requirements: Docker, Go, `kubectl`, `kind` and `git`. Without `substrate` in
`STACK` (for example `STACK="monitoring argo"` in CI), the platform creates a
plain kind cluster from `workspaces/platform/deploy/kubernetes/config/kind.yaml` and needs no Go.

## Where the remediation agent stands

By default the agent is **not** an actor on Agent Substrate. It is a plain
Deployment (`alert-receiver` in `agent-demo`). Actor mode is opt-in:
`AGENT_RUNTIME=actor task agent:up` runs the same image as actor
`agent-demo/alert-receiver` in the sandbox class `gvisor`, on the worker pool
`agent` of namespace `agent-actors`. `task agent:up` without the variable
removes the actor objects.

Agent Substrate v1.0.1 manages the lifecycle of actors (create, suspend,
resume, routing). Its API (`api/ateapi`) and its CRDs expose no reasoning,
transcript or incident object. The demo bridges that gap on its own: the agent
writes one ConfigMap per incident, `incident-<id>-reasoning`, in `remediation`
(key `reasoning.json`), and the Backstage card reads it with the `backstage`
ServiceAccount.

In actor mode:

- **Wake.** Alertmanager cannot do mTLS or set the `ate-target-actor` header, so
  Service `alert-receiver` (same name and port) now fronts the Deployment
  `actor-lifecycle`. The relay calls `atenet-router` over mTLS and sets the header
  from its own configuration, never from the caller. The router allowlist
  contains `spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle`
  (`SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS`). A real alert woke the suspended actor
  2 s after it fired.
- **Egress.** The actor reaches Prometheus and Backstage through
  `atenet-egress` with an egress policy. The gateway injects the Backstage token
  from Secret `catalog-token`, and in `llm` mode the Bedrock key from Secret
  `bedrock-credentials`. Neither is in the template or in the actor. This needs
  a grant for atespace `agent-demo` in
  `ate-system/k8s-credential-provider-namespace-policy`.
- **Kubernetes API.** The sandbox has no ServiceAccount token, and the gateway
  cannot validate the API server certificate. The actor calls
  `actor-kube-apiserver-proxy`, which allows only ConfigMaps, Workflows and
  WorkflowTemplates of `remediation` and adds the `agent` ServiceAccount token.
  RBAC is unchanged.

Verified on the reference host: the unit tests, the actor flow in `policy` mode
(`task agent:test`, `task ate:run` with approval by API and from the Backstage
card), a real alert, the Bedrock call through the gateway in `llm` mode, and the
Deployment flow before and after.

Idle suspend: Agent Substrate v1.0.1 has no idle suspend of its own; nothing
calls the worker-side `RequestActorSuspend`. The relay does it: 10 minutes
(`IDLE_SUSPEND_SECONDS=600`) after the last alert it calls `SuspendActor` on
`api.ate-system.svc:443` over gRPC with its pod certificate. For that, namespace
`agent-demo` carries `ate.dev/api-access=true`, and the access policy of
atespace `agent-demo` makes the relay `editor`, the smallest role that may
suspend. That role also allows creating, changing and deleting actors,
templates and egress policies of `agent-demo`. Verified with a 60 s delay: two
alerts in a row, each followed by a suspend 75 to 80 s later, and the second
alert woke the actor suspended by the relay.

Not verified or not done:

- the full approval path in `llm` mode inside the actor: the model escalated on
  the synthetic alert;
- the class `microvm`: it is not installed here. Docker runs with
  `userns-remap`, which makes the upload of the microVM assets fail (`runc create
  failed: user namespaces enabled, but both namespace path and non-matching
  mapping specified`). The Kata runtime of the host is not used by the
  substrate, which ships its own. The class is set only in the `WorkerPool`;
- a failing `actor-kube-apiserver-proxy` (unit tested only) and several relay replicas
  (each replica would track its own alerts and suspend on its own);
- the idle suspend with the default 10 minutes on a full `task ate:run`.

## Related

- [Lab architecture](lab-architecture.md): the other namespaces of the cluster.
- `.task/ate/README.md`: result of a full run and its limits.
