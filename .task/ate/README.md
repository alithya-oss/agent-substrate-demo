# Demo commands (`task ate:*`)

One kind cluster with everything, then the scenario with timings. Run from the repository root:

```bash
task ate:up                 # platform (Substrate, kube-prometheus, Argo, Backstage), services, agent
task ate:run                # real alert, about 1.5 to 3.5 min after the orders pod starts
ALERT=synthetic task ate:run                    # immediate, for a quick check
ALERT=synthetic DECISION=cancel task ate:run    # Cancel path
AGENT_MODE=llm task ate:up                      # agent decides with Amazon Bedrock
ALERT=synthetic WAIT_FOR_LEAK=true task ate:run  # wait for a visible leak first (reproducible llm run)
AGENT_RUNTIME=actor task ate:up                 # agent as a suspended Substrate actor (gvisor), see below
AGENT_RUNTIME=actor ALERT=synthetic task ate:run  # suspends the actor, prints its state before and after the alert
task ate:status             # what runs on the cluster
task ate:reset              # clean state between two runs (DRY_RUN=true to preview)
task ate:down
```

`task run` waits for `ServiceMemoryLeak` to fire, prints the agent reasoning from
`incident-<id>-reasoning`, then clicks **Approve** (or **Cancel**) on the Backstage card of
`orders` in headless Chromium (`.task/ate/card.mjs`, Playwright container) and saves
`card-pending.png` and `card-after.png` to `.task/ate/out/`. `APPROVE_VIA=api` calls the Argo
API directly instead. With `approve` it checks that the workflow succeeded and the orders
pod was replaced.

When the agent picks a read-only template (`collect-diagnostics`, possible in `llm` mode on a
fresh pod with little memory), there is no `human-approval` step: `task ate:run` prints the
choice and the reasoning, waits for the workflow to finish, says nothing is to be approved, and
exits successfully. `WAIT_FOR_LEAK=true` (with `ALERT=synthetic`) first waits until Prometheus
has 2 minutes of samples for the orders pod and a working set of at least `LEAK_MIN_MIB` (80 by
default), so the LLM sees the trend. Over 4 runs on 2026-11-30 it chose `diagnose-and-restart`
every time, with the alert posted 104 to 136 s after the start.

`task ate:scenario -- <load-spike|failing-dependency|bad-rollout>` injects one of the three
fault scenarios (`workspaces/services/scripts/scenario.sh`), waits for the alert and the workflow, and defaults to
`DECISION=cancel`. It was not run on a cluster when this was written (unit tests and `bash -n` only).
With `AGENT_RUNTIME=actor`, `task ate:run` first suspends the actor `agent-demo/alert-receiver`, prints its state
before and after the alert (`SUSPENDED`, then `RUNNING`), and `task ate:reset` leaves it suspended. The rest
(workflow, approval, restart) is unchanged. Actor mode needs two admin decisions on the cluster:
the router allowlist entry (`SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS`) and the credential grant, see
`workspaces/agent/README.md`. `AGENT_RUNTIME=actor task ate:up` applies both, so it works on a new
cluster: `task ate:down`, then `SUBSTRATE_SANDBOX_CLASSES=gvisor AGENT_RUNTIME=actor task ate:up`.
`task ate:run` and `task ate:reset` detect the runtime on the cluster (Deployment `actor-lifecycle` in `agent-demo`)
when `AGENT_RUNTIME` is not set. An actor left `CRASHED` (its worker died, for example after a host reboot)
cannot be suspended or resumed; both commands revert it to its last snapshot first, which leaves it suspended.
Prerequisites: Docker, Go, kind, kubectl, helm, curl, openssl, python3. On a Docker host with
`userns-remap`, set `SUBSTRATE_SANDBOX_CLASSES=gvisor` (the microVM asset upload of
`ate-setup` fails there).

## Result of a full run (kind, 16 CPU, 31 GiB, 2026-11-30)

- `task up` with `SUBSTRATE_SANDBOX_CLASSES=gvisor` and the image of `workspaces/backstage/`: all smoke
  tests pass (`substrate`, `monitoring`, `argo`, `rbac`, `backstage`). The `backstage` test
  reads `component:default/orders` with the agent token.
- `task run` (real alert, card): alert firing at 191 s, workflow suspended at
  `human-approval` 1 s later. The reasoning says `Catalog (backstage)`: the agent read the
  real catalog. Approve clicked on the card; the DAG shows `human-approval` resumed by
  `system:serviceaccount:remediation:backstage`, then `restart` and `verify` `Succeeded`.
  Orders pod replaced at 246 s. The Backstage log has the audit event
  `remediation-decision` (actor `user:development/guest`).
- Cancel on the card (synthetic alert): workflow `Failed` (stopped), orders untouched.

The alert time depends on how long the orders pod has already been running (leak of
512 KiB/s, alert at 60% of 128Mi for 1 min).

## Limits

- The agent is a Deployment, not an actor on Agent Substrate. Its diagnosis is a fixed
  policy table (see `workspaces/agent/README.md`).
- Guest sign-in: local demo only (see `workspaces/platform/README.md`).
