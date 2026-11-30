# Runbook: memory leak (ServiceMemoryLeak)

1. Confirm: `kubectl -n shop top pod` and the `container_memory_working_set_bytes` graph.
2. Collect evidence first: run the `collect-heap-dump` Argo WorkflowTemplate.
3. Mitigate: run the `rolling-restart` WorkflowTemplate (pre-approved, no data loss).
4. Escalate to the owning team (see `catalog-info.yaml`) for a code fix.

Expected leak source in this demo: `orders` (env `LEAK_BYTES_PER_SEC`).
