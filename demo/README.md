# Demo rehearsal

One kind cluster with everything, then the scenario with timings.

```bash
task up                 # platform (Substrate, kube-prometheus, Argo, Backstage), services, agent
task run                # real alert, about 2.5 to 3.5 min after the orders pod starts
ALERT=synthetic task run                    # immediate, for a quick check
ALERT=synthetic DECISION=cancel task run    # Cancel path
task down
```

`task run` waits for `ServiceMemoryLeak` to fire, prints the agent reasoning from
`incident-<id>-reasoning`, then clicks **Approve** (or **Cancel**) on the Backstage card of
`orders` in headless Chromium (`demo/card.mjs`, Playwright container) and saves
`card-pending.png` and `card-after.png` to `demo/out/`. `APPROVE_VIA=api` calls the Argo
API directly instead. With `approve` it checks that the workflow succeeded and the orders
pod was replaced.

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
