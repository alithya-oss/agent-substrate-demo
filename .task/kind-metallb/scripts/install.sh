#!/usr/bin/env bash
# Apply the MetalLB native manifests to the cluster.
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kubectl apply -f "$METALLB_MANIFEST"
