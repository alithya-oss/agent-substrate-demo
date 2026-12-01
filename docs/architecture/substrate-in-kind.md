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
   On a Docker host that runs with `userns-remap`, the upload of the microVM
   assets fails (`docker run --network container:<node>` is rejected). Set
   `SUBSTRATE_SANDBOX_CLASSES=gvisor` there.
4. **Smoke test.** `ate-setup deploy demo counter` deploys the `counter` sample
   of the quickstart, and `go install ./cmd/kubectl-ate` installs the `kubectl-ate`
   plugin.

`task platform:test` then checks that every Deployment of `ate-system` is
`Available`.

Requirements: Docker, Go, `kubectl`, `kind` and `git`. Without `substrate` in
`STACK` (for example `STACK="monitoring argo"` in CI), the platform creates a
plain kind cluster from `workspaces/platform/config/kind.yaml` and needs no Go.

## Where the remediation agent stands

The agent is **not** an actor on Agent Substrate. It is a plain Deployment
(`alert-receiver` in `agent-demo`). Agent Substrate v1.0.1 manages the
lifecycle of actors (create, suspend, resume, routing). Its API (`api/ateapi`)
and its CRDs expose no reasoning, transcript or incident object.

The demo bridges that gap on its own:

- the agent writes one ConfigMap per incident, `incident-<id>-reasoning`, in
  `remediation` (key `reasoning.json`);
- the Backstage card reads that ConfigMap with the `backstage` ServiceAccount.

The agent reaches Amazon Bedrock (`llm` mode only) by plain HTTPS from its own
Deployment, with the key of Secret `agent-demo/bedrock-credentials`. The
substrate is not involved in that call either.

Moving the agent onto the substrate is a possible next step and is not part of
this demo. The diagram shows the agent next to `ate-system` with no link to it
for that reason.

## Related

- [Lab architecture](lab-architecture.md): the other namespaces of the cluster.
- `.task/ate/README.md`: result of a full run and its limits.
