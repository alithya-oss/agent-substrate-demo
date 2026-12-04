# Runbook: bad rollout (ServiceCrashLooping)

1. Check the age of the latest revision: `kubectl -n shop rollout history deployment/<name>`. A crash right after a new revision points to that revision.
2. Restarting the pods does not help: the new revision crashes again.
3. Mitigate: run the `rollout-undo` WorkflowTemplate (diagnostics first, then human approval, then `kubectl rollout undo`).
4. Escalate to the owning team (see `catalog-info.yaml`) to fix the revision.

Lab source: `CRASH_AFTER_SECONDS=15` set on `catalog`.
