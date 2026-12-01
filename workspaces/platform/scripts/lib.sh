#!/usr/bin/env bash
# Shared settings for the platform workspace.
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-agent-substrate-demo}"
# Agent Substrate release used for the kind install (see its quickstart).
SUBSTRATE_REF="${SUBSTRATE_REF:-v1.0.1}"
SUBSTRATE_DIR="${SUBSTRATE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/agent-substrate-demo/substrate}"
KPS_CHART_VERSION="${KPS_CHART_VERSION:-}"          # empty = latest; pin in CI
ARGO_CHART_VERSION="${ARGO_CHART_VERSION:-}"
BACKSTAGE_CHART_VERSION="${BACKSTAGE_CHART_VERSION:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export CLUSTER_NAME SUBSTRATE_REF SUBSTRATE_DIR ROOT

log() { printf '==> %s\n' "$*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || { printf 'missing tool: %s\n' "$1" >&2; exit 1; }; }

use_context() { kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null; }

# helm_install <release> <repo-name> <repo-url> <chart> <namespace> <version> <values-file> [extra args...]
helm_install() {
  local release=$1 repo=$2 url=$3 chart=$4 ns=$5 version=$6 values=$7
  shift 7
  helm repo add "$repo" "$url" >/dev/null
  helm repo update "$repo" >/dev/null
  local args=(--namespace "$ns" --create-namespace -f "$values" --wait --timeout 10m)
  [[ -n "$version" ]] && args+=(--version "$version")
  # GitHub release downloads sometimes fail with "618 jwt:expired": retry.
  local attempt
  for attempt in 1 2 3; do
    helm upgrade --install "$release" "$repo/$chart" "${args[@]}" "$@" && return 0
    log "helm install $release failed (attempt $attempt), retrying"
    sleep 10
  done
  return 1
}

# Load a local image into every node of the kind cluster. Falls back to `ctr import` when the
# kind CLI is older than the one that created the cluster (Agent Substrate pins its own kind).
load_image() {
  local image=$1 node
  kind load docker-image "$image" --name "$CLUSTER_NAME" && return 0
  log "kind load failed, importing $image with ctr"
  for node in $(kind get nodes --name "$CLUSTER_NAME"); do
    docker save "$image" | docker exec -i "$node" ctr --namespace=k8s.io images import --all-platforms -
  done
}
