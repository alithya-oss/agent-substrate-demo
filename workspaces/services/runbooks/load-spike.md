# Runbook: load spike (ServiceMemoryLeak on a service that follows traffic)

1. Confirm the memory follows traffic: the working set is flat over the last minutes and the request rate rose (`demo_http_requests_total`). A plateau that follows traffic is not a leak.
2. A restart does not help: the memory comes back with the traffic.
3. Mitigate: run the `scale-out` WorkflowTemplate (human approval, 1 to 3 replicas, never more).
4. Escalate to the owning team (see `catalog-info.yaml`) to size the service.
