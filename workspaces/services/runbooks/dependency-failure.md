# Runbook: dependency failure (ServiceHighErrorRate)

1. Look at the error ratio of the dependencies listed in `dependsOn` (`demo_http_requests_total{code=~"5.."}`), not only at the alerting service.
2. Restarting the alerting service does not help when a dependency fails.
3. Mitigate: run the `rolling-restart` WorkflowTemplate on the failing dependency (human approval).
4. Escalate to the team that owns the dependency (see `catalog-info.yaml`).

Lab source: `payments` answers 503 after `POST /fault`; a pod restart clears it.
