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
# MetalLB (STACK component "metallb") comes from the kind-metallb tasks of the repository.
METALLB_SCRIPTS="$(cd "$ROOT/../.." && pwd)/.task/kind-metallb/scripts"
KIND_NETWORK="${KIND_NETWORK:-kind}"   # Docker network of kind
# Fixed LoadBalancer addresses, <kind subnet prefix>.<offset>, inside the kind-fixed pool
# (x.y.255.200-209). On the usual 172.18.0.0/16 network: 172.18.255.201 and so on.
PROMETHEUS_LB_OFFSET="${PROMETHEUS_LB_OFFSET:-255.201}"
ARGO_LB_OFFSET="${ARGO_LB_OFFSET:-255.202}"
BACKSTAGE_LB_OFFSET="${BACKSTAGE_LB_OFFSET:-255.203}"
# Static NodePorts of the same LoadBalancer Services (range 30000-32767).
PROMETHEUS_NODE_PORT="${PROMETHEUS_NODE_PORT:-32090}"
ARGO_NODE_PORT="${ARGO_NODE_PORT:-32046}"
BACKSTAGE_NODE_PORT="${BACKSTAGE_NODE_PORT:-32007}"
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

# True when MetalLB runs with the kind-fixed pool: services are then exposed as LoadBalancer.
# Without it (e.g. STACK="monitoring argo" in CI) they stay ClusterIP, so `helm --wait`
# does not wait forever for an external IP.
lb_enabled() { kubectl -n metallb-system get ipaddresspool kind-fixed >/dev/null 2>&1; }

# lb_ip <offset>: fixed LoadBalancer address in the kind Docker subnet, e.g. 172.20.255.201.
lb_ip() { echo "$(KIND_CLUSTER_NAME="$KIND_NETWORK" "$METALLB_SCRIPTS/prefix.sh").$1"; }

# pin_node_port <namespace> <service> <port> <nodePort>: static NodePort on one port of a
# Service, for charts that only template nodePort with type NodePort. Helm never sets the
# field on these Services, so later upgrades keep it.
pin_node_port() {
  kubectl -n "$1" patch service "$2" --type strategic \
    -p "{\"spec\":{\"ports\":[{\"port\":$3,\"nodePort\":$4}]}}" >/dev/null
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
