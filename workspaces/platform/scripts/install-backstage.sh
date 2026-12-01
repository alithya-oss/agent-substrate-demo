#!/usr/bin/env bash
# Backstage from the official Helm chart, running the demo image of containers/backstage/ (app in workspaces/backstage/).
#
# Default (offline): build the image from the repository and load it into kind.
# Published image: set BACKSTAGE_IMAGE_REPOSITORY and BACKSTAGE_IMAGE_TAG, and
# BACKSTAGE_IMAGE_REGISTRY (default docker.io), e.g. for the GHCR package:
#   BACKSTAGE_IMAGE_REGISTRY=ghcr.io
#   BACKSTAGE_IMAGE_REPOSITORY=alithya-oss/agent-substrate-demo/backstage
#   BACKSTAGE_IMAGE_TAG=<commit SHA> | latest | v<version>
# The image is pulled on the host (so `docker login ghcr.io` covers a private package)
# and loaded into kind. If the host cannot pull it, the nodes pull it themselves.
#
# Configuration: config/backstage.values.yaml (backstage.appConfig). Optional:
#   GITHUB_TOKEN            read-only GitHub token, stored in Secret backstage-demo-tokens
#                           (kept across reinstalls; GITHUB_TOKEN= with an empty value keeps it)
#   BACKSTAGE_CATALOG       github (default: catalog read from GitHub) or local (offline:
#                           components from the working tree, no TechDocs page)
#   BACKSTAGE_VALUES_FILES  extra values files, space separated (e.g. catalog on a branch)
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need helm; need kubectl; need docker; need openssl
use_context

REPO_ROOT="$(cd "$ROOT/../.." && pwd)"
registry="${BACKSTAGE_IMAGE_REGISTRY:-docker.io}"
repository="${BACKSTAGE_IMAGE_REPOSITORY:-agent-substrate-demo/backstage}"
tag="${BACKSTAGE_IMAGE_TAG:-dev}"
image="$repository:$tag"
[[ "$registry" != "docker.io" ]] && image="$registry/$image"

if [[ -z "${BACKSTAGE_IMAGE_REPOSITORY:-}" ]]; then
  log "building $image with containers/backstage/Dockerfile (several minutes the first time)"
  docker build -f "$REPO_ROOT/containers/backstage/Dockerfile" -t "$image" "$REPO_ROOT"
fi
if docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"; then
  load_image "$image"
else
  log "could not pull $image on the host; the kind nodes will pull it"
fi

ns=backstage
kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -

# Tokens, never written to the repository:
# - ARGO_WORKFLOWS_TOKEN: token of ServiceAccount remediation/backstage (Argo auth-mode client).
# - AGENT_CATALOG_TOKEN: static token of the agent (catalog.entity.read only), generated
#   once and kept across reinstalls. The agent workspace copies it from this Secret.
argo_token="$(kubectl -n remediation get secret backstage-token -o jsonpath='{.data.token}' | base64 -d)"
[[ -n "$argo_token" ]] || { echo "Secret remediation/backstage-token is empty: install argo first" >&2; exit 1; }
agent_token="$(kubectl -n "$ns" get secret backstage-demo-tokens -o jsonpath='{.data.AGENT_CATALOG_TOKEN}' 2>/dev/null | base64 -d || true)"
[[ -n "$agent_token" ]] || agent_token="$(openssl rand -hex 24)"
github_token="${GITHUB_TOKEN:-}"
[[ -n "$github_token" ]] || github_token="$(kubectl -n "$ns" get secret backstage-demo-tokens -o jsonpath='{.data.GITHUB_TOKEN}' 2>/dev/null | base64 -d || true)"
token_args=(--from-literal=ARGO_WORKFLOWS_TOKEN="$argo_token" --from-literal=AGENT_CATALOG_TOKEN="$agent_token")
if [[ -n "$github_token" ]]; then
  token_args+=(--from-literal=GITHUB_TOKEN="$github_token")
  log "GitHub: authenticated reads (token in Secret backstage-demo-tokens)"
else
  log "GitHub: anonymous reads (public repository; set GITHUB_TOKEN to raise the API limit)"
fi
kubectl -n "$ns" create secret generic backstage-demo-tokens "${token_args[@]}" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

# PostgreSQL passwords, generated once and kept, so `helm upgrade` is repeatable.
# (keys: the chart defaults of postgresql.auth.secretKeys)
if ! kubectl -n "$ns" get secret backstage-postgresql-auth >/dev/null 2>&1; then
  kubectl -n "$ns" create secret generic backstage-postgresql-auth \
    --from-literal=admin-password="$(openssl rand -hex 24)" \
    --from-literal=user-password="$(openssl rand -hex 24)" >/dev/null
fi

values=()   # extra -f files, after config/backstage.values.yaml
case "${BACKSTAGE_CATALOG:-github}" in
  github) ;;
  local)
    log "catalog: local files (offline fallback, no TechDocs page)"
    kubectl -n "$ns" create configmap backstage-demo-catalog \
      --from-file=services-catalog-info.yaml="$REPO_ROOT/workspaces/services/catalog-info.yaml" \
      --dry-run=client -o yaml | kubectl apply -f - >/dev/null
    values+=(-f "$ROOT/config/backstage.values.local-catalog.yaml") ;;
  *) echo "BACKSTAGE_CATALOG must be github or local" >&2; exit 1 ;;
esac
for f in ${BACKSTAGE_VALUES_FILES:-}; do values+=(-f "$f"); done

# app.baseUrl and backend.baseUrl (Helm values): the static NodePort with MetalLB
# (BACKSTAGE_BASE_URL overrides it), otherwise the default of the values file
# (localhost:7007 for `kubectl port-forward`).
extra=()
base_url="http://localhost:7007"
if lb_enabled; then
  base_url="${BACKSTAGE_BASE_URL:-http://localhost:$BACKSTAGE_NODE_PORT}"
  ip="$(lb_ip "$BACKSTAGE_LB_OFFSET")"
  log "Backstage on LoadBalancer http://$ip:7007, NodePort $BACKSTAGE_NODE_PORT"
  extra+=(--set service.type=LoadBalancer
    --set-string "service.annotations.metallb\.io/loadBalancerIPs=$ip"
    --set-string "service.nodePorts.backend=$BACKSTAGE_NODE_PORT")
fi
log "Backstage app.baseUrl and backend.baseUrl: $base_url"
# Replaced by Helm values; remove the ConfigMap of earlier installs.
kubectl -n "$ns" delete configmap backstage-demo-urls --ignore-not-found >/dev/null
helm_install backstage backstage https://backstage.github.io/charts \
  backstage "$ns" "$BACKSTAGE_CHART_VERSION" "$ROOT/config/backstage.values.yaml" "${values[@]}" \
  --set-string "backstage.appConfig.app.baseUrl=$base_url" \
  --set-string "backstage.appConfig.backend.baseUrl=$base_url" \
  --set "backstage.image.registry=$registry" \
  --set "backstage.image.repository=$repository" \
  --set "backstage.image.tag=$tag" \
  "${extra[@]}"
# Pick up a rebuilt image with the same tag, and a changed Secret.
kubectl -n "$ns" rollout restart deployment/backstage >/dev/null
kubectl -n "$ns" rollout status deployment/backstage --timeout=10m
