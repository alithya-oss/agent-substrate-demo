# Demo service image (`demo-service`)

One small HTTP service (`workspaces/services/app/service.py`, Python standard library only),
deployed three times by `workspaces/services`: `catalog`, `payments` and `orders`. `orders` sets
`LEAK_BYTES_PER_SEC` and leaks memory on purpose: that is the incident of the demo.

- Base: `python:3.13-alpine`, pinned by digest. User `10001:10001`. Port `8080`.
- Endpoints: `GET /healthz`, `GET /metrics` (Prometheus text: requests, resident memory), any other `GET`.

## Environment variables

| Variable | Role | Default | Required |
| --- | --- | --- | --- |
| `SERVICE_NAME` | Name in responses and metric labels | `demo` | no |
| `PORT` | Listening port | `8080` | no |
| `LEAK_BYTES_PER_SEC` | Memory kept per second (`524288` for `orders`) | `0` (no leak) | no |
| `LEAK_MAX_BYTES` | Stop leaking after this many bytes | `1000000000000` | no |

## Commands

```bash
# Build (from the repository root)
docker build -f workspaces/services/containers/demo-service/Dockerfile -t demo-service:dev .

# Run locally, leaking 1 MiB/s
docker run --rm -p 8080:8080 -e SERVICE_NAME=orders -e LEAK_BYTES_PER_SEC=1048576 demo-service:dev
curl -s localhost:8080/metrics

# Deploy the three services on kind (own cluster, or the platform cluster with CLUSTER_NAME)
task services:up
task services:test     # orders leaks, the others stay flat
```
