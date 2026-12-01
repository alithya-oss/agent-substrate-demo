#!/usr/bin/env bash
# Shared settings for the agent workspace.
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-agent-substrate-demo}"
IMAGE="${IMAGE:-alert-receiver-agent:dev}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Repository root: build context of the images in containers/.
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
