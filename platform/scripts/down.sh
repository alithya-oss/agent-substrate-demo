#!/usr/bin/env bash
# Delete the platform cluster (and the Substrate local registry when present).
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
need kind
kind delete cluster --name "$CLUSTER_NAME"
docker rm -f kind-registry >/dev/null 2>&1 || true
