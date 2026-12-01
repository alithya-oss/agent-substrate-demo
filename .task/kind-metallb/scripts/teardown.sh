#!/usr/bin/env bash
# Remove the MetalLB configuration and installation from the cluster.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kubectl delete ipaddresspool kind-pool kind-fixed -n metallb-system --ignore-not-found
kubectl delete l2advertisement kind-l2 -n metallb-system --ignore-not-found
kubectl delete -f "$METALLB_MANIFEST" --ignore-not-found
