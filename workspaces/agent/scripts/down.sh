#!/usr/bin/env bash
# Remove the agent (both runtimes) from the cluster (the cluster itself belongs to the platform workspace).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl
PATH="$PATH:$(go env GOPATH 2>/dev/null || echo "$HOME/go")/bin"
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null
actor_cleanup
kubectl delete namespace agent-demo --ignore-not-found
