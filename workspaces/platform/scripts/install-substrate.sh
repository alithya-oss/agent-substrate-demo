#!/usr/bin/env bash
# Install Agent Substrate following
# https://github.com/agent-substrate/substrate/blob/main/docs/get-started/quickstart.md
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need git; need go; need docker; need kubectl; need kind

if [[ ! -d "$SUBSTRATE_DIR/.git" ]]; then
  mkdir -p "$(dirname "$SUBSTRATE_DIR")"
  git clone https://github.com/agent-substrate/substrate.git "$SUBSTRATE_DIR"
fi
git -C "$SUBSTRATE_DIR" fetch --tags --quiet
git -C "$SUBSTRATE_DIR" checkout --quiet "$SUBSTRATE_REF"

cd "$SUBSTRATE_DIR"
# 1. kind cluster + local registry. hack/create-kind-cluster.sh DELETES an existing cluster
# of the same name, so only run it when the cluster does not exist yet.
if kind get clusters 2>/dev/null | grep -qx "$CLUSTER_NAME"; then
  log "kind cluster $CLUSTER_NAME exists, keeping it"
else
  KIND_CLUSTER_NAME="$CLUSTER_NAME" hack/create-kind-cluster.sh
fi
use_context

# 2-3. control plane, PostgreSQL, snapshot storage.
# ate-setup reads CLUSTER_NAME as a GCP cluster name and picks the kind cluster from
# KIND_CLUSTER_NAME (default "kind"), so pass only the latter.
export ATE_INSTALL_KIND=true KIND_CLUSTER_NAME="$CLUSTER_NAME"
unset CLUSTER_NAME
# SUBSTRATE_SANDBOX_CLASSES: empty = quickstart default (gvisor,microvm). Use "gvisor" on
# hosts where Docker runs with userns-remap: the microVM asset upload runs
# `docker run --network container:<node>`, which runc rejects in that mode.
extra=()
[[ -n "${SUBSTRATE_SANDBOX_CLASSES:-}" ]] && extra+=(--sandbox-classes="$SUBSTRATE_SANDBOX_CLASSES")
# SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS: comma-separated SPIFFE IDs added to the router allowlist,
# e.g. spiffe://cluster.local/ns/agent-demo/sa/actor-lifecycle for the agent actor mode.
ingress_ids=spiffe://cluster.local/ns/ate-system/sa/atenet-client
[[ -n "${SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS:-}" ]] && ingress_ids+=",$SUBSTRATE_EXTRA_INGRESS_SPIFFE_IDS"
go run ./cmd/ate-setup deploy ate-system --credential-provider='{"name":"k8s.io"}' \
  --ingress-allowed-spiffe-ids="$ingress_ids" "${extra[@]}"

# 4. Counter sample, used as the smoke test of the substrate
go run ./cmd/ate-setup deploy demo counter
go install ./cmd/kubectl-ate
