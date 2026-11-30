#!/usr/bin/env bash
# Remove the agent from the cluster (the cluster itself belongs to the platform workspace).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kubectl
kubectl config use-context "kind-$CLUSTER_NAME" >/dev/null
kubectl delete namespace agent-demo --ignore-not-found
