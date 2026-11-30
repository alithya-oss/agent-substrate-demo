# Services workspace

Three microservices on kind: `catalog`, `payments`, and `orders`. `orders` leaks
memory on purpose (`LEAK_BYTES_PER_SEC`, 512 KiB/s) and is killed by its 128Mi
limit after about three minutes. This is the incident the platform remediates.

This workspace runs on its own. It needs Docker, kind and kubectl.

```bash
task up          # kind cluster + image + deploy
task test        # checks orders leaks and the others do not
task monitoring  # optional: kube-prometheus-stack + PodMonitor + ServiceMemoryLeak alert
task down
```

When used with the platform workspace, deploy to the platform cluster with
`CLUSTER_NAME=<platform cluster> task up` (the script reuses an existing cluster)
and apply `k8s/monitoring`.

`catalog-info.yaml` registers the components in Backstage (owner
`group:default/platform-team`, `orders` depends on `catalog` and `payments`).
The runbook is in `runbooks/memory-leak.md`.
