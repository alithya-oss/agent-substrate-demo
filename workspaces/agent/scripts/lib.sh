#!/usr/bin/env bash
# Shared settings for the agent workspace.
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-agent-substrate-demo}"
IMAGE="${IMAGE:-alert-receiver-agent:dev}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Repository root: build context of the images in workspaces/*/containers/.
REPO_ROOT="$(cd "$ROOT/../.." && pwd)"
CATALOG_INFO="${CATALOG_INFO:-$ROOT/../services/catalog-info.yaml}"
export ROOT REPO_ROOT CLUSTER_NAME IMAGE CATALOG_INFO

log() { printf '==> %s\n' "$*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || { printf 'missing tool: %s\n' "$1" >&2; exit 1; }; }

# Load a local image into every node of the kind cluster. Falls back to `ctr import` when the
# kind CLI is older than the one that created the cluster (Agent Substrate pins its own kind,
# whose nodes use a containerd config version older CLIs reject).
load_image() {
  local image=$1 node
  kind load docker-image "$image" --name "$CLUSTER_NAME" && return 0
  log "kind load failed, importing $image with ctr"
  for node in $(kind get nodes --name "$CLUSTER_NAME"); do
    docker save "$image" | docker exec -i "$node" ctr --namespace=k8s.io images import --all-platforms -
  done
}
# Actor mode (AGENT_RUNTIME=actor): helpers shared by up.sh, up-actor.sh, down.sh and test.sh.
ATESPACE="${ATESPACE:-agent-demo}"
ACTOR_NAME="${ACTOR_NAME:-alert-receiver}"
REGISTRY="${REGISTRY:-localhost:5001}"
# kubectl-ate is installed by `go install` of the substrate checkout.
ate_path() {
  PATH="$PATH:$(go env GOPATH 2>/dev/null || echo "$HOME/go")/bin"
  export PATH
  need kubectl-ate
}
ate() { kubectl-ate --context "kind-$CLUSTER_NAME" "$@" 2> >(grep -v '^Warning: no --token-file' >&2); }
runtime() {
  local rt="${AGENT_RUNTIME:-deployment}"
  case "$rt" in deployment | actor) echo "$rt" ;; *) echo "AGENT_RUNTIME must be deployment or actor, got $rt" >&2; return 1 ;; esac
}
# The API server proxy was called agent-kube-proxy before: remove it from clusters deployed then.
legacy_cleanup() {
  kubectl -n agent-demo delete deployment/agent-kube-proxy service/agent-kube-proxy --ignore-not-found >/dev/null
}
# Remove everything actor mode created (the shared agent-demo objects stay).
actor_cleanup() {
  if command -v kubectl-ate >/dev/null 2>&1; then
    ate delete actor "$ACTOR_NAME" -a "$ATESPACE" >/dev/null 2>&1 || true
    ate delete actor-template "$ACTOR_NAME" -a "$ATESPACE" >/dev/null 2>&1 || true
    ate delete atespace "$ATESPACE" >/dev/null 2>&1 || true
  fi
  kubectl -n agent-demo delete deployment/actor-lifecycle deployment/actor-kube-apiserver-proxy service/actor-kube-apiserver-proxy \
    networkpolicy/allow-egress-gateway serviceaccount/actor-lifecycle --ignore-not-found >/dev/null
  legacy_cleanup
  kubectl delete namespace agent-actors --ignore-not-found >/dev/null
  kubectl label namespace agent-demo ate.dev/api-access- >/dev/null 2>&1 || true
}
