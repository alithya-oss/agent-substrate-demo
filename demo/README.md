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
`incident-<id>-reasoning`, then approves (Argo `resume` of `human-approval`) or cancels
(`stop`) with the `backstage` token, the same calls the Backstage card makes. With
`approve` it checks that the workflow succeeded and the orders pod was replaced.

Prerequisites: Docker, Go, kind, kubectl, helm, curl, python3. On a Docker host with
`userns-remap`, set `SUBSTRATE_SANDBOX_CLASSES=gvisor` (the microVM asset upload of
`ate-setup` fails there).

## Result of a full run (kind, 16 CPU, 31 GiB)

- `task up` with `SUBSTRATE_SANDBOX_CLASSES=gvisor`: platform in 5 min 10 s (Go and
  microVM caches warm), all smoke tests pass (`substrate`, `monitoring`, `argo`, `rbac`,
  `backstage`). The Substrate counter actor answers and keeps its state.
- `task run`: alert firing at 149 s, workflow suspended at `human-approval` 1 s later,
  approval, workflow `Succeeded` and orders pod replaced at 177 s.
- Cancel path: workflow `Failed` (stopped), orders untouched.

## Limits

- Backstage runs the upstream image (`ghcr.io/backstage/backstage:latest`): no agent card and
  no demo entities. The agent reads the catalog from `services/catalog-info.yaml`.
- The agent is a Deployment, not an actor on Agent Substrate. Its diagnosis is a fixed
  policy table (see `agent/README.md`).
