# Backstage image

Backstage app of the demo (`workspaces/backstage`, Node 24): the agent remediation card, its backend
(`agent-remediation`), LikeC4 views in TechDocs, and the demo catalog (`catalog-info.yaml`,
`workspaces/services/catalog-info.yaml`, the runbook). It also contains what TechDocs needs to build
docs in the container: mkdocs, `mkdocs-techdocs-core`, `mkdocs-likec4`, the `likec4` CLI and graphviz.
The full LikeC4 viewer of the Architecture page is generated at image build
(`docs/architecture/build-viewer.sh`).

- Base: `node:24-trixie-slim`, pinned by its multi-arch index digest. User `1000:1000`. Port `7007`.
- Published by `.github/workflows/backstage-image.yml` to `ghcr.io/alithya-oss/agent-substrate-demo/backstage`
  (`linux/amd64`, `linux/arm64`, provenance and SBOM). Tags: commit SHA, `latest` on `main`, `v*`.

## Environment variables

| Variable | Role | Default | Required |
| --- | --- | --- | --- |
| `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_USER` | PostgreSQL connection (set by the Backstage Helm chart) | none | yes |
| `POSTGRES_PASSWORD` | PostgreSQL password, from Secret `backstage/backstage-postgresql-auth` | none | yes |
| `ARGO_WORKFLOWS_URL` | Argo Workflows server, e.g. `http://argo-workflows-server.argo.svc.cluster.local:2746` | none | yes |
| `ARGO_WORKFLOWS_TOKEN` | Token of ServiceAccount `remediation/backstage`; also used for the Kubernetes API (reasoning ConfigMaps) | none | yes |
| `NODE_EXTRA_CA_CERTS` | CA of the Kubernetes API: `/var/run/secrets/kubernetes.io/serviceaccount/ca.crt` | none | yes in the cluster |
| `AGENT_CATALOG_TOKEN` | Static token of the agent, restricted to `catalog.entity.read`, 8 characters or more | none | yes |
| `GITHUB_TOKEN` | GitHub integration (reading remote catalog files) | unset | no |
| `NODE_ENV` | Set to `production` by the image | `production` | no |

`ARGO_WORKFLOWS_TOKEN` and `AGENT_CATALOG_TOKEN` come from Secret `backstage/backstage-demo-tokens`,
created by `workspaces/platform/scripts/install-backstage.sh`. Sign-in is the guest provider: local demo only.

## Commands

```bash
# Build (from the repository root)
docker build -f workspaces/backstage/containers/backstage/Dockerfile -t agent-substrate-demo/backstage:dev .
# or: task backstage:image

# Run locally against a PostgreSQL on the host (the card stays empty without Argo)
docker run --rm -p 7007:7007 --add-host=host.docker.internal:host-gateway \
  -e POSTGRES_HOST=host.docker.internal -e POSTGRES_PORT=5432 -e POSTGRES_USER=postgres \
  -e POSTGRES_PASSWORD=<password> -e ARGO_WORKFLOWS_URL=http://127.0.0.1:2746 \
  -e ARGO_WORKFLOWS_TOKEN=<token> -e AGENT_CATALOG_TOKEN=<at-least-8-chars> \
  agent-substrate-demo/backstage:dev
# then open http://localhost:7007

# Deploy on kind (builds the image, loads it, installs the chart)
STACK=backstage task platform:up
# or use the published image:
BACKSTAGE_IMAGE_REGISTRY=ghcr.io BACKSTAGE_IMAGE_REPOSITORY=alithya-oss/agent-substrate-demo/backstage \
  BACKSTAGE_IMAGE_TAG=latest STACK=backstage task platform:up
```
