#!/usr/bin/env bash
# Install Agent Substrate following
# https://github.com/agent-substrate/substrate/blob/main/docs/get-started/quickstart.md
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need git; need go; need docker; need kubectl

if [[ ! -d "$SUBSTRATE_DIR/.git" ]]; then
  mkdir -p "$(dirname "$SUBSTRATE_DIR")"
  git clone https://github.com/agent-substrate/substrate.git "$SUBSTRATE_DIR"
fi
git -C "$SUBSTRATE_DIR" fetch --tags --quiet
git -C "$SUBSTRATE_DIR" checkout --quiet "$SUBSTRATE_REF"

cd "$SUBSTRATE_DIR"
# 1. kind cluster + local registry
KIND_CLUSTER_NAME="$CLUSTER_NAME" hack/create-kind-cluster.sh
use_context

# 2-3. control plane, PostgreSQL, snapshot storage
export ATE_INSTALL_KIND=true
go run ./cmd/ate-setup deploy ate-system --credential-provider='{"name":"k8s.io"}' \
  --ingress-allowed-spiffe-ids=spiffe://cluster.local/ns/ate-system/sa/atenet-client

# 4. Counter sample, used as the smoke test of the substrate
go run ./cmd/ate-setup deploy demo counter
go install ./cmd/kubectl-ate
