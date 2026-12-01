# Backstage image

Backstage app of the demo (`workspaces/backstage`, Node 24): the agent remediation card, its backend
(`agent-remediation`) and LikeC4 views in TechDocs. It also contains what TechDocs needs to build docs
in the container: mkdocs, `mkdocs-techdocs-core`, `mkdocs-likec4`, the `likec4` CLI and graphviz.

The image holds no demo content and no environment setting. The deployment gives the configuration
(Helm values, `backstage.appConfig` in `workspaces/platform/config/backstage.values.yaml`), and the
catalog reads the components and the docs from GitHub. TechDocs builds the docs in the container,
including the full LikeC4 viewer (MkDocs hook `mkdocs_hooks/likec4_viewer.py`).

- Base: `node:24-trixie-slim`, pinned by its multi-arch index digest. User `1000:1000`. Port `7007`.
- Published by `.github/workflows/backstage-image.yml` to `ghcr.io/alithya-oss/agent-substrate-demo/backstage`
  (`linux/amd64`, `linux/arm64`, provenance and SBOM). Tags: commit SHA, `latest` on `main`, `v*`.

## Where the configuration comes from

Config files, in order (later wins, lists are replaced): `app-config.yaml` and
`app-config.production.yaml` of the image (listener, PostgreSQL connection from env), then
`app-config-from-configmap.yaml` rendered by the chart from `backstage.appConfig`.

| Setting | Source |
| --- | --- |
| `app.baseUrl`, `backend.baseUrl` | Helm values (`install-backstage.sh` sets `http://localhost:32007` with MetalLB) |
| `catalog.locations` (url to `workspaces/services/catalog-info.yaml` and `catalog-info.yaml` on `main`) | Helm values |
| `integrations.github` | Helm values; token from the Secret |
| `techdocs` (local builder, `likec4` plugin, `hooks` key, sanitizer) | Helm values |
| `auth.providers.guest` (local demo only) | Helm values |
| `agentRemediation` (namespace `remediation`, Argo URL, Kubernetes API) | Helm values |
| `backend.auth.externalAccess` (static token of the agent, `catalog.entity.read`) | Helm values; token from the Secret |
| `backend.listen`, `backend.database` | Image (`app-config.production.yaml`) |

## Environment variables

| Variable | Role | Set by | Required |
| --- | --- | --- | --- |
| `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_USER` | PostgreSQL connection | Backstage Helm chart | yes |
| `POSTGRES_PASSWORD` | PostgreSQL password | Secret `backstage/backstage-postgresql-auth` | yes |
| `ARGO_WORKFLOWS_TOKEN` | Token of ServiceAccount `remediation/backstage`; also used for the Kubernetes API (reasoning ConfigMaps) | Secret `backstage/backstage-demo-tokens` | yes |
| `AGENT_CATALOG_TOKEN` | Static token of the agent, restricted to `catalog.entity.read`, 8 characters or more | Secret `backstage/backstage-demo-tokens` | yes |
| `GITHUB_TOKEN` | Read-only GitHub token for the catalog and TechDocs | Secret `backstage/backstage-demo-tokens`, only when `GITHUB_TOKEN` is set at install | no (public repository) |
| `NODE_EXTRA_CA_CERTS` | CA of the Kubernetes API: `/var/run/secrets/kubernetes.io/serviceaccount/ca.crt` | Helm values (`extraEnvVars`) | yes in the cluster |
| `NODE_ENV` | `production` | Image | no |

The Secrets are created by `workspaces/platform/scripts/install-backstage.sh` and never written to the
repository. `ARGO_WORKFLOWS_URL` is gone: the Argo URL is in the values.

## GitHub access

- **Without token** (public repository): the catalog reads the `catalog-info.yaml` files through
  `raw.githubusercontent.com`. TechDocs downloads the repository through the GitHub API, which
  allows 60 requests per hour and per IP. That is enough for the demo.
- **With token**: `GITHUB_TOKEN=<read-only token> task platform:up` (or `STACK=backstage`). The token is
  stored in the Secret and kept across reinstalls. The API limit becomes 5,000 requests per hour.
- **Refresh**: the catalog reprocesses each location about every 100 to 200 s, so a change pushed to
  `main` shows up within a few minutes. TechDocs rebuilds a page when the repository changed, at the
  next visit.
- **Branch test**: no code change. Write a values file that overrides `backstage.appConfig.catalog.locations`
  with `.../blob/<branch>/...` targets, then `BACKSTAGE_VALUES_FILES=my-branch.yaml STACK=backstage task platform:up`.
  `techdocs-ref: dir:.` follows the location, so the docs come from the same branch.
- **Offline**: `BACKSTAGE_CATALOG=local` registers the services from the working tree (ConfigMap, values
  overlay `backstage.values.local-catalog.yaml`). The card, the agent and the demo work. The
  documentation entity is not registered, so there is no TechDocs page. Entities already read from GitHub
  stay in the catalog when GitHub becomes unreachable, but TechDocs pages are lost when the pod restarts
  (local publisher).

## Commands

```bash
# Build (from the repository root)
docker build -f containers/backstage/Dockerfile -t agent-substrate-demo/backstage:dev .
# or: task backstage:image

# Run locally against a PostgreSQL on the host (the card stays empty without Argo)
docker run --rm -p 7007:7007 --add-host=host.docker.internal:host-gateway \
  -e POSTGRES_HOST=host.docker.internal -e POSTGRES_PORT=5432 -e POSTGRES_USER=postgres \
  -e POSTGRES_PASSWORD=<password> agent-substrate-demo/backstage:dev
# The catalog is empty: pass a config file with --config, e.g. the appConfig block of the Helm values.
# then open http://localhost:7007

# Deploy on kind (builds the image, loads it, installs the chart)
STACK=backstage task platform:up
# or use the published image:
BACKSTAGE_IMAGE_REGISTRY=ghcr.io BACKSTAGE_IMAGE_REPOSITORY=alithya-oss/agent-substrate-demo/backstage \
  BACKSTAGE_IMAGE_TAG=latest STACK=backstage task platform:up
```
