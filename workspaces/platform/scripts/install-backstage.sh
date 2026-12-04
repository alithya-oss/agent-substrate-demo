#!/usr/bin/env bash
# Backstage from the official Helm chart, running the demo image of workspaces/backstage/containers/backstage/ (app in workspaces/backstage/).
#
# Default (offline): build the image from the repository and load it into kind.
# Published image: set BACKSTAGE_IMAGE_REPOSITORY and BACKSTAGE_IMAGE_TAG, and
# BACKSTAGE_IMAGE_REGISTRY (default docker.io), e.g. for the GHCR package:
#   BACKSTAGE_IMAGE_REGISTRY=ghcr.io
#   BACKSTAGE_IMAGE_REPOSITORY=alithya-oss/agent-substrate-demo/backstage
#   BACKSTAGE_IMAGE_TAG=<commit SHA> | latest | v<version>
# The image is pulled on the host (so `docker login ghcr.io` covers a private package)
# and loaded into kind. If the host cannot pull it, the nodes pull it themselves.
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
  log "building $image with workspaces/backstage/containers/backstage/Dockerfile (several minutes the first time)"
  docker build -f "$REPO_ROOT/workspaces/backstage/containers/backstage/Dockerfile" -t "$image" "$REPO_ROOT"
fi
if docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"; then
  load_image "$image"
else
  log "could not pull $image on the host; the kind nodes will pull it"
fi

ns=backstage
kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
# ServiceAccount of the pod and its read-only Role in `shop` (Kubernetes plugin).
# 'shop' may not exist yet when the platform runs alone; the Role needs it.
kubectl create namespace shop --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f "$REPO_ROOT/workspaces/backstage/deploy/kubernetes/rbac-kubernetes.yaml"

# Tokens, never written to the repository:
# - ARGO_WORKFLOWS_TOKEN: token of ServiceAccount remediation/backstage (Argo auth-mode client).
# - AGENT_CATALOG_TOKEN: static token of the agent (catalog.entity.read only), generated
#   once and kept across reinstalls. The agent workspace copies it from this Secret.
argo_token="$(kubectl -n remediation get secret backstage-token -o jsonpath='{.data.token}' | base64 -d)"
[[ -n "$argo_token" ]] || { echo "Secret remediation/backstage-token is empty: install argo first" >&2; exit 1; }
agent_token="$(kubectl -n "$ns" get secret backstage-demo-tokens -o jsonpath='{.data.AGENT_CATALOG_TOKEN}' 2>/dev/null | base64 -d || true)"
[[ -n "$agent_token" ]] || agent_token="$(openssl rand -hex 24)"
kubectl -n "$ns" create secret generic backstage-demo-tokens \
  --from-literal=ARGO_WORKFLOWS_TOKEN="$argo_token" \
  --from-literal=AGENT_CATALOG_TOKEN="$agent_token" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

# PostgreSQL passwords, generated once and kept, so `helm upgrade` is repeatable.
# (keys: the chart defaults of postgresql.auth.secretKeys)
if ! kubectl -n "$ns" get secret backstage-postgresql-auth >/dev/null 2>&1; then
  kubectl -n "$ns" create secret generic backstage-postgresql-auth \
    --from-literal=admin-password="$(openssl rand -hex 24)" \
    --from-literal=user-password="$(openssl rand -hex 24)" >/dev/null
fi

# app.baseUrl and backend.baseUrl: the static NodePort with MetalLB (BACKSTAGE_BASE_URL
# overrides it), otherwise localhost:7007 for `kubectl port-forward`. Both share an origin,
# so the frontend still works from another origin (it replaces them with the page origin).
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
kubectl -n "$ns" create configmap backstage-demo-urls \
  --from-literal=APP_CONFIG_app_baseUrl="$base_url" \
  --from-literal=APP_CONFIG_backend_baseUrl="$base_url" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
helm_install backstage backstage https://backstage.github.io/charts \
  backstage "$ns" "$BACKSTAGE_CHART_VERSION" "$ROOT/deploy/kubernetes/config/backstage.values.yaml" \
  --set "backstage.image.registry=$registry" \
  --set "backstage.image.repository=$repository" \
  --set "backstage.image.tag=$tag" \
  "${extra[@]}"
# Pick up a rebuilt image with the same tag, and a changed Secret.
kubectl -n "$ns" rollout restart deployment/backstage >/dev/null
kubectl -n "$ns" rollout status deployment/backstage --timeout=10m
